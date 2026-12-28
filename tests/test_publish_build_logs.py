import hashlib
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from publish_build_logs import MAX_PART_BYTES, redact, split_bytes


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


if __name__ == "__main__":
    unittest.main()
