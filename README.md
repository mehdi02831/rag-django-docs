# Django Docs RAG: local, measured

A retrieval-augmented question-answering system over the official Django
documentation. Everything runs locally: no paid APIs, and no question or document
leaves the machine at query time. Every answer lists the passages it was built from.

Tested on one machine (Windows, 16 GB RAM, RTX 5060 with 8 GB VRAM). All timings below come from it.

## DevOps deployment at a glance

The service runs on an Ubuntu 26.04 VM (VirtualBox, NAT; Ollama stays on the Windows host). Every row below is a
measurement from this repository's own runs; the model ran on the Windows host, so no timing here includes model speed.

| Area | What was built | Measured |
|---|---|---|
| Run as a server | Docker Compose stack, index built in a python:3.12 container, `scripts/rag.sh` | About 12 min 20 s of hands-off build steps (26 s + 7 min 42 s + 4 min 12 s). A killed process restarted by itself. After a reboot the container was up 18 s after boot (one run) |
| Reverse proxy and HTTPS | Nginx, self-signed certificate, security headers, rate limit, ufw | Listening ports 22, 80, 443; the API on loopback only. `/ask` without the key: 401. 30 quick requests: 12 x 200, 18 x 429 |
| CI/CD | GitHub Actions: ruff, 15 pytest tests, image build and push to GHCR (public) | Cold pipeline 2 min 20 s (10 tests at the time). A deliberately broken commit failed in 13 s and the image job was skipped |
| Monitoring | Prometheus, blackbox exporter, Grafana with a provisioned dashboard, alert rules | Ollama quit on purpose: alert firing 41 s later (two runs); cleared at least 17 s after restart. Prometheus history survived a reboot |
| Second disk | Docker data moved to a 20 GB virtual disk, bind-mounted | Root free space 2.1 GB to 9.0 GB; copy verified with 0 differences; reboot-tested |
| Backups and infrastructure as code | Backup and restore scripts, AWS Emulator, OpenTofu bucket | Backup 4 s; restore 3 s (emulator) and under 1 s (local); a corrupted archive was refused. Second apply: 0 added, 0 changed, 0 destroyed. Recovery apply after an emulator restart: 68 s |

Where things are: `scripts/setup/` (numbered setup scripts 01 to 10), `scripts/` (start, backup, restore, test and
probe scripts), `proxy/`, `monitoring/`, `infra/`, `.github/workflows/ci.yml`, `tests/`, `docs/runbook.md`
(install, start, test, back up, restore, troubleshoot), `docs/measurements.md` (all numbers) and `docs/TRACKER.md`
(status of the whole project).

### Honest limitations (all in one place)
- One VM on a Windows host behind NAT; most timings are single runs, and alert timings have about 15 s resolution.
- Backups: the emulator keeps data in memory only, and the local copy sits on the same VM. There is no off-machine
  backup. The emulator is a test tool and is not a security test.
- The certificate is self-signed and HSTS is short on purpose. Alerts are only visible in Prometheus and Grafana;
  there is no Alertmanager, and the 30 s alert delay is a demo value.
- Nginx rate-limits by client IP; behind NAT all Windows traffic shares one bucket, and rejected (429) requests never
  reach the API's metrics.
- CI checks the API wiring with fake search and generate modules. Retrieval and answer quality (`run_eval.py`,
  `eval_gen.py`) are not run in CI.
- GitHub Actions are pinned by major version tag, not by commit hash. Container images are pinned by digest.
- The API skips authentication if `API_KEY` is unset; the compose file refuses to start without it.
- Not measured: `/ask` latency in the VM, a restore into the live `data/index`, long-running behaviour of the emulator.

## Architecture

    Django docs (.txt) -> paragraph chunking (~1000 chars, release notes excluded, 5,550 chunks)
      -> embeddings (all-MiniLM-L6-v2) + BM25 index
      -> hybrid retrieval (Reciprocal Rank Fusion)
      -> local LLM (Ollama, qwen3.5:4b, temperature 0, fixed seed) with a strict grounded prompt
      -> FastAPI: /  (chat page), /ask, /search, /ready, /health      [Docker]
      -> n8n workflow: webhook -> /ask -> route refusals to "escalate"

