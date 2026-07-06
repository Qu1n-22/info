"""P0 验收：/health 端点返回 200 且体正确。"""
from fastapi.testclient import TestClient

from app.main import app


def test_health_returns_200():
    client = TestClient(app)
    resp = client.get("/health")
    assert resp.status_code == 200


def test_health_body_ok():
    client = TestClient(app)
    resp = client.get("/health")
    assert resp.json() == {"status": "ok"}
