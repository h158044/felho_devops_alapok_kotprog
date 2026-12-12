import json
import logging
import signal
import time
from datetime import datetime

import httpx
import redis
from prometheus_client import Counter, Gauge, start_http_server
from sqlalchemy import func, select, text, update
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.exc import SQLAlchemyError

from . import logging_setup
from .config import REDIS_URL, WEBHOOK_URL
from .db import Check, SessionLocal, Target
from .logic import next_status, resolved_block_reason, should_notify

logging_setup.setup()
log = logging.getLogger("worker")

CHECKS = Counter("checks_total", "Checks", ["result"])
QUEUE_LEN = Gauge("queue_length", "Redis queue length")
OVERDUE = Gauge("overdue_targets", "Targets whose check is later than 2x interval")
QUEUE = "checks"
stop = False


def _term(*_):
    global stop
    stop = True
    log.info("SIGTERM received, shutting down after current job")


def probe(url: str):
    start = time.perf_counter()
    reason = resolved_block_reason(url)
    if reason:
        log.warning("probe blocked: %s", reason)
        return False, None, 0.0
    try:
        # redirect nem kovetheto: egy publikus cim atiranyithatna belso cimre (SSRF)
        r = httpx.get(url, timeout=5, follow_redirects=False)
        return r.status_code < 400, r.status_code, (time.perf_counter() - start) * 1000
    except httpx.HTTPError:
        return False, None, (time.perf_counter() - start) * 1000


def notify(url: str, new: str):
    if not WEBHOOK_URL:
        return
    try:
        httpx.post(WEBHOOK_URL, json={"url": url, "status": new}, timeout=5)
    except httpx.HTTPError:
        log.warning("webhook failed")


def update_overdue():
    with SessionLocal() as s:
        n = s.execute(
            text(
                "SELECT count(*) FROM targets WHERE next_check_at < now() - (interval_s * interval '1 second')"
            )
        ).scalar()
        OVERDUE.set(n or 0)


def enqueue_due(r):
    with SessionLocal() as s:
        rows = s.execute(
            select(Target.id, Target.next_check_at, Target.interval_s)
            .where(Target.next_check_at <= func.now())
            .with_for_update(skip_locked=True)
        ).all()
        for tid, due, interval in rows:
            # eloszor Redis, utana DB: osszeomlaskor duplikatum lehet, de a feldolgozas idempotens
            r.lpush(QUEUE, json.dumps({"target_id": tid, "scheduled_for": due.isoformat()}))
            s.execute(
                update(Target)
                .where(Target.id == tid)
                .values(next_check_at=func.now() + func.make_interval(0, 0, 0, 0, 0, 0, interval))
            )
        s.commit()


def process(msg: dict):
    with SessionLocal() as s:
        t = s.get(Target, msg["target_id"])
        if not t:
            return
        ok, code, ms = probe(t.url)
        res = s.execute(
            pg_insert(Check)
            .values(
                target_id=t.id,
                scheduled_for=datetime.fromisoformat(msg["scheduled_for"]),
                ok=ok,
                status_code=code,
                latency_ms=ms,
            )
            .on_conflict_do_nothing(index_elements=["target_id", "scheduled_for"])
        )
        if res.rowcount == 0:  # type: ignore[attr-defined]
            return  # mar feldolgozva
        prev, new = t.status, next_status(ok)
        t.status = new
        s.commit()
        CHECKS.labels("ok" if ok else "fail").inc()
        log.info("checked target=%s ok=%s ms=%.0f", t.id, ok, ms)
        if should_notify(prev, new):
            notify(t.url, new)


def main():
    signal.signal(signal.SIGTERM, _term)
    start_http_server(9100)
    backoff = 1
    while not stop:
        try:
            r = redis.from_url(REDIS_URL, socket_timeout=5, socket_connect_timeout=5)
            while not stop:
                update_overdue()
                enqueue_due(r)
                QUEUE_LEN.set(r.llen(QUEUE))
                item = r.brpop([QUEUE], timeout=2)
                if item:
                    process(json.loads(item[1]))
                backoff = 1
        except (redis.RedisError, OSError, SQLAlchemyError) as e:
            log.error("backend error: %s, retry in %ss", e, backoff)
            time.sleep(backoff)
            backoff = min(backoff * 2, 30)
    log.info("worker stopped")


if __name__ == "__main__":
    main()
