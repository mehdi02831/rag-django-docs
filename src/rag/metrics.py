"""Prometheus metrics for the API: request count and latency by method, route and status."""
import time

from prometheus_client import Counter, Histogram

REQUESTS = Counter(
    "rag_http_requests_total",
    "HTTP requests handled by the API",
    ["method", "route", "status"],
)
LATENCY = Histogram(
    "rag_http_request_duration_seconds",
    "HTTP request latency in seconds",
    ["method", "route"],
)


def route_label(request):
    """The matched route template (for example /search), never the raw URL.

    Unknown paths share one label so scanners cannot create endless label values.
    """
    route = request.scope.get("route")
    return getattr(route, "path", "unmatched")


async def record(request, call_next):
    start = time.perf_counter()
    status = "500"  # stays 500 if the handler raises
    try:
        response = await call_next(request)
        status = str(response.status_code)
        return response
    finally:
        route = route_label(request)
        REQUESTS.labels(request.method, route, status).inc()
        LATENCY.labels(request.method, route).observe(time.perf_counter() - start)
