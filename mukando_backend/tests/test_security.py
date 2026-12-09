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

    def test_rename_preserves_prior_ledger_hash(self):
        admin = self.headers("admin1", "long-unique-secret-102")
        member = self.headers("member1", "long-unique-secret-103")
        before = self.client.get("/api/state", headers=admin).json()
        self.assertEqual(self.client.post("/api/members/m2/rename",
            json={"name": "Renamed"}, headers=member).status_code, 403)
        response = self.client.post("/api/members/m2/rename",
            json={"name": "Rudo Updated"}, headers=admin)
        self.assertEqual(response.status_code, 200, response.text)
        after = self.client.get("/api/state", headers=admin).json()
        self.assertEqual(after["members"][1]["name"], "Rudo Updated")
        self.assertTrue(after["integrity"]["valid"])
        self.assertEqual(after["ledger"][1]["hash"], before["ledger"][0]["hash"])

    def test_invite_signup_once(self):
        admin = self.headers("admin1", "long-unique-secret-102")
        treasurer = self.headers("treasurer1", "long-unique-secret-101")
        self.assertEqual(self.client.post("/api/members/m3/invite",
            headers=treasurer).status_code, 403)
        invitation = self.client.post("/api/members/m3/invite", headers=admin)
        self.assertEqual(invitation.status_code, 200, invitation.text)
        body = {"token": invitation.json()["token"], "username": "farai",
                "password": "secret-long-member-123"}
        response = self.client.post("/api/auth/claim-invite", json=body)
        self.assertEqual(response.status_code, 200, response.text)
        self.assertEqual(self.client.post(
            "/api/auth/claim-invite", json=body).status_code, 400)
        self.assertEqual(self.client.post(
            "/api/members/m3/invite", headers=admin).status_code, 409)
        user = self.headers("farai", "secret-long-member-123")
        state = self.client.get("/api/state", headers=user).json()
        self.assertTrue(state["members"][2]["has_account"])
        self.assertEqual(state["account"]["member_id"], "m3")

    def test_signed_in_password_change_requires_existing_password(self):
        token = self.headers("admin1", "long-unique-secret-102")
        denied = self.client.post("/api/auth/change-password",
            json={"current_password": "incorrect", "new_password": "new-safe-secret-321"},
            headers=token)
        self.assertEqual(denied.status_code, 403)
        changed = self.client.post("/api/auth/change-password",
            json={"current_password": "long-unique-secret-102",
                  "new_password": "new-safe-secret-321"},
            headers=token)
        self.assertEqual(changed.status_code, 200, changed.text)
        self.assertEqual(self.client.get("/api/state", headers=token).status_code, 401)
        self.assertEqual(self.client.post("/api/auth/login", json={
            "username": "admin1", "password": "long-unique-secret-102",
        }).status_code, 401)
        fresh = self.headers("admin1", "new-safe-secret-321")
        self.assertTrue(self.client.get("/api/state", headers=fresh).json()
                        ["integrity"]["valid"])

    def test_logged_out_token_is_rejected(self):
        token = self.headers("member1", "long-unique-secret-103")
        self.assertEqual(
            self.client.post("/api/auth/logout", headers=token).status_code, 200
        )
        self.assertEqual(self.client.get("/api/state", headers=token).status_code, 401)


if __name__ == "__main__":
    unittest.main()
