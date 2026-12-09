"""Run from mukando_backend: python -m unittest discover -s tests -v."""
import importlib
import os
import tempfile
import unittest
from unittest.mock import patch

class LedgerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.env = patch.dict(os.environ, {
            "MUKANDO_DB_PATH": os.path.join(self.tmp.name, "test.sqlite3"),
            "MUKANDO_DEMO_MODE": "1",
        })
        self.env.start()
        import storage
        import main
        self.storage = importlib.reload(storage)
        self.main = importlib.reload(main)

    def tearDown(self):
        self.env.stop()
        self.tmp.cleanup()

    def test_seed_chain_valid_and_restarts_without_data_loss(self):
        before = self.main.verify()
        self.assertTrue(before["valid"])
        self.assertGreater(before["checked"], 0)
        self.assertEqual(importlib.reload(self.main).verify(), before)

    def test_contribution_persists_across_restart(self):
        self.main.record_contribution("m4")
        before = self.main.verify()
        self.assertTrue(before["valid"])
        self.assertEqual(importlib.reload(self.main).verify(), before)
        _, paid, _, _ = self.main.replay()
        self.assertIn("m4", paid)

    def test_duplicate_contribution_rejected(self):
        from fastapi import HTTPException
        with self.assertRaises(HTTPException) as error:
            self.main.record_contribution("m1")
        self.assertEqual(error.exception.status_code, 409)

    def test_tampering_blocks_future_transactions(self):
        from fastapi import HTTPException
        self.main.demo_tamper()
        self.assertFalse(self.main.verify()["valid"])
        with self.assertRaises(HTTPException) as error:
            self.main.record_contribution("m4")
        self.assertEqual(error.exception.status_code, 409)
        self.assertFalse(importlib.reload(self.main).verify()["valid"])
        self.main.demo_reset()
        self.assertTrue(self.main.verify()["valid"])

    def test_demo_routes_require_explicit_opt_in(self):
        from fastapi import HTTPException
        self.main.DEMO_MODE = False
        with self.assertRaises(HTTPException) as error:
            self.main.demo_reset()
        self.assertEqual(error.exception.status_code, 403)

if __name__ == "__main__":
    unittest.main()
