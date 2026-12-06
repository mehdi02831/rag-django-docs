# Runbook: rag-django-docs on an Ubuntu VM

Tested on Ubuntu 26.04.1 LTS in VirtualBox (NAT), 4 CPUs, ~7.3 GiB RAM, 24 GB disk,
Docker Engine 29.10.1, Compose v5.8.0. Ollama runs on the Windows host.

## 1. Prerequisites
- Docker Engine + Compose plugin (official apt repo), user in the `docker` group.
- Git and an SSH key registered on GitHub.
- Ollama reachable from the VM. VirtualBox NAT exposes the Windows host at 10.0.2.2:
  `curl -s http://10.0.2.2:11434/api/tags` must list the model.
- ~6 GB free disk (image 2.1 GB, build cache 2 GB, Django docs + index).

## 2. Install
```bash
git clone git@github.com:<user>/rag-django-docs.git && cd rag-django-docs
git clone --depth 1 https://github.com/django/django.git data/django
```
Build the index inside python:3.12-slim (the VM's own Python 3.14 is too new for the libraries):
```bash
mkdir -p ~/.cache/hf-docker
docker run --rm -v "$PWD":/work -v "$HOME/.cache/hf-docker":/root/.cache/huggingface \
  -w /work python:3.12-slim bash -c '
    set -e
    pip install -q --no-cache-dir torch --index-url https://download.pytorch.org/whl/cpu
    pip install -q --no-cache-dir -r requirements.txt
    python src/rag/build_index.py'
sudo chown -R "$USER:$USER" data     # container wrote the files as root
```
Create the secrets file (never committed, never printed):
```bash
cp .env.example .env   # then replace API_KEY, or generate one:
( umask 077; printf 'API_KEY=%s\nOLLAMA_URL=%s\n' \
  "$(python3 -c 'import secrets;print(secrets.token_hex(24))')" "http://10.0.2.2:11434" > .env )
chmod 600 .env
docker compose config -q && echo valid     # -q: plain `config` would print the key
```

## 3. Start, stop, status
```bash
scripts/rag.sh start     # docker compose up -d, then waits for /ready
scripts/rag.sh stop      # docker compose stop (container kept)
scripts/rag.sh status    # compose ps + /health + /ready
```

## 4. Test
```bash
KEY=$(grep '^API_KEY=' .env | cut -d= -f2)
curl -s http://127.0.0.1:8000/ready                                  # {"ready":true}
curl -s -o /dev/null -w "%{http_code}\n" "http://127.0.0.1:8000/search?q=test"                    # 401
curl -s -o /dev/null -w "%{http_code}\n" -H "X-API-Key: $KEY" "http://127.0.0.1:8000/search?q=test"  # 200
```
`/ask` takes `{"question": "...", "k": 5}`.

## 5. Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `/ready` false | Ollama not running on Windows, or wrong OLLAMA_URL in `.env`. Test from the VM: `curl http://10.0.2.2:11434/api/tags` |
| `host.docker.internal` does not reach Windows | In a VM it resolves to the VM itself. Use the Windows address in `.env` |
| `permission denied ... docker.sock` | New group membership not active yet: log out/in or reboot |
| Files in `data/` owned by root | `sudo chown -R "$USER:$USER" data` |
| Container stays `Exited` after `docker kill` / `docker stop` | Manual stop suspends the restart policy; `scripts/rag.sh start`. A crash (process killed from outside) restarts it by itself |
| Index build fails with pip/torch errors | Do not build with the VM's Python 3.14; use the container above |
| Start with no internet and an empty `hf_cache` volume | The two models (embedding + reranker) download on first start. `docker compose down` keeps the volume; `down -v` deletes it |

## 6. Known limitations
- Port 8000 is bound to 127.0.0.1; the public entry is Nginx on 80/443 (see section 7).
- The embedding and reranking models are downloaded on the first start and kept in the `hf_cache` volume; a start with an empty volume needs internet. A fully offline start is untested.
- Backup/restore: not written yet (Mission 5).

## 7. Reverse proxy, HTTPS and firewall (Mission 2)

Files: `proxy/default.conf` (Nginx), `docker-compose.yml` (api, nginx, `hf_cache` volume),
`proxy/certs/` (certificate and key, ignored by Git, never commit them).

### Certificate (self-signed, 365 days)
```bash
mkdir -p proxy/certs
openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
  -keyout proxy/certs/rag.key -out proxy/certs/rag.crt \
  -subj "/CN=ubuntu2026" \
  -addext "subjectAltName=DNS:localhost,DNS:ubuntu2026,IP:127.0.0.1,IP:10.0.2.15"
chmod 600 proxy/certs/rag.key
```
The certificate made on 2026-11-28 expires on 2027-11-28. To renew: run the command again, then
`docker compose restart nginx`. Browsers warn about a self-signed certificate; that is expected.

### Start and validate
```bash
docker run --rm -v "$PWD/proxy/default.conf:/etc/nginx/conf.d/default.conf:ro" \
  -v "$PWD/proxy/certs:/etc/nginx/certs:ro" nginx:alpine nginx -t     # validate before restarting
docker compose up -d
scripts/rag.sh wait
curl -s --cacert proxy/certs/rag.crt https://127.0.0.1/health
```

### Reach it from Windows (VirtualBox NAT)
Add a port-forward rule: host 127.0.0.1:8443 to guest 10.0.2.15:443, then open
`https://127.0.0.1:8443/health`. Compare the certificate SHA-256 in the browser with
`openssl x509 -in proxy/certs/rag.crt -noout -fingerprint -sha256` on the VM.

### What the proxy does
- HTTP on port 80 redirects (301) to HTTPS.
- Security headers: nosniff, X-Frame-Options DENY, Referrer-Policy no-referrer, HSTS with
  max-age=300 (short on purpose, so a local browser is not locked into HTTPS for other services);
  no Nginx version in the `Server` header.
- Rate limit: 5 requests/second per client IP, burst 10, rejected requests get 429.
  Behind VirtualBox NAT every request from the Windows host arrives from the same address
  (10.0.2.2), so they all share one bucket.
- Nginx resolves `api` through Docker's DNS (`resolver 127.0.0.11`), so the API container can be
  recreated without restarting Nginx.

### Firewall
```bash
sudo ufw default deny incoming && sudo ufw default allow outgoing
sudo ufw allow 22/tcp && sudo ufw allow 80/tcp && sudo ufw allow 443/tcp
sudo ufw --force enable
```
Docker-published ports bypass ufw (observed here: 443 was reachable from Windows while ufw had
no rule for it, as Docker's documentation warns). The protection for the API is the loopback
binding `127.0.0.1:8000:8000` in `docker-compose.yml`. Never publish a port without the
`127.0.0.1:` prefix unless it is meant to be public.

### Extra troubleshooting
| Symptom | Cause / fix |
|---|---|
| Browser certificate warning | Expected with a self-signed certificate |
| 429 during tests | Rate limit; wait a second or lower the request rate |
| `nginx -t` fails | Fix `proxy/default.conf` before `docker compose up -d` |

## 8. CI/CD (Mission 3)

Files: `.github/workflows/ci.yml`, `tests/`, `pyproject.toml`, `requirements-ci.txt`, `scripts/ci-local.sh`.

### What runs
- Triggers: push to `main`, pull requests, and manual runs.
- Job `test`: ruff lint, then pytest (10 tests).
- Job `image` (needs `test`): builds the Docker image. On pushes to `main` it also pushes it to the
  GitHub Container Registry as `ghcr.io/<owner>/rag-django-docs`, tags `latest` and `sha-<short commit>`.
  Pull requests build the image but never push it.
- Permissions are read-only, except `packages: write` in the `image` job.
- Actions (major tags read from each action's repository on 2026-12-01): checkout v7, setup-python v7,
  setup-buildx v4, login v4, metadata v6, build-push v7. Python 3.12.

### Run the same checks locally
```bash
scripts/ci-local.sh        # lint + tests in a throwaway container (needs only Docker)
scripts/ci-local.sh fix    # apply ruff's safe fixes first, then review `git diff`
```

### What the tests prove, and what they do not
The 10 tests import the real `api.py` with fake `search` and `generate` modules: authentication
(401 without or with a wrong key), request validation (an empty question returns 422; this is a regression
test for a duplicate class that once disabled it), response shape, search text truncation, and the
`/ready` logic with Ollama up, down, or missing the model. They need no model, index, GPU or Ollama.
They do NOT test retrieval quality (`run_eval.py` needs the index and two models) or answer quality
(`eval_gen.py` needs Ollama). CI therefore cannot catch a regression in either.

### Pinned CI dependencies
`requirements-ci.txt` holds the exact versions of the first green run. To update: edit the versions, run
`scripts/ci-local.sh`, commit. Starlette warns that `httpx` with its test client is deprecated and
suggests `httpx2`; this has not been acted on.

### Cost (checked in GitHub's documentation, 2026-12-01)
- Standard GitHub-hosted runners are free for public repositories; larger runners are always charged.
- GitHub Packages is free for public packages. For the Container registry, storage and bandwidth are
  described as currently free, with at least a month's notice before any change. Private packages on a free
  account get 500 MB of storage and 1 GB of monthly transfer.
- The package showed as Public after the first push. If GitHub changes the policy, the fallback is a local
  registry container (not built yet).

### Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `test` job red | Read the failing step in the Actions log; reproduce with `scripts/ci-local.sh` |
| Lint fails on imports | `scripts/ci-local.sh fix`, then review `git diff` |
| Image push denied | Check `packages: write` in the `image` job and the package's visibility |
| `image` job skipped | Expected when `test` fails (the job needs it) |

## 9. Monitoring (Mission 4)

Files: `src/rag/metrics.py`, `monitoring/` (Prometheus, alert rules, blackbox module, Grafana provisioning and
dashboard), `docker-compose.yml`, `scripts/alert-test.sh`.

### What runs
- The API exposes `/metrics` (`prometheus-client` 0.26.0): `rag_http_requests_total{method,route,status}` and the
  histogram `rag_http_request_duration_seconds`. The `route` label is the matched route template; unknown paths
  share the label `unmatched`, so scanners cannot create endless label values.
- Nginx answers 404 for `/metrics` (a test fails if that rule is removed). Prometheus scrapes `api:8000` directly
  on the Docker network.
- Prometheus scrapes and evaluates rules every 15 s. The blackbox exporter probes `http://api:8000/health` (the
  API itself) and `http://api:8000/ready` (the API plus Ollama and the model). IPv4 is forced because Docker
  blocks IPv6 by default.
- Grafana (13.3.2 when installed) gets its data source (uid `prometheus`) and its dashboard (`RAG service`,
  uid `rag-service`, six panels) from files in `monitoring/grafana/`. Nothing is configured by hand.
- Prometheus, the blackbox exporter and Grafana are pinned by image digest in `docker-compose.yml` (the latest
  at 2026-12-02).
- Ports 9090 and 3000 are bound to 127.0.0.1. The Grafana admin password is `GRAFANA_PASSWORD` in `.env`.

### Open the dashboards from Windows
VirtualBox port forwards cannot reach ports bound to the VM's loopback, so use an SSH tunnel (PowerShell, leave
it open):

    ssh -N -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 ubuntu2026

Then open http://127.0.0.1:3000/d/rag-service (user `admin`) and http://127.0.0.1:9090/alerts.

### Alert rules (`monitoring/alerts.yml`)
| Alert | Condition | For |
|---|---|---|
| OllamaUnreachable | the `/ready` probe fails while the `/health` probe succeeds | 30 s |
| ApiDown | the `/health` probe fails | 30 s |

30 s is a demo value; a real deployment would wait longer. There is no Alertmanager, so nothing is notified.

### Test the alert
    scripts/alert-test.sh 2>&1 | tee ~/alert-test.log

Quit Ollama on Windows and press Enter; wait for `firing`; press Enter and then start Ollama. Results are in
`docs/measurements.md`.

### Rebuild Grafana from the files
    docker compose rm -sf grafana
    docker volume rm "$(docker volume ls --format '{{.Name}}' | grep grafana_data)"
    docker compose up -d grafana

### Troubleshooting
| Symptom | Cause / fix |
|---|---|
| A target shows `down` right after start | The first scrape takes up to about 30 s; check again |
| Probe errors about IPv6 | Keep `preferred_ip_protocol: "ip4"` in `monitoring/blackbox.yml` |
| `/metrics` reachable through Nginx | The `location ^~ /metrics` block in `proxy/default.conf` is missing |
| The dashboard graphs show no data for requests | Only non-probe traffic is plotted; send a few requests through Nginx |
| Changed `GRAFANA_PASSWORD` but the old login still works | Probably the password is applied only when Grafana's database is created (unverified); rebuild the volume as above |

## 10. Second disk for Docker data

Why: the root disk (24.5 GB) was down to 2.1 GB free after the monitoring images and volumes were added.

Layout:
- A second virtual disk, 20 GB (VDI, dynamically allocated), is `/dev/sdb`; `sdb1` is ext4 with label
  `dockerdata`, mounted on `/mnt/data` through `/etc/fstab` (by UUID, `nofail`).
- `/var/lib/docker` and `/var/lib/containerd` are bind mounts of `/mnt/data/docker` and `/mnt/data/containerd`
  (fstab, `nofail`, `x-systemd.requires-mounts-for=/mnt/data`).
- Drop-ins `docker.service.d/10-data-disk.conf` and `containerd.service.d/10-data-disk.conf` set
  `RequiresMountsFor`, so Docker does not start on an empty folder when a mount is missing.

Scripts (in `scripts/setup/`, run in this order):
1. `06-data-disk.sh`: partitions, formats and mounts the disk. It refuses a disk that is not empty or that holds `/`.
2. `07-move-docker.sh`: stops Docker, copies both folders with `rsync -aHAXSx`, verifies with a dry run (expect 0
   differences), renames the old folders to `*.old`, switches the mounts and starts Docker.
3. After a reboot test: `08-remove-old-docker.sh` deletes the `*.old` folders after a typed `DELETE`.

Notes:
- `du` on `/var/lib/docker` while containers run overstates its size (it showed 3.6 GB; the copy was 627 MB).
  `/var/lib/containerd` was 6.96 GB.
- The last line of `07-move-docker.sh` failed after the switch had completed (probably `findmnt` with two paths;
  not confirmed). It was split into two calls. The switch itself was verified afterwards.
- Restoring a VirtualBox snapshot taken before the second disk was attached returns the VM to the old layout and
  detaches the disk.
