"""Small web app that proves the platform works: it serves traffic and uses the database."""

import atexit
import json
import logging
import os
import signal
import sys

log = logging.getLogger("app")
_pool = None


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
            max_size=5,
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


def handle(path):
    # Does not touch the database: a database outage should not make ECS replace healthy tasks.
    if path == "/healthz":
        return "200 OK", {"status": "ok"}
    if path != "/":
        return "404 Not Found", {"error": "not found"}

    body = {"app": "golden-path-sample", "version": os.environ.get("APP_VERSION", "dev")}
    if "DB_HOST" in os.environ:
        try:
            body["visits"] = count_visit()
        except Exception:
            log.exception("database query failed")
            return "503 Service Unavailable", {"error": "database unavailable"}
    return "200 OK", body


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
    serve(application, host="0.0.0.0", port=int(os.environ.get("PORT", "8080")), threads=8)
