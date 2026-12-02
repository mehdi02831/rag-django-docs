# Measurements

Environment: VirtualBox VM, NAT, 4 CPUs, ~7.3 GiB RAM, 4 GiB swap, Ubuntu 26.04.1, Docker 29.10.1.
The language model ran on the Windows host through Ollama, not in the VM.
Only times taken inside a single command are reported; times that include waiting for a person are left out.

## Mission 1: run it like a server

| Measure | Result |
|---|---|
| Clone Django docs (depth 1) | 26 s |
| Index build in python:3.12-slim (CPU torch) | 7 min 42 s; 5,571 chunks |
| `docker compose build` | 4 min 12 s |
| Sum of the three single-command steps | about 12 min 20 s |
| Docker image size | 2.08 GB; free disk after build 6.5 GB (24 GB disk) |
| Warm container recreate to first working `/search` (models cached) | 17.5 s |
| `docker kill` | container stays stopped (manual stop suspends the restart policy) |
| Process killed from the host (crash) | container restarted by itself; checked about 3 s after the kill |
| VM reboot, no manual action | Docker active; container started about 18 s after boot; `/ready` true |
| Ollama link from VM | `/ready` returns `{"ready":true}` via http://10.0.2.2:11434 |
| Auth | `/search` without key: 401; with key: 200 |

## Mission 2: reverse proxy and HTTPS (VM-side results)

| Measure | Result |
|---|---|
| Port 8000 before | published on all interfaces (`0.0.0.0:8000`); baseline curl not captured |
| Port 8000 after, via the VM's network address 10.0.2.15 | refused (`000`); bound to 127.0.0.1 only |
| Listening TCP ports (`ss`) | 22 (SSH), 80, 443 on all interfaces; 8000 on loopback only |
| HTTP on port 80 | 301 redirect to HTTPS |
| HTTPS with the self-signed certificate as trust anchor | `/health` OK, no verification error |
| Security headers | nosniff, X-Frame-Options DENY, Referrer-Policy no-referrer, HSTS 300 s; no Nginx version |
| `/ask` without key via HTTPS | 401 |
| `/search` with key via HTTPS | 200 |
| Rate limit (5 r/s per IP, burst 10): 30 quick requests | 12 x 200, 18 x 429 |
| API recreated behind the proxy | `/ready` true through Nginx; models stayed in the `hf_cache` volume |

## Mission 2: Windows side and host firewall

| Measure | Result |
|---|---|
| Browser on Windows via VirtualBox forward 127.0.0.1:8443 to VM:443 | `{"status":"ok"}`; certificate SHA-256 in the browser equals the one printed by openssl on the VM |
| `/search` without key from Windows (curl.exe -k) | 401 |
| ufw enabled, default deny incoming, only 22/tcp allowed | active, enabled at boot |
| HTTPS from Windows with no 443 rule in ufw | still reachable: Docker-published ports bypass ufw |
| SSH from Windows after a VM restart with ufw enabled | works |
| Stack after a Windows and VM restart, no manual action | both containers up, `/ready` true |

Not measured yet: `/ask` latency, boot-to-first-ready timing.

## Mission 3: CI/CD

| Measure | Result |
|---|---|
| First CI run on `main` (commit f006f63): lint, tests, image build and push; cold, no build cache | 2 min 20 s total, success |
| Image build step in that run | 1 min 39 s, 0% cached |
| Image tags published | `latest`, `sha-f006f63`; package shown as Public |
| Deliberately broken commit (empty question allowed again) in a pull request | `test` job failed after 13 s: 1 failed, 9 passed (`test_ask_empty_question_is_rejected`, 200 != 422); whole run 17 s |
| `image` job on the broken commit | skipped (it needs `test`) |
| Lint on the broken commit | passed (the break is not a style problem; only the test caught it) |
| Same lint + tests locally in a container | 10 passed (pytest reported 0.18 s) |

Not measured: the `test` job's own duration, a cached rebuild, pulling the image from the registry on the VM.
