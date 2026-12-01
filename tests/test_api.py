import pytest
import requests


class FakeResp:
    def __init__(self, models):
        self._models = models

    def raise_for_status(self):
        pass

    def json(self):
        return {"models": [{"name": n} for n in self._models]}


def test_health_needs_no_key(client):
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


@pytest.mark.parametrize("headers", [{}, {"X-API-Key": "wrong"}])
def test_ask_requires_valid_key(client, headers):
    r = client.post("/ask", json={"question": "hi"}, headers=headers)
    assert r.status_code == 401


def test_ask_empty_question_is_rejected(client, auth):
    # Regression test: a duplicate `Ask` class once removed this validation.
    r = client.post("/ask", json={"question": ""}, headers=auth)
    assert r.status_code == 422


def test_ask_returns_answer_and_passages(client, auth):
    r = client.post("/ask", json={"question": "what is a model?", "k": 3}, headers=auth)
    assert r.status_code == 200
    body = r.json()
    assert body["answer"] == "echo:what is a model?:3"
    assert body["sources"] == ["ref/a.txt"]
    assert body["passages"][0]["n"] == 1


def test_search_requires_key(client):
    assert client.get("/search", params={"q": "x"}).status_code == 401


def test_search_truncates_text_to_300(client, auth):
    r = client.get("/search", params={"q": "x"}, headers=auth)
    assert r.status_code == 200
    items = r.json()
    assert items[0]["source"] == "ref/a.txt"
    assert len(items[0]["text"]) == 300


def test_ready_ok(client, api_module, monkeypatch):
    monkeypatch.setattr(api_module.requests, "get", lambda url, timeout=0: FakeResp(["test-model"]))
    r = client.get("/ready")
    assert r.status_code == 200
    assert r.json() == {"ready": True}


def test_ready_when_ollama_is_down(client, api_module, monkeypatch):
    def boom(*args, **kwargs):
        raise requests.ConnectionError("down")

    monkeypatch.setattr(api_module.requests, "get", boom)
    r = client.get("/ready")
    assert r.status_code == 503
    assert r.json()["ready"] is False


def test_ready_when_model_is_missing(client, api_module, monkeypatch):
    monkeypatch.setattr(api_module.requests, "get", lambda url, timeout=0: FakeResp(["other-model"]))
    r = client.get("/ready")
    assert r.status_code == 503
    assert "test-model" in r.json()["reason"]
