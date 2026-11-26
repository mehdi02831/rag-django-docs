# Measurements (Mission 1)

Environment: VirtualBox VM, NAT, 4 CPUs, ~7.3 GiB RAM, 4 GiB swap, Ubuntu 26.04.1.
The language model ran on the Windows host through Ollama, not in the VM.

| Measure | Result |
|---|---|
| Clone repo | 43 s |
| Clone Django docs (depth 1) | 26 s |
| Index build in python:3.12-slim (CPU torch) | 7 min 42 s; 5,571 chunks |
| `docker compose build` | 4 min 12 s |
| `compose up` to `{"ready":true}` | 20 s |
| Hands-off total, clone to ready | about 13 min 23 s (wall clock was longer: 85 min, mostly waiting between steps) |
| Docker image size | 2.08 GB; free disk after build 6.5 GB (24 GB disk) |
| `docker kill` | container stays stopped (manual stop suspends the restart policy) |
| Process killed from the host (crash) | container restarted by itself, restart count 1 |
| VM reboot, no manual action | Docker active; container started 18 s after boot; `/ready` true |
| Ollama link from VM | `/ready` returns `{"ready":true}` via http://10.0.2.2:11434 |
| Auth | `/search` without key: 401; with key: 200 |

Not measured yet: exact time from boot to first `/ready` true, `/ask` latency.
