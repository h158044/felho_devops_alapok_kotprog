def test_unknown_target_404(client):
    assert client.get("/targets/999/checks").status_code == 404


def test_invalid_url_422(client):
    assert client.post("/targets", json={"url": "not-a-url"}).status_code == 422


def test_health_and_ready(client):
    assert client.get("/healthz").status_code == 200
    assert client.get("/readyz").status_code == 200


def test_metrics_exposed(client):
    client.get("/healthz")
    assert "http_requests_total" in client.get("/metrics/").text


import pytest  # noqa: E402


@pytest.mark.parametrize("interval", [0, 1, 9, 86_401])
def test_interval_out_of_range_422(client, interval):
    r = client.post("/targets", json={"url": "https://example.com", "interval_s": interval})
    assert r.status_code == 422


@pytest.mark.parametrize("interval", [10, 30, 86_400])
def test_interval_in_range_201(client, interval):
    r = client.post("/targets", json={"url": "https://example.com", "interval_s": interval})
    assert r.status_code == 201


@pytest.mark.parametrize(
    "url",
    [
        "http://localhost/",
        "http://127.0.0.1:5432/",
        "http://169.254.169.254/",
        "http://redis:6379/",
        "ftp://example.com/",
    ],
)
def test_internal_url_rejected_422(client, url):
    assert client.post("/targets", json={"url": url}).status_code == 422
