"""Authentication and payout approval API regression tests."""
import importlib
import os
import tempfile
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient


class SecurityTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.env = patch.dict(os.environ, {
            "MUKANDO_DB_PATH": os.path.join(self.tmp.name, "test.sqlite3"),
            "MUKANDO_DEMO_MODE": "1",
        })
        self.env.start()
        import storage, auth, governance, main
        importlib.reload(storage)
        self.auth = importlib.reload(auth)
        importlib.reload(governance)
        self.main = importlib.reload(main)
        self.client = TestClient(self.main.app)
        self.auth.provision("treasurer1", "long-unique-secret-101", "treasurer")
        self.auth.provision("admin1", "long-unique-secret-102", "admin")
        self.auth.provision("member1", "long-unique-secret-103", "member", "m1")

    def tearDown(self):
        self.client.close()
        self.env.stop()
        self.tmp.cleanup()

    def headers(self, username, password):
        response = self.client.post(
            "/api/auth/login", json={"username": username, "password": password}
        )
        self.assertEqual(response.status_code, 200, response.text)
        return {"Authorization": "Bearer " + response.json()["access_token"]}

    def test_login_rejects_bad_password_and_state_is_private(self):
        response = self.client.post(
            "/api/auth/login", json={"username": "admin1", "password": "wrong"}
        )
        self.assertEqual(response.status_code, 401)
        self.assertEqual(self.client.get("/api/state").status_code, 401)
        member = self.headers("member1", "long-unique-secret-103")
        self.assertEqual(self.client.get("/api/state", headers=member).status_code, 200)
        self.assertEqual(
            self.client.post("/api/members/m4/contribute", headers=member).status_code, 403
        )
        self.assertEqual(self.client.post("/api/payout", headers=member).status_code, 410)

    def test_two_people_approve_payout_and_cannot_duplicate(self):
        treasurer = self.headers("treasurer1", "long-unique-secret-101")
        admin = self.headers("admin1", "long-unique-secret-102")
        self.assertEqual(
            self.client.post("/api/demo/fill", headers=admin).status_code, 200
        )
        self.assertEqual(
            self.client.post("/api/payout/request", headers=admin).status_code, 403
        )
        self.assertEqual(
            self.client.post("/api/payout/approve", headers=admin).status_code, 409
        )
        r = self.client.post("/api/payout/request", headers=treasurer)
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(
            self.client.post("/api/payout/approve", headers=treasurer).status_code, 403
        )
        r = self.client.post("/api/payout/approve", headers=admin)
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(r.json()["data"]["requested_by"], "treasurer1")
        self.assertEqual(r.json()["data"]["approved_by"], "admin1")
        self.assertEqual(
            self.client.post("/api/payout/approve", headers=admin).status_code, 409
        )
        state = self.client.get("/api/state", headers=admin).json()
        self.assertTrue(state["integrity"]["valid"])
        self.assertEqual(state["cycle"], 4)

    def test_password_reset_revokes_sessions_and_preserves_ledger(self):
        token = self.headers("admin1", "long-unique-secret-102")
        before = self.client.get("/api/state", headers=token).json()["integrity"]["head"]
        self.assertTrue(self.auth.reset_password("admin1", "replacement-secret-204"))
        self.assertEqual(self.client.get("/api/state", headers=token).status_code, 401)
        self.assertEqual(
            self.client.post("/api/auth/login", json={
                "username": "admin1", "password": "long-unique-secret-102",
            }).status_code, 401,
        )
        fresh = self.headers("admin1", "replacement-secret-204")
        after = self.client.get("/api/state", headers=fresh).json()["integrity"]["head"]
        self.assertEqual(before, after)

    def test_reset_nonexistent_account_cannot_create_admin(self):
        with self.assertRaises(ValueError):
            self.auth.reset_password("missing-admin", "replacement-secret-204")
        self.assertEqual(
            self.client.post("/api/auth/login", json={
                "username": "missing-admin", "password": "replacement-secret-204",
            }).status_code, 401,
        )

    def test_logged_out_token_is_rejected(self):
        token = self.headers("member1", "long-unique-secret-103")
        self.assertEqual(
            self.client.post("/api/auth/logout", headers=token).status_code, 200
        )
        self.assertEqual(self.client.get("/api/state", headers=token).status_code, 401)


if __name__ == "__main__":
    unittest.main()
