import os
import unittest
from unittest.mock import patch
from wsgiref.util import setup_testing_defaults

import app


def get(path):
    environ = {}
    setup_testing_defaults(environ)
    environ["PATH_INFO"] = path
    seen = {}
    body = b"".join(app.application(environ, lambda status, headers: seen.update(status=status)))
    return seen["status"], body


class AppTest(unittest.TestCase):
    def test_works_without_a_database(self):
        with patch.dict(os.environ, {}, clear=True):
            status, body = get("/")
        self.assertEqual(status, "200 OK")
        self.assertNotIn(b"visits", body)

    def test_counts_visits_with_a_database(self):
        with patch.dict(os.environ, {"DB_HOST": "db"}), patch("app.count_visit", return_value=7):
            status, body = get("/")
        self.assertEqual(status, "200 OK")
        self.assertIn(b'"visits": 7', body)

    def test_database_outage_fails_requests_but_not_health(self):
        with (
            patch.dict(os.environ, {"DB_HOST": "db"}),
            patch("app.count_visit", side_effect=OSError("secret-host refused")),
            self.assertLogs("app", "ERROR"),
        ):
            status, body = get("/")
            health, _ = get("/healthz")
        self.assertEqual(status, "503 Service Unavailable")
        self.assertNotIn(b"secret-host", body)
        self.assertEqual(health, "200 OK")

    def test_page_fails_cleanly_without_its_database(self):
        with (
            patch("app.get_pool", side_effect=OSError("secret-host refused")),
            self.assertLogs("app", "ERROR"),
        ):
            status, body = get("/page")
        self.assertEqual(status, "503 Service Unavailable")
        self.assertNotIn(b"secret-host", body)

    def test_refuses_work_when_busy_but_stays_healthy(self):
        for _ in range(app.WORKERS):
            app._slots.acquire()
        self.addCleanup(lambda: [app._slots.release() for _ in range(app.WORKERS)])
        self.assertEqual(get("/page")[0], "503 Service Unavailable")
        self.assertEqual(get("/healthz")[0], "200 OK")

    def test_unknown_path(self):
        self.assertEqual(get("/nope")[0], "404 Not Found")


if __name__ == "__main__":
    unittest.main()
