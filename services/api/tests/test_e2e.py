import json

from watchdog import worker


def pop_msg(r):
    item = r.brpop([worker.QUEUE], timeout=2)
    assert item is not None
    return json.loads(item[1])


def test_end_to_end_and_idempotency(client, redis_client, monkeypatch):
    monkeypatch.setattr(worker, "probe", lambda url: (True, 200, 12.0))
    tid = client.post("/targets", json={"url": "https://example.com", "interval_s": 10}).json()["id"]

    worker.enqueue_due(redis_client)
    assert redis_client.llen(worker.QUEUE) == 1
    msg = pop_msg(redis_client)
    worker.process(msg)
    worker.process(msg)  # ugyanaz az uzenet masodszor: nem johet letre duplikatum

    checks = client.get(f"/targets/{tid}/checks").json()
    assert len(checks) == 1 and checks[0]["ok"] is True


def test_no_double_enqueue(client, redis_client):
    client.post("/targets", json={"url": "https://example.com", "interval_s": 60})
    worker.enqueue_due(redis_client)
    worker.enqueue_due(redis_client)  # next_check_at mar a jovoben
    assert redis_client.llen(worker.QUEUE) == 1


def test_notify_only_on_transition(client, redis_client, monkeypatch):
    calls = []
    monkeypatch.setattr(worker, "notify", lambda url, new: calls.append(new))
    tid = client.post("/targets", json={"url": "https://example.com"}).json()["id"]

    monkeypatch.setattr(worker, "probe", lambda url: (False, None, 5.0))
    worker.process({"target_id": tid, "scheduled_for": "2026-01-01T00:00:00+00:00"})
    worker.process({"target_id": tid, "scheduled_for": "2026-01-01T00:00:10+00:00"})
    assert calls == ["down"]  # a masodik down mar nem kuld ertesitest

    monkeypatch.setattr(worker, "probe", lambda url: (True, 200, 5.0))
    worker.process({"target_id": tid, "scheduled_for": "2026-01-01T00:00:20+00:00"})
    assert calls == ["down", "up"]
