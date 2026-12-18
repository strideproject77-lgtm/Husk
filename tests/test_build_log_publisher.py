import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "scripts"))
import publish_build_logs


class BuildLogPublisherTests(unittest.TestCase):
    def test_split_log_respects_five_mib_limit_and_hashes_parts(self):
        payload = b"x" * (5 * 1024 * 1024 + 17)
        with tempfile.TemporaryDirectory() as temporary:
            output = pathlib.Path(temporary)
            metadata = publish_build_logs.split_log(payload, output)
            self.assertEqual(metadata["part_count"], 2)
            self.assertEqual(metadata["log_parts"][0]["bytes"], 5 * 1024 * 1024)
            self.assertEqual(metadata["log_parts"][1]["bytes"], 17)
            self.assertTrue((output / "latest.metadata.json").is_file())

    def test_empty_log_still_has_a_part(self):
        with tempfile.TemporaryDirectory() as temporary:
            metadata = publish_build_logs.split_log(b"", pathlib.Path(temporary))
            self.assertEqual(metadata["part_count"], 1)
            self.assertEqual(metadata["log_parts"][0]["bytes"], 0)

    def test_redacts_tokens_and_private_keys(self):
        value = "Authorization: Bearer abcdefghijklmnop\n-----BEGIN PRIVATE KEY-----secret-----END PRIVATE KEY-----"
        safe = publish_build_logs.redact_text(value)
        self.assertNotIn("abcdefghijklmnop", safe)
        self.assertNotIn("secret-----END", safe)
        self.assertIn("[REDACTED]", safe)

    def test_secret_environment_values_are_redacted(self):
        safe = publish_build_logs.redact_text("value=super-secret-value", ("super-secret-value",))
        self.assertNotIn("super-secret-value", safe)
        self.assertIn("[REDACTED_ENV_SECRET]", safe)


if __name__ == "__main__":
    unittest.main()
