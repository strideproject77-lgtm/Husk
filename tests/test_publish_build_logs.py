import hashlib
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from publish_build_logs import MAX_PART_BYTES, collect_logs, redact, split_bytes


class BuildLogPublisherTests(unittest.TestCase):
    def test_splits_and_reassembles_exact_bytes(self):
        payload = bytes(range(256)) * 40000
        parts = split_bytes(payload, 1024 * 1024)
        self.assertEqual(b"".join(parts), payload)
        self.assertGreater(len(parts), 1)
        self.assertTrue(all(len(part) <= 1024 * 1024 for part in parts))
        self.assertEqual(hashlib.sha256(b"".join(parts)).hexdigest(), hashlib.sha256(payload).hexdigest())

    def test_default_part_limit_is_four_mib(self):
        self.assertEqual(MAX_PART_BYTES, 4 * 1024 * 1024)
        self.assertEqual([len(x) for x in split_bytes(b"x" * (MAX_PART_BYTES + 1))],
                         [MAX_PART_BYTES, 1])

    def test_empty_input_has_no_fake_part_content(self):
        self.assertEqual(split_bytes(b""), [b""])

    def test_rejects_oversized_part_limit(self):
        with self.assertRaises(ValueError):
            split_bytes(b"x", MAX_PART_BYTES + 1)

    def test_redacts_credentials_before_upload(self):
        source = b"Authorization: Bearer abcdefghijklmnop token=supersecret ghp_123456789012345678901234"
        result = redact(source)
        self.assertNotIn(b"supersecret", result)
        self.assertNotIn(b"ghp_123456789012345678901234", result)
        self.assertIn(b"[REDACTED]", result)


    def test_redacts_authorization_and_all_supported_secret_formats(self):
        source = (
            "Authorization: Bearer bearer-secret-value\n"
            "github_pat_123456789012345678901234\n"
            "password=hunter2 api_key=key-value\n"
            "AKIA1234567890ABCDEF\n"
        ).encode()
        result = redact(source)
        for secret in (b"bearer-secret-value", b"github_pat_123456789012345678901234",
                       b"hunter2", b"key-value", b"AKIA1234567890ABCDEF"):
            self.assertNotIn(secret, result)

    def test_collect_logs_uses_real_newlines_and_redacts(self):
        import tempfile
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "build.log").write_text("first line\npassword=secret-value\n", encoding="utf-8")
            result = collect_logs(root)
            self.assertIn(b"\n========== build.log ==========\n", result)
            self.assertIn(b"first line\n", result)
            self.assertNotIn(b"secret-value", result)

    def test_collect_logs_refuses_missing_or_empty_directory(self):
        import tempfile
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            with self.assertRaises(ValueError):
                collect_logs(root)

if __name__ == "__main__":
    unittest.main()
