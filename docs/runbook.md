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
| Container recreated with no internet | It downloads two models (embedding + reranker) at startup (see limitations) |

## 6. Known limitations
- Port 8000 is published on all interfaces until Mission 2 binds it behind a proxy.
- The embedding and reranking models are fetched from Hugging Face when the container starts; a recreated container needs internet.
- Backup/restore: not written yet (Mission 5).