Features:

- **Chat page** at `/`, served by the API itself (no external requests). Answers carry
  numbered citations; clicking one opens the exact passage the model was given.
- **Refusal**: when the documentation does not cover a question, the system says so
  instead of guessing.
- **`/ready`** reports whether the language model is reachable and installed.
- **API key** (`X-API-Key`) required on `/ask` and `/search`.
- **n8n** routes refused questions to an escalation branch (tested by hand).

## Evaluation set

50 questions written for this project: 40 answerable (each with the Django doc file(s)
that answer it) and 10 unanswerable (Stripe, Kubernetes, Celery, GraphQL, ...). A
retrieval hit means the right file appears in the top k. One answerable question is
2.5 points. `eval_set/questions.before.jsonl` is the label file before the correction below.

### Label correction

After the first full run, 4 labels (class-based views, F expressions, 404, database
index) were widened because the system cited other pages that also answer the question.
The added pages were checked by matching headings and code examples in the docs; they
were not read in full. Both result sets are shown (before -> after). The ranking between
variants is the reliable part; the absolute "after" scores are more lenient.

## Retrieval results (40 answerable questions)

| Variant | recall@1 | recall@5 | recall@10 | MRR | latency |
|---|---|---|---|---|---|
| Dense | 0.60 -> 0.65 | 0.95 -> 0.97 | 0.97 -> 0.97 | 0.749 -> 0.781 | 7 ms |
| BM25 | 0.55 -> 0.60 | 0.88 -> 0.95 | 0.95 -> 1.00 | 0.685 -> 0.741 | 3 ms |
| **Hybrid (RRF)** | 0.68 -> **0.75** | 0.93 -> 0.97 | 0.95 -> 0.97 | 0.787 -> **0.852** | 13 ms |
| Hybrid + rerank | 0.57 -> 0.68 | 0.93 -> 0.97 | 0.95 -> 0.97 | 0.710 -> 0.795 | 1834 ms |

Hybrid is about 4 questions ahead of dense at rank 1, and has the best MRR. A
cross-encoder reranker did not beat hybrid and is about 140x slower on CPU (it was
never tried on the GPU), so it is optional and off. One question is still missed by
dense and hybrid: "run code after a model is saved" (a vocabulary gap: the docs say
"signal" and `post_save`).

## Generation results (40 answerable + 10 unanswerable)

| Metric | Before label fix | After |
|---|---|---|
| False refusals (answerable but refused) | 0/40 | 0/40 |
| False answers (unanswerable but answered) | 1/10 in one run, 0/10 in later runs | 0/10 |
| Answered, cited none of the expected files | 5-6 | 2 |

Runs use temperature 0 and a fixed seed, and repeated runs of the evaluation gave
the same lists. Before that setting, the same Celery question was answered once and
refused once. Only 3 of the 10 unanswerable questions were used while tuning the
prompt; the other 7 were not. Ten questions are too few to quote a refusal rate.

"Cited none of the expected files" is a file-level check, so a correct answer built
from an unlisted page counts against the system. Of the 2 remaining cases, one is the
retrieval miss above; the other was not investigated.

## Framework comparison (first 23-question set)

The same retrieval and prompt were wrapped in LangChain and in LlamaIndex.

| Pipeline | false refusals | false answers | s/question |
|---|---|---|---|
| Manual | 0/20 | 0/3 | 5.1 |
| LangChain | 0/20 | 0/3 | 1.8 |
| LlamaIndex | 1/20 | 0/3 | 12.7 |

Quality was the same except one hedged LlamaIndex answer; the frameworks changed
convenience and latency, not accuracy. The speed differences are unexplained.

## ReAct agent

A hand-written agent loop (tool: `search_docs`) rewrote one query and fixed the
retrieval miss above ("run code after a model is saved" -> `post_save`). It was run on
3 questions only. It has not been benchmarked on the full set, so it is not a
measured improvement.

