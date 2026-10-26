from fastapi import FastAPI
from pydantic import BaseModel
from generate import answer
from search import hybrid_search
from pathlib import Path
from fastapi.responses import FileResponse
import os
import requests
from fastapi.responses import JSONResponse
from generate import answer, MODEL
import secrets
from fastapi import Depends, Header, HTTPException
from pydantic import BaseModel, Field

API_KEY = os.getenv("API_KEY")

STATIC = Path(__file__).parent / "static"

app = FastAPI(title="Django Docs RAG")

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

class Ask(BaseModel):
    question: str
    k: int = 5

class Answer(BaseModel):
    answer: str
    sources: list[str]

@app.get("/health")
def health():
    return {"status": "ok"}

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