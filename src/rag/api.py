import os
import secrets
from pathlib import Path

import requests
from fastapi import Depends, FastAPI, Header, HTTPException
from fastapi.responses import FileResponse, JSONResponse, Response
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest
from pydantic import BaseModel, Field

from generate import MODEL, answer
from metrics import record
from search import hybrid_search

API_KEY = os.getenv("API_KEY")

STATIC = Path(__file__).parent / "static"

app = FastAPI(title="Django Docs RAG")
app.middleware("http")(record)

OLLAMA_BASE = os.getenv("OLLAMA_URL", "http://localhost:11434")

class Ask(BaseModel):
    question: str = Field(min_length=1)
    k: int = 5

def require_key(x_api_key: str | None = Header(default=None)):
    if API_KEY and not (x_api_key and secrets.compare_digest(x_api_key.encode(), API_KEY.encode())):
        raise HTTPException(status_code=401, detail="Invalid or missing API key")

@app.get("/ready")
def ready():
    try:
        r = requests.get(OLLAMA_BASE + "/api/tags", timeout=3)
        r.raise_for_status()
    except requests.RequestException:
        return JSONResponse(status_code=503, content={
            "ready": False,
            "reason": "The language model is not running. Start the Ollama app and try again."})
    names = [m.get("name", "") for m in r.json().get("models", [])]
    if MODEL not in names:
        return JSONResponse(status_code=503, content={
            "ready": False,
            "reason": f"The model {MODEL} is not installed. Run: ollama pull {MODEL}"})
    return {"ready": True}

@app.get("/", include_in_schema=False)
def home():
    return FileResponse(STATIC / "index.html")

@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/metrics", include_in_schema=False)
def metrics():
    # Not public: Nginx answers 404 for /metrics; Prometheus scrapes the API directly.
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)

class Passage(BaseModel):
    n: int
    source: str
    text: str

class Answer(BaseModel):
    answer: str
    sources: list[str]
    passages: list[Passage] = []

@app.post("/ask", response_model=Answer, dependencies=[Depends(require_key)])
def ask(body: Ask):
    out = answer(body.question, body.k)
    return {"answer": out["answer"], "sources": out["sources"],
            "passages": out.get("passages", [])}

@app.get("/search", dependencies=[Depends(require_key)])
def search(q: str, k: int = 5):
    return [{"source": r["source"], "text": r["text"][:300]} for r in hybrid_search(q, k)]