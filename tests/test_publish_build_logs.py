import hashlib
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from publish_build_logs import (MAX_PART_BYTES, GitPublisher, build_archive_files, collect_logs,
                                git_auth_header, github_permission_hint, redact, split_bytes)


class BuildLogPublisherTests(unittest.TestCase):
    def test_git_auth_matches_stride_https_basic_scheme_without_url_credentials(self):
        import base64
        header = git_auth_header("example-token")
        scheme, auth_type, encoded = header.split(" ", 2)
        self.assertEqual(scheme, "AUTHORIZATION:")
        self.assertEqual(auth_type, "basic")
        self.assertEqual(base64.b64decode(encoded).decode(), "x-access-token:example-token")

    def test_github_403_error_points_to_codemagic_environment_group(self):
        hint = github_permission_hint(
            "remote: Permission to strideproject77-lgtm/Husk.git denied (403)"
        )
        self.assertIn("CodeMagic's 'husk-ios' environment group", hint)
        self.assertIn("Contents: Read and write", hint)
        self.assertEqual(github_permission_hint("temporary network failure"), "")
        self.assertIn("Contents: Read and write",
                      github_permission_hint("Write access to repository not granted"))
        self.assertIn("Contents: Read and write",
                      github_permission_hint("Resource not accessible by personal access token"))

    def test_write_preflight_uses_dry_run_only(self):
        import subprocess
        from unittest.mock import patch
        publisher = GitPublisher("example-token", "strideproject77-lgtm/Husk", "husk-codemagic-logs")
        ok = subprocess.CompletedProcess([], 0, stdout="ok", stderr="")
        probe = subprocess.CompletedProcess([], 0, stdout="abc refs/heads/husk-codemagic-logs", stderr="")
        calls = []
        def fake_git(cwd, *args, check=True):
            calls.append(args)
            return probe if args[:1] == ("ls-remote",) else ok
        with patch.object(publisher, "git", side_effect=fake_git):
            url = publisher.check_write_access()
        self.assertIn("husk-codemagic-logs", url)
        self.assertTrue(any(args[:2] == ("push", "--dry-run") for args in calls))
        self.assertFalse(any(args[:1] == ("push",) and "--dry-run" not in args for args in calls))

    def test_write_preflight_reports_read_only_token(self):
        import subprocess
        from unittest.mock import patch
        publisher = GitPublisher("example-token", "strideproject77-lgtm/Husk", "husk-codemagic-logs")
        ok = subprocess.CompletedProcess([], 0, stdout="ok", stderr="")
        probe = subprocess.CompletedProcess([], 0, stdout="abc refs/heads/husk-codemagic-logs", stderr="")
        denied = subprocess.CompletedProcess([], 128, stdout="",
            stderr="remote: Write access to repository not granted (403)")
        def fake_git(cwd, *args, check=True):
            if args[:1] == ("ls-remote",):
                return probe
            if args[:2] == ("push", "--dry-run"):
                return denied
            return ok
        with patch.object(publisher, "git", side_effect=fake_git):
            with self.assertRaisesRegex(RuntimeError, "Contents: Read and write"):
                publisher.check_write_access()

    def test_archive_keeps_each_build_and_latest_pointer(self):
        payload = b"first line\nsecond line\n"
        files = build_archive_files(payload, "codemagic", "abc123", "build-42",
                                    published_at="2026-12-29T00:00:00Z")
        prefix = ".build-logs/codemagic/builds/build-42"
        self.assertEqual(files[f"{prefix}/part-001.log"], payload)
        metadata = __import__("json").loads(files[f"{prefix}/metadata.json"])
        self.assertEqual(metadata["aggregate_sha256"], hashlib.sha256(payload).hexdigest())
        self.assertEqual(metadata["part_count"], 1)
        latest = __import__("json").loads(files[".build-logs/codemagic/latest.json"])
        self.assertEqual(latest["metadata_path"], f"{prefix}/metadata.json")

    def test_rejects_non_codemagic_archive(self):
        with self.assertRaises(ValueError):
            build_archive_files(b"log", "github", "abc", "build-1")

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
