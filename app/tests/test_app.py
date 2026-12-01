from fastapi.testclient import TestClient

from app import app

client = TestClient(app)


def test_health_and_readiness():
    assert client.get("/healthz").json() == {"status": "ok"}
    assert client.get("/readyz").json() == {"status": "ready"}


def test_root_returns_service_metadata():
    body = client.get("/").json()
    assert body["status"] == "ok"
    assert body["service"]


def test_work_returns_checksum():
    body = client.get("/work", params={"items": 2}).json()
    assert body["items"] == 2
    assert isinstance(body["checksum"], int)


def test_metrics_are_prometheus_text():
    response = client.get("/metrics")
    assert response.status_code == 200
    assert "http_requests_total" in response.text
    assert "http_request_duration_seconds" in response.text
