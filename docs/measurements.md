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

## Mission 4: monitoring

| Measure | Result |
|---|---|
| Tests after adding `/metrics` | 15 passed locally (10 existing + 5 new); CI image job for that commit: 1 min 27 s, cold |
| `/metrics` direct on the API's loopback port / through Nginx | 200 / 404 |
| Prometheus targets (prometheus, rag-api, rag-health, rag-ready) | all up; both probes 1 |
| Memory after start (`docker stats`) | Grafana 525 MiB, API 416 MiB, Prometheus 92 MiB, blackbox 21 MiB, Nginx 7 MiB |
| Disk cost of the three monitoring images | free space fell from 5.8 GB to 3.3 GB; the images' sizes add up to 2.48 GB |
| Fault test, Ollama quit on Windows (two runs): failed probe visible | 4 s, 4 s |
| Alert pending | 12 s, 8 s |
| Alert firing | 41 s, 41 s (30 s `for:` + probe and evaluation cycles) |
| `ApiDown` during the tests | did not fire |
| Recovery, run 2: probe succeeds again / alert clears | 6 s / 17 s after pressing Enter; Ollama was already reachable at the first poll, so these are lower bounds |
| Resolution of these numbers | about 15 s (scrape interval) plus the delay of pressing Enter |
| Grafana volume deleted and recreated | data source (uid `prometheus`) and dashboard (6 panels) came back with no manual step |
| Dashboard in a browser through an SSH tunnel | confirmed by the user: all panels and both pages displayed as described |
| Reboot with monitoring | five containers up with no manual action; Prometheus history kept (192 to 223 samples over 3 days); dashboard still provisioned |

## Disk: second virtual disk for Docker data

| Measure | Result |
|---|---|
| Root disk free before / after the move and deletion of the old folders | 2.1 GB / 9.0 GB (24.5 GB disk, 61% used) |
| Data moved | 627 MB (`/var/lib/docker`) + 6.96 GB (`/var/lib/containerd`) |
| Copy verification | 0 differences for both folders (rsync dry run) |
| Old folders deleted | 602 MB + 6.4 GB |
| Reboot after the move | both bind mounts and the drop-in dependencies active; Docker and all five containers up with no manual action |
| `/mnt/data` after the move | 6.9 GB used, 12 GB free |

Not measured: `/ask` latency, boot-to-first-ready timing, the exact start time of the move.

## Mission 5: backups, AWS Emulator, OpenTofu

| Measure | Result |
|---|---|
| Emulator install | version 1.0.1105; AWS key fingerprint matched; gpg: Good signature from "SSM Publishing" |
| Smoke test | account 000000000000; listening on 127.0.0.1 only; 20 MiB multipart upload and download identical (sha256) |
| Emulator memory | 377 MiB right after start; 450 MiB after the 20 MiB round trip (its guide says about 160 MiB idle) |
| S3 probe (16 reads, 5 settings) | 9 reads OK; 7 answered with AWS's normal "not configured" errors; 0 NotImplemented; the 5 settings were accepted and read back correctly; temporary bucket deleted |
| Backup archive | 4 files (index and evaluation questions), 9,311,555 bytes; backup (local copy and emulator upload) 4 s |
| Restore from the emulator / from the local copy | 3 s / under 1 s; checksums ok; `diff -r` identical to the live files |
| Corrupted archive (one byte changed) | refused by the sha256 check; nothing extracted |
| Whole backup test | 7 s |
| OpenTofu apply of 5 resources / recovery apply after an emulator restart | 66 s / 68 s |
| Idempotence | second plan: No changes (exit code 0); second apply: 0 added, 0 changed, 0 destroyed |
| After an emulator restart | 0 buckets; plan shows 5 to add; apply restores all five settings; backup and restore work again |
| Infrastructure test | 20 of 20 checks passed in 225 s |
| Disk cost | AWS provider 6.75.0: `infra/.terraform` is 778M according to `du`; root free space fell from 7.2 GB to 6.4 GB |
| Restore from the local copy with the emulator stopped | passed: restored from the local copy with the emulator stopped, files identical to the live files |

Not measured: behaviour of the emulator over long periods, a restore into the live `data/index`, the cleanup of old
local backups, why an apply of 5 small resources takes about a minute.

## CI history (GitHub Actions run list, read on 2026-12-10)

| Measure | Result |
|---|---|
| Runs on `main` | 11, all green (commits f006f63 to 8715003), 1 min 53 s to 2 min 22 s each, median 2 min 14 s |
| Pull request with the deliberately broken commit | failed, 17 s in total |
| Latest image build (docs-only commit 8715003) | 1 min 27 s, 0% cached |

Every push, including docs-only ones, runs the whole pipeline: no path filter and no build cache are configured.
