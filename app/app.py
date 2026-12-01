"""Small production-shaped service used to prove the platform works.

It exposes health endpoints, Prometheus metrics and a tiny workload endpoint.
"""
from __future__ import annotations

import os
import time
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    Counter,
    Gauge,
    Histogram,
    generate_latest,
)

SERVICE = os.getenv("SERVICE_NAME", "hello-sre")
VERSION = os.getenv("APP_VERSION", "dev")

REQUESTS = Counter(
    "http_requests_total",
    "Total HTTP requests.",
    ["method", "route", "status"],
)
IN_FLIGHT = Gauge("http_inflight_requests", "Requests currently in flight.")
LATENCY = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency.",
    ["method", "route"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.3, 0.5, 1.0, 2.5, 5.0),
)


@asynccontextmanager
async def lifespan(_: FastAPI):
    yield


app = FastAPI(title=SERVICE, version=VERSION, lifespan=lifespan)


def route_label(request: Request) -> str:
    """Use the route template, not the raw path, to keep label cardinality low."""
    route = request.scope.get("route")
    return getattr(route, "path", "unmatched")


@app.middleware("http")
async def observe(request: Request, call_next):
    if request.url.path == "/metrics":
        return await call_next(request)
    started = time.perf_counter()
    IN_FLIGHT.inc()
    status = 500
    try:
        response = await call_next(request)
        status = response.status_code
        return response
    finally:
        IN_FLIGHT.dec()
        route = route_label(request)
        LATENCY.labels(request.method, route).observe(time.perf_counter() - started)
        REQUESTS.labels(request.method, route, str(status)).inc()


@app.get("/")
async def root():
    return {"service": SERVICE, "version": VERSION, "status": "ok"}


@app.get("/healthz")
async def healthz():
    return {"status": "ok"}


@app.get("/readyz")
async def readyz():
    return {"status": "ready"}


@app.get("/work")
async def work(items: int = 1):
    """Tiny CPU-bound endpoint so autoscaling has something to react to."""
    items = max(1, min(items, 100))
    total = 0
    for i in range(items * 20_000):
        total += i % 7
    return {"items": items, "checksum": total}


@app.get("/metrics")
async def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.exception_handler(Exception)
async def unhandled(_: Request, exc: Exception):
    return JSONResponse(status_code=500, content={"detail": "internal error"})
