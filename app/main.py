import json
import os
from collections import Counter
from pathlib import Path
from time import perf_counter

from fastapi import FastAPI, Query, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, CollectorRegistry, Counter as MetricCounter
from prometheus_client import Histogram, generate_latest

app = FastAPI(title="Postings API")
data_path = Path(
    os.environ.get("POSTINGS_DATA_PATH", Path(__file__).parent / "data" / "postings.json")
)
postings = json.loads(data_path.read_text(encoding="utf-8"))

registry = CollectorRegistry()
request_count = MetricCounter(
    "postings_http_requests_total",
    "HTTP requests by route and response status.",
    ["route", "status"],
    registry=registry,
)
request_duration = Histogram(
    "postings_http_request_duration_seconds",
    "Time to handle an HTTP request by route.",
    ["route"],
    registry=registry,
)


@app.middleware("http")
async def record_request_metrics(request: Request, call_next):
    start = perf_counter()
    status = 500
    try:
        response = await call_next(request)
        status = response.status_code
        return response
    finally:
        # The router sets the route template after matching. Collapse unknown paths.
        route = getattr(request.scope.get("route"), "path", "unmatched")
        if route != "/metrics":
            request_count.labels(route, str(status)).inc()
            request_duration.labels(route).observe(perf_counter() - start)


@app.get("/healthz")
def health():
    return {"status": "ok"}


@app.get("/postings")
def list_postings(skill: str | None = None):
    if skill is None:
        return postings
    wanted = skill.strip().casefold()
    return [
        posting
        for posting in postings
        if any(value.casefold() == wanted for value in posting["skills"])
    ]


@app.get("/skills/top")
def top_skills(n: int = Query(default=10, ge=1, le=100)):
    counts = Counter(skill for posting in postings for skill in posting["skills"])
    ranked = sorted(counts.items(), key=lambda item: (-item[1], item[0].casefold()))
    return [{"skill": skill, "count": count} for skill, count in ranked[:n]]


@app.get("/metrics", include_in_schema=False)
def metrics():
    return Response(generate_latest(registry), headers={"Content-Type": CONTENT_TYPE_LATEST})
