"""Fixtures: import the real api.py with fake `search` and `generate` modules.

No model, index or Ollama is needed. These tests check the API wiring only.
"""
import importlib
import os
import sys
import types
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SRC = Path(__file__).resolve().parents[1] / "src" / "rag"
TEST_KEY = "test-key"


@pytest.fixture(scope="session")
def api_module():
    os.environ["API_KEY"] = TEST_KEY
    os.environ["OLLAMA_URL"] = "http://ollama.invalid:11434"

    fake_search = types.ModuleType("search")

    def hybrid_search(query, k=10, **kwargs):
        return [{"source": "ref/a.txt", "text": "x" * 500, "chunk_id": 0}]

    fake_search.hybrid_search = hybrid_search

    fake_generate = types.ModuleType("generate")
    fake_generate.MODEL = "test-model"

    def answer(question, k=5):
        return {
            "answer": f"echo:{question}:{k}",
            "sources": ["ref/a.txt"],
            "passages": [{"n": 1, "source": "ref/a.txt", "text": "t"}],
        }

    fake_generate.answer = answer

    sys.modules["search"] = fake_search
    sys.modules["generate"] = fake_generate
    sys.path.insert(0, str(SRC))
    sys.modules.pop("api", None)
    module = importlib.import_module("api")
    yield module
    for name in ("api", "search", "generate"):
        sys.modules.pop(name, None)
    sys.path.remove(str(SRC))


@pytest.fixture()
def client(api_module):
    return TestClient(api_module.app)


@pytest.fixture()
def auth():
    return {"X-API-Key": TEST_KEY}
