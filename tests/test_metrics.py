def _metrics(client):
    r = client.get("/metrics")
    assert r.status_code == 200
    return r.text


def _value(text, metric, *needles):
    """Value of the first sample of `metric` whose labels contain every needle."""
    for line in text.splitlines():
        if line.startswith(metric + "{") and all(n in line for n in needles):
            return float(line.rsplit(" ", 1)[1])
    return None


def test_requests_are_counted_by_route_and_status(client):
    needles = ('route="/health"', 'status="200"')
    before = _value(_metrics(client), "rag_http_requests_total", *needles) or 0.0
    client.get("/health")
    after = _value(_metrics(client), "rag_http_requests_total", *needles)
    assert after == before + 1


def test_client_errors_are_counted(client):
    needles = ('route="/ask"', 'status="401"')
    before = _value(_metrics(client), "rag_http_requests_total", *needles) or 0.0
    client.post("/ask", json={"question": "x"})
    after = _value(_metrics(client), "rag_http_requests_total", *needles)
    assert after == before + 1


def test_unknown_paths_share_one_label(client):
    client.get("/no-such-path-abc")
    client.get("/another-missing-path")
    text = _metrics(client)
    assert 'route="unmatched"' in text
    assert "no-such-path-abc" not in text
    assert "another-missing-path" not in text


def test_latency_histogram_is_exposed(client):
    client.get("/health")
    text = _metrics(client)
    assert "rag_http_request_duration_seconds_bucket{" in text
    count = _value(text, "rag_http_request_duration_seconds_count", 'route="/health"')
    assert count is not None and count >= 1
