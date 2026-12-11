from collections import Counter

from fastapi.testclient import TestClient
from prometheus_client.parser import text_string_to_metric_families

from app.main import app

client = TestClient(app)


def test_health():
    response = client.get("/healthz")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_postings_seed_and_skill_filter():
    response = client.get("/postings")
    assert response.status_code == 200
    postings = response.json()
    assert len(postings) == 40
    assert all({"title", "company", "location", "skills", "posted_at"} == row.keys() for row in postings)

    filtered = client.get("/postings", params={"skill": "  pYtHoN  "})
    assert filtered.status_code == 200
    expected = [row for row in postings if "Python" in row["skills"]]
    assert 0 < len(expected) < len(postings)
    assert filtered.json() == expected
    assert client.get("/postings", params={"skill": "Imaginary Skill"}).json() == []


def test_top_skills_order_limit_and_validation():
    postings = client.get("/postings").json()
    counts = Counter(skill for row in postings for skill in row["skills"])
    ranked = sorted(counts, key=lambda skill: (-counts[skill], skill.casefold()))
    expected = [{"skill": skill, "count": counts[skill]} for skill in ranked[:10]]

    response = client.get("/skills/top")
    assert response.status_code == 200
    assert response.json() == expected
    assert client.get("/skills/top?n=3").json() == expected[:3]
    for invalid in ("0", "101", "three"):
        assert client.get("/skills/top", params={"n": invalid}).status_code == 422


def metric_samples():
    response = client.get("/metrics")
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/plain")
    return {
        (sample.name, tuple(sorted(sample.labels.items()))): sample.value
        for family in text_string_to_metric_families(response.text)
        for sample in family.samples
    }


def test_metrics_record_status_and_latency_without_scrape_traffic():
    before = metric_samples()
    assert client.get("/healthz").status_code == 200
    assert client.get("/skills/top?n=0").status_code == 422
    assert client.get("/missing-posting").status_code == 404
    after = metric_samples()

    for route, status in (("/healthz", "200"), ("/skills/top", "422"), ("unmatched", "404")):
        count = ("postings_http_requests_total", (("route", route), ("status", status)))
        histogram = ("postings_http_request_duration_seconds_count", (("route", route),))
        assert after[count] == before.get(count, 0) + 1
        assert after[histogram] == before.get(histogram, 0) + 1

    assert all(("route", "/metrics") not in labels for _, labels in after)
    assert all(("route", "/missing-posting") not in labels for _, labels in after)
