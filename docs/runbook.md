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
- Backups: see section 11. The emulator copy is memory-only, the local copy is on the same VM, and there is no off-machine copy.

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

## 11. Backups, AWS Emulator and OpenTofu (Mission 5)

Scripts: `scripts/setup/09-aws-cli.sh`, `scripts/setup/10-aws-emulator.sh`, `scripts/emulator.sh`,
`scripts/backup.sh`, `scripts/restore.sh`, `scripts/backup-test.sh`, `scripts/s3-probe.sh`,
`scripts/iac-test.sh`; configuration in `infra/`.

### Read this first
- The AWS Emulator keeps everything in memory and deletes it when it stops (its user guide says so). An idle
  timeout, an emulator restart or a VM reboot empties it. A bucket left running overnight was gone the next
  afternoon (cause not confirmed: idle timeout or VM restart), and the infrastructure test restarts the emulator
  on purpose. So the emulator copy of a backup rehearses the mechanics; it is not safekeeping.
- The durable copy is the local archive in `/mnt/data/backups` (the newest 5 are kept; the cleanup was never
  exercised). It lives on the VM's second disk, so it does not survive losing the VM or that disk. There is no
  off-machine copy; that would need storage outside the free, no-card setup.
- The emulator is for building and testing. It is not a security test: it does not evaluate IAM policies the way
  AWS does. It listens on 127.0.0.1:9297 only and has one account (000000000000).
- It generates new credentials and a new certificate at every start, in `~/.aws/emulator/9297/`. Load them into a
  shell with `eval "$(scripts/emulator.sh env)"`, which also unsets real AWS credentials. Never put real AWS
  credentials on this machine.

### Install
    scripts/setup/09-aws-cli.sh        # AWS CLI v2 for the current user (~/.local/bin), AWS's own installer
    scripts/setup/10-aws-emulator.sh   # emulator Debian package, signature checked

`10-aws-emulator.sh` aborts unless AWS's signing key fingerprint equals the published
`98BC F336 A3BE 53B7 34E9 67C5 2E5B F49B D940 F624`, verifies the package signature, installs it, and turns
telemetry off in `~/.aws/emulator/config.toml`.

Version pin: the versioned file names built from `versions.json` returned 403 for the 15 highest versions, so the
script installed `latest/` (that package grew from 246 MB to 288 MB in one day). The installed build is
`1.0.1105`, release date 2026.12.06, commit `bcaf1c4dd59b5d7a6a050810977396ac99a64c25`, package sha256
`074d226aea1cfe89d5c26ec0a62015e80f0feeee448e4f41835beb34665be18d`. Check with `aws-emulator -v`.

OpenTofu (v1.13.11, MPL-2.0; Terraform has been under the BUSL 1.1 licence since 1.6.0) is installed with its
standalone installer, which per its documentation verifies downloads with cosign or GnuPG (GnuPG was present):

    curl --proto '=https' --tlsv1.2 -fsSL https://get.opentofu.org/install-opentofu.sh -o install-opentofu.sh
    chmod +x install-opentofu.sh        # read it first
    sudo -v                             # a separate step, so the password prompt cannot swallow other input
    ./install-opentofu.sh --install-method standalone
    rm -f install-opentofu.sh

It put `tofu` in `/usr/local/bin`.

### Use
    scripts/emulator.sh start|stop|status|env    # idle timeout 7200 s; EMULATOR_IDLE_TIMEOUT=28800 for longer
    scripts/backup.sh                            # local copy in /mnt/data/backups + upload to the emulator
    scripts/restore.sh s3|local [archive|latest] [target-dir]
    scripts/backup-test.sh                       # backup, both restores, corrupted-archive test
    scripts/s3-probe.sh                          # which S3 calls and settings the emulator accepts
    scripts/iac-test.sh                          # OpenTofu plan/apply, idempotence, recovery after a restart

The backup holds `data/index` and `eval_set` plus a `MANIFEST.sha256` of every file. There are no saved
evaluation result files in this repository, so none are backed up. `restore.sh` extracts into a staging folder
(default `~/restore-staging/<archive>`), refuses a non-empty target, checks the archive's sha256 before extracting
and every file against the manifest afterwards. It never writes into `data/index`. Copying a restored index into
place yourself is not scripted and was not tested.

### OpenTofu (`infra/`)
- `main.tf` creates the bucket `rag-backups` with a tag, versioning, default encryption (AES256), a public-access
  block and a lifecycle rule (objects under `backups/` expire after 30 days).
- The provider (hashicorp/aws 6.75.0, constraint `~> 6.0`, pinned by `.terraform.lock.hcl`) skips the credential,
  account-ID and metadata checks, uses path-style addressing and points the S3 endpoint at 127.0.0.1:9297. No key
  is in the code: credentials and the certificate come from the environment that `scripts/emulator.sh env` sets.
- The state file `infra/terraform.tfstate` is local and ignored by Git. The emulator loses everything when it
  stops, so after a restart the next plan shows 5 resources to add; applying re-creates them.
- `infra/.terraform` (the provider) takes 778 MB.

    eval "$(scripts/emulator.sh env)"
    tofu -chdir=infra init
    tofu -chdir=infra plan
    tofu -chdir=infra apply

### Troubleshooting
| Symptom | Cause / fix |
|---|---|
| "emulator is not running" | `scripts/emulator.sh start` (it also stops by itself after the idle timeout) |
| `aws: command not found` | `export PATH="$HOME/.local/bin:$PATH"` |
| Certificate or 403 errors | The environment from an earlier start is stale; run `eval "$(scripts/emulator.sh env)"` after every start |
| `iac-test.sh` stops: bucket already exists | Something other than OpenTofu created it; remove it (`aws s3 rb s3://rag-backups --force`) if its contents do not matter |
| Buckets and objects are gone | Expected after a stop, idle timeout or reboot: `tofu apply`, then restore from the local copy |
| 403 on the versioned `.deb` | See "Version pin" above; install `latest/` and record the version and sha256 |
