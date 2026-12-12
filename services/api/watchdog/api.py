import logging
import time

from fastapi import Depends, FastAPI, HTTPException, Request
from prometheus_client import Counter, Histogram, make_asgi_app
from pydantic import BaseModel, Field, HttpUrl, field_validator
from sqlalchemy import select, text

from . import logging_setup
from .db import Check, SessionLocal, Target
from .logic import MAX_INTERVAL_S, MIN_INTERVAL_S, url_block_reason

logging_setup.setup()
log = logging.getLogger("api")
app = FastAPI(title="watchdog")
app.mount("/metrics", make_asgi_app())

REQS = Counter("http_requests_total", "Requests", ["method", "path", "status"])
LAT = Histogram("http_request_duration_seconds", "Latency", ["path"])


@app.middleware("http")
async def metrics_mw(request: Request, call_next):
    logging_setup.request_id.set(request.headers.get("x-request-id") or logging_setup.new_id())
    start = time.perf_counter()
    status = 500  # kezeletlen kivetelnel a call_next dob, ezt is szamolni kell
    try:
        resp = await call_next(request)
        status = resp.status_code
        resp.headers["x-request-id"] = logging_setup.request_id.get()
        return resp
    finally:
        route = request.scope.get("route")
        path = route.path if route else request.url.path
        LAT.labels(path).observe(time.perf_counter() - start)
        REQS.labels(request.method, path, str(status)).inc()


def get_session():
    with SessionLocal() as s:
        yield s


class TargetIn(BaseModel):
    url: HttpUrl
    interval_s: int = Field(default=30, ge=MIN_INTERVAL_S, le=MAX_INTERVAL_S)

    @field_validator("url")
    @classmethod
    def url_must_be_public(cls, v: HttpUrl) -> HttpUrl:
        reason = url_block_reason(str(v))
        if reason:
            raise ValueError(reason)
        return v


@app.post("/targets", status_code=201)
def create_target(body: TargetIn, s=Depends(get_session)):
    t = Target(url=str(body.url), interval_s=body.interval_s)
    s.add(t)
    s.commit()
    log.info("target created id=%s", t.id)
    return {"id": t.id, "url": t.url}


@app.get("/targets/{tid}/checks")
def list_checks(tid: int, s=Depends(get_session)):
    if not s.get(Target, tid):
        raise HTTPException(404, "target not found")
    rows = s.scalars(select(Check).where(Check.target_id == tid).order_by(Check.id.desc()).limit(50))
    return [
        {"ok": c.ok, "status_code": c.status_code, "latency_ms": c.latency_ms, "at": c.scheduled_for}
        for c in rows
    ]


@app.get("/healthz")
def healthz():
    return {"ok": True}


@app.get("/readyz")
def readyz(s=Depends(get_session)):
    s.execute(text("SELECT 1"))
    return {"ready": True}
