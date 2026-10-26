# Django Docs RAG: local, measured

A retrieval-augmented question-answering system over the official Django
documentation. Everything runs locally: no paid APIs, no data leaves the machine.

## Architecture

    Django docs (.txt) -> paragraph chunking (~1000 chars, release notes excluded)
      -> embeddings (all-MiniLM-L6-v2) + BM25 index
      -> hybrid retrieval (Reciprocal Rank Fusion)
      -> local LLM (Ollama, qwen3.5:4b) with a strict grounded prompt
      -> FastAPI (/ask, /search, /health)  [Docker]
      -> n8n workflow: webhook -> /ask -> escalate refusals

## Retrieval results (40 answerable questions)

Labels were widened for 4 questions after inspecting failures (class-based views,
F expressions, 404, database index). Both tables are shown. The ranking between
variants is the reliable part; absolute scores in the second table are more lenient.

| Variant | recall@1 | recall@5 | recall@10 | MRR | latency |
|---|---|---|---|---|---|
| Dense | 0.60 -> 0.65 | 0.95 -> 0.97 | 0.97 -> 0.97 | 0.749 -> 0.781 | 7 ms |
| BM25 | 0.55 -> 0.60 | 0.88 -> 0.95 | 0.95 -> 1.00 | 0.685 -> 0.741 | 3 ms |
| **Hybrid (RRF)** | 0.68 -> **0.75** | 0.93 -> 0.97 | 0.95 -> 0.97 | 0.787 -> **0.852** | 13 ms |
| Hybrid + rerank | 0.57 -> 0.68 | 0.93 -> 0.97 | 0.95 -> 0.97 | 0.710 -> 0.795 | 1834 ms |

(before -> after label correction). Hybrid is about 4 questions ahead of dense at
rank 1. The cross-encoder does not beat hybrid and is about 140x slower.
Remaining miss: "run code after a model is saved" (vocabulary gap; the ReAct agent
fixed it on one example, not measured on the full set).

## Generation results (40 answerable + 10 unanswerable)

| Metric | Before label fix | After |
|---|---|---|
| False refusals | 0/40 | 0/40 |
| False answers | 1/10 first run, 0/10 later | 0/10 |
| Answered, cited none of the expected files | 5-6 | 2 |

Runs use temperature 0 and a fixed seed; results were identical across repeated runs.
7 of the 10 unanswerable questions were never used to tune the prompt.

## ReAct agent

A hand-written agent loop (tool: `search_docs`) rewrote one query and fixed the single
retrieval miss ("run code after a model is saved" -> `post_save`). That is one example,
not a measured improvement. Not yet benchmarked on the full set.

## Failure analysis

- Vocabulary gap: dense and BM25 both miss questions that avoid the docs' own terms.
- A "verify with the LLM" step was tried and dropped: the 4B model gave false NOs.
- A strict prompt stopped an early hallucinated Stripe answer; tuned on that case,
  so the 0/3 false-answer result is partly circular.
- Answers sometimes include claims without citations (model drifting from the prompt).
- Labels are file-level, so a correct answer from an unlisted file can count as a miss.

## Limitations

- Only 20 answerable and 3 unanswerable questions; one question = 5 points.
- Outputs vary between runs (sampling).
- Citation correctness is not verified automatically.
- n8n flow tested by hand only.

## RGPD / privacy

- All processing is local: embeddings, LLM (Ollama) and n8n run on the machine.
- No external API calls at query time. Models are downloaded once from Hugging Face.
- The corpus is public documentation; no personal data is ingested.
- Questions are not stored by the API. n8n keeps execution data locally by default,
  so set a retention policy before using real user questions.
- n8n's optional AI Assistant sends data to an external provider and is not used.

## Run

    ollama pull qwen3.5:4b
    python src/rag/build_index.py
    docker compose up --build
    # n8n: docker run -it --rm -p 5678:5678 -v n8n_data:/home/node/.n8n docker.n8n.io/n8nio/n8n

The Django docs are not committed. Clone them into `data/django` (BSD-licensed project).
Check n8n's licence terms before any commercial use.