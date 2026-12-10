# Project tracker: DevOps practice on rag-django-docs (paste this into the next chat)

Written 2026-12-09. Everything marked "verified" was seen in pasted command output; "unconfirmed" means it was
never shown.

## Environment
- Ubuntu 26.04.1 LTS VM, VirtualBox, NAT (Windows host = 10.0.2.2), user vboxuser, host name Ubuntu2026, 4 CPUs, 7.3 GiB RAM, 4 GiB swap.
- Disks: sda 24.5 GB (root; 6.4 GB free last seen) and sdb 20 GB mounted on /mnt/data (Docker data, backups; 12 GB free last seen).
- Access: `ssh ubuntu2026` from Windows (forward 127.0.0.1:2222 to the VM, key id_ed25519_vm), VS Code Remote-SSH,
  HTTPS at https://127.0.0.1:8443 (forward to 443), Grafana/Prometheus through `ssh -N -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 ubuntu2026`.
- Ollama runs on Windows (qwen3.5:4b), reached from the VM at http://10.0.2.2:11434. No GPU in the VM.
- Repo: github.com/mehdi02831/rag-django-docs (public), branch main. Secrets live in `.env` (mode 600, ignored).
- Versions: Docker 29.10.1, Compose v5.8.0, Grafana 13.3.2, prometheus_client 0.26.0, ruff 0.17.6, pytest 9.2.0,
  AWS CLI 2.43.3, AWS Emulator 1.0.1105 (commit bcaf1c4d, deb sha256 074d226a...be18d), OpenTofu v1.13.11, AWS provider 6.75.0.

## Done and verified
- Setup phases 1 to 4: basics, Git and GitHub SSH key, SSH server and VS Code Remote-SSH, Docker Engine and Compose.
- Mission 1 (server): index build 7 min 42 s, image build 4 min 12 s; crash restart works; reboot brings the stack back.
- Mission 2 (Nginx, HTTPS, ufw): only 22/80/443 listen, API on loopback; fingerprint of the certificate matched from Windows.
- Mission 3 (CI/CD): 11 green runs on main, 1 min 53 s to 2 min 22 s (median 2 min 14 s); a broken commit failed in 13 s with the image job skipped.
- Mission 4 (monitoring): alert firing 41 s after Ollama quit (two runs); dashboard rebuilt from files; reboot kept history.
- Second disk: Docker data moved (0 differences), reboot-tested, old folders deleted (root 2.1 GB to 9.0 GB free).
- Mission 5 (backups and IaC): backup 4 s, restores verified, corrupted archive refused, OpenTofu idempotent (0/0/0), recovery after an emulator restart 68 s.

## Bugs found and fixes
- `docker kill` leaves a container down (manual stop suspends the restart policy); killing the process from the host restarts it.
- Duplicate Ask/Answer classes in api.py silently disabled the empty-question check; fixed, regression test added.
- Early timing figures included my own waiting time; corrected to figures taken inside single commands.
- Files without a trailing newline broke appends; configuration files are rewritten whole.
- VirtualBox forwards cannot reach ports bound to the VM's loopback; use an SSH tunnel.
- Docker-published ports bypass ufw; the protection is binding the API to 127.0.0.1.
- Alert test recovery numbers are lower bounds (Ollama was already reachable at the first poll).
- The Docker data move script failed on its last line (findmnt with two paths) after the switch had completed; fixed.
- A `read` prompt inside a pasted block swallowed the installer line; steps that need a password now run alone.
- The emulator loses everything on stop or idle; versioned downloads returned 403, so `latest` is pinned by sha256.

## Unconfirmed or not done
- VirtualBox snapshots mission4-done, mission5-iac-ok, mission5-done: never shown to me, check the Snapshots tab.
- Not measured: `/ask` latency in the VM, a restore into the live data/index, long emulator runs.
- No off-machine backup, no Alertmanager, no build cache in CI, Actions not pinned by commit hash, optional kind/k3s and Helm not started.

## Resume
    scripts/rag.sh status        scripts/emulator.sh status        git status -sb
Disk space: run `scripts/disk-report.sh`, then ask for the keep/remove list.