## Failure analysis

- Vocabulary gap: dense and BM25 both miss questions that avoid the docs' own terms.
- An LLM "verifier" step was tried and dropped: the 4B model answered NO to valid answers.
- A strict prompt stopped an early hallucinated Stripe answer. It was tuned on that
  case, which is why only the 7 later unanswerable questions count as a fair test.
- Without a fixed seed, refusals and the "cited none" count changed between runs.
- Answers sometimes include a claim not found in the cited passage. The clickable
  passages exist so a reader can check, but nothing verifies it automatically.
- A silent refusal hid a bug: the n8n node sent an empty question and the API
  answered "I don't know". Empty questions are now rejected with an error (422).

## Limitations

- 40 answerable and 10 unanswerable questions: small, with labels partly written from
  memory and 4 widened after looking at failures.
- Citation correctness is not verified automatically.
- Only English questions were tested.
- One shared API key, no rate limiting, no HTTPS, one request at a time: do not
  expose this to the internet.
- The Docker setup depends on Ollama running on the host machine.
- Source links in the chat page are built from file paths and not all checked.
- n8n was tested by hand only. Check n8n's licence terms before any commercial use.

## Privacy (RGPD)

- All processing is local: embeddings, the LLM (Ollama), the API and n8n run on the machine.
- No external API call at query time. Models are downloaded from Hugging Face on the first start and cached in a Docker volume (`hf_cache`); they are fetched again only if that volume is deleted.
- The corpus is public documentation; no personal data is ingested.
- The API does not store questions. n8n keeps execution data locally by default, so
  set a retention policy before using real user questions.
- n8n's optional AI Assistant sends data to an external provider and is not used.
- This describes the design, not legal advice.

## Run

1. Install Ollama, then `ollama pull qwen3.5:4b`.
2. Clone the Django docs (not committed): `git clone --depth 1 https://github.com/django/django.git data/django`
3. Create a key and put it in `.env` (never commit it):

       python -c "import secrets; print(secrets.token_urlsafe(32))"
       # .env:  API_KEY=<the value>

4. Build the index, then start the API:

       python src/rag/build_index.py
       docker compose up --build

5. Open `http://127.0.0.1:8000` (chat page) and `http://127.0.0.1:8000/ready`.
   Direct API calls need the header `X-API-Key`.
6. Evaluation: `python src/rag/run_eval.py` (retrieval), `python src/rag/eval_gen.py` (generation).
7. n8n (optional):

       docker run -it --rm -p 5678:5678 -v n8n_data:/home/node/.n8n docker.n8n.io/n8nio/n8n

   Import `n8n/workflow.json`, then create a Header Auth credential named `X-API-Key`
   for the HTTP Request node.

## Run on an Ubuntu VM (VirtualBox, tested 2026-11-26)

The Run steps above assume Python works on the host and Ollama is on the same machine.
On an Ubuntu 26.04 VM with Ollama on the Windows host, steps 3 and 4 change:

- `.env` needs two values: `API_KEY` and `OLLAMA_URL` (see `.env.example`). Under VirtualBox NAT the
  Windows host is `http://10.0.2.2:11434`; `host.docker.internal` would point at the VM itself.
- The index is built inside a `python:3.12-slim` container, because the VM's Python 3.14 is newer than
  the libraries support.
- `scripts/rag.sh start|stop|status` wraps `docker compose` and waits for `/ready`.

Full steps, tests and troubleshooting: `docs/runbook.md`. Raw numbers: `docs/measurements.md`.

### Measurements (Mission 1)

The language model ran on the Windows host through Ollama, not in the VM.

| Measure | Result |
|---|---|
| Single-command build steps (Django docs clone, index build, image build) | about 12 min 20 s (26 s + 7 min 42 s + 4 min 12 s); warm container recreate to first working `/search`: 17.5 s |
| Image size / free disk after build | 2.08 GB / 6.5 GB of a 24 GB disk |
| Process killed from outside Docker | container restarted by itself |
| `docker kill` (manual stop) | stays stopped; restart policy is suspended |
| VM reboot, no manual action | container up 18 s after boot, `/ready` true |
| Auth | `/search` without key: 401; with key: 200 |

