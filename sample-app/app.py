"""Small web app that proves the platform works: it serves traffic and uses the database."""

import atexit
import hashlib
import json
import logging
import os
import signal
import sys
import threading

log = logging.getLogger("app")
_pool = None

# Requests that may do real work at once, one per database connection. The rest wait briefly and
# are then refused. Without a limit, a flood of requests also delays the health check, and ECS
# replaces a task that is only busy. That leaves the other tasks with even more traffic.
WORKERS = 5
_slots = threading.BoundedSemaphore(WORKERS)


def get_pool():
    """Open the pool on first use, so a slow database cannot stop the app from starting."""
    global _pool
    if _pool is None:
        from psycopg_pool import ConnectionPool

        _pool = ConnectionPool(
            kwargs={
                "host": os.environ["DB_HOST"],
                "port": os.environ["DB_PORT"],
                "dbname": os.environ["DB_NAME"],
                "user": os.environ["DB_USER"],
                "password": os.environ["DB_PASSWORD"],
                "sslmode": "verify-full",
                "sslrootcert": os.environ.get("DB_CA_FILE", "/app/rds-ca.pem"),
                "connect_timeout": 5,
            },
            min_size=0,
            max_size=WORKERS,
            timeout=5,
            open=True,
        )
        atexit.register(_pool.close)
    return _pool


def count_visit():
    with get_pool().connection() as conn:
        conn.execute(
            "CREATE TABLE IF NOT EXISTS visits (id int PRIMARY KEY, total bigint NOT NULL)"
        )
        row = conn.execute(
            "INSERT INTO visits VALUES (1, 1) "
            "ON CONFLICT (id) DO UPDATE SET total = visits.total + 1 RETURNING total"
        ).fetchone()
    return row[0]


def render_page():
    """Stands in for a typical page: one query, then some work on the CPU."""
    with get_pool().connection() as conn:
        now = conn.execute("SELECT now()").fetchone()[0]
    return hashlib.pbkdf2_hmac("sha256", str(now).encode(), b"page", 20_000).hex()


def handle(path):
    # Does not touch the database: a database outage should not make ECS replace healthy tasks.
    if path == "/healthz":
        return "200 OK", {"status": "ok"}
    if path not in ("/", "/page"):
        return "404 Not Found", {"error": "not found"}

    # Long enough for a new task to open its first database connections.
    if not _slots.acquire(timeout=2):
        return "503 Service Unavailable", {"error": "busy, try again"}
    try:
        if path == "/page":
            return "200 OK", {"page": render_page()}
        body = {"app": "golden-path-sample", "version": os.environ.get("APP_VERSION", "dev")}
        if "DB_HOST" in os.environ:
            body["visits"] = count_visit()
        return "200 OK", body
    except Exception:
        log.exception("database query failed")
        return "503 Service Unavailable", {"error": "database unavailable"}
    finally:
        _slots.release()


def application(environ, start_response):
    status, body = handle(environ.get("PATH_INFO", "/"))
    payload = json.dumps(body).encode()
    start_response(
        status,
        [("Content-Type", "application/json"), ("Content-Length", str(len(payload)))],
    )
    return [payload]


if __name__ == "__main__":
    from waitress import serve

    logging.basicConfig(level=logging.INFO, stream=sys.stdout)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    # Room for waiting requests and the health check. Waitress stops accepting at 100 connections by default.
    serve(
        application,
        host="0.0.0.0",
        port=int(os.environ.get("PORT", "8080")),
        threads=100,
        connection_limit=1000,
    )