### Limitations of this deployment

- Port 8000 is bound to 127.0.0.1; the public entry is Nginx on 80/443 (self-signed certificate).
- The embedding and reranking models are downloaded on the first start and kept in the `hf_cache` volume; a start with an empty volume needs internet. The API still contacts the Hugging Face Hub at every start (token warning in the logs); a fully offline start is untested.
- Backups are a rehearsal in the AWS Emulator (memory only) plus a local copy on the same VM; there is no off-machine copy (see Backups). Alerts are visible in Prometheus and Grafana only; nothing is notified.
- Not measured: `/ask` latency in the VM, boot-to-first-ready timing beyond the 18 s container start.

## CI/CD (GitHub Actions)

On every push to `main` and every pull request: ruff lint and 10 pytest tests (no GPU, model or index needed),
then a Docker image build. Pushes to `main` publish the image to the GitHub Container Registry
(`ghcr.io/<owner>/rag-django-docs`, tags `latest` and `sha-<commit>`).

| Measure | Result |
|---|---|
| Full pipeline on `main`, cold (lint, tests, image build and push) | 2 min 20 s |
| Image build step, no cache | 1 min 39 s |
| Deliberately broken commit (empty question accepted again) | `test` failed after 13 s; image job skipped; run took 17 s |

Cost: free for this public repository (standard runners and public packages are free in GitHub's documentation;
the Container registry is described as currently free, with a month's notice before any change).

Limits: CI checks the API wiring with fake search and generate modules. It does not run retrieval or
generation evaluations; they need the index, two models and Ollama. Details: `docs/runbook.md`, section 8.

## Monitoring (Prometheus, Grafana)

The API exposes request count and latency at `/metrics` (Nginx returns 404 for it). Prometheus scrapes it and
probes `/health` and `/ready`; Grafana shows a six-panel dashboard provisioned from files. An alert fires when
`/ready` fails while `/health` still answers, which means Ollama is down.

| Measure (Ollama quit on purpose, two runs) | Result |
|---|---|
| Failed probe visible in Prometheus | 4 s, 4 s |
| Alert pending / firing | 12 s and 8 s / 41 s and 41 s |
| `ApiDown` fired | no |
| After restarting Ollama: probe succeeds / alert clears | 6 s / 17 s (lower bounds) |

Resolution is about 15 s (the scrape interval). Limits: requests rejected by Nginx's rate limit (429) never reach
the API, so API metrics undercount them; the 30 s alert delay is a demo value; there is no Alertmanager, so
nothing is notified; Prometheus and Grafana listen on the VM's loopback only and are reached through an SSH
tunnel (`docs/runbook.md`, section 9). Docker's data lives on a second virtual disk (section 10).

## Backups and infrastructure as code (AWS Emulator, OpenTofu)

`scripts/backup.sh` archives the index and the evaluation set with a checksum manifest, keeps a local copy in
`/mnt/data/backups` and uploads one to an S3 bucket in the AWS Emulator. `scripts/restore.sh` restores either copy
into a staging folder after checking the archive's sha256 and every file. The bucket and its settings are defined in
OpenTofu (`infra/main.tf`).

| Measure | Result |
|---|---|
| Backup / restore from the emulator / restore from the local copy | 4 s / 3 s / under 1 s; files identical to the live ones |
| Corrupted archive | refused, nothing extracted |
| Applying the OpenTofu code twice | second plan: No changes; second apply: 0 added, 0 changed, 0 destroyed |
| After an emulator restart (everything lost) | plan: 5 to add; apply and a new backup and restore worked (68 s) |

Limits: the emulator keeps data in memory only, so its copy of a backup disappears when it stops, idles out or the
VM reboots. The local copy sits on the same VM, so there is no off-machine backup. The emulator is a test tool, not
a security test. Details: `docs/runbook.md`, section 11.
