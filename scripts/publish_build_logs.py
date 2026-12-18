#!/usr/bin/env python3
"""Redact, split and optionally publish Husk build logs in <=5 MiB parts."""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import tempfile

MAX_CHUNK_BYTES = 5 * 1024 * 1024

REDACTION_PATTERNS = [
    (re.compile(r"(?i)(authorization\s*[:=]\s*bearer\s+)[^\s]+"), r"\1[REDACTED]"),
    (re.compile(r"(?i)\b(gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"), "[REDACTED_GITHUB_TOKEN]"),
    (re.compile(r"(?i)(\b(?:token|password|passwd|client_secret|api[_-]?key)\b\s*[:=]\s*)[^\s,;]+"), r"\1[REDACTED]"),
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----", re.S), "[REDACTED_PRIVATE_KEY]"),
    (re.compile(r"\bAKIA[0-9A-Z]{16}\b"), "[REDACTED_AWS_KEY]"),
]


def redact_text(value: str, secret_values: tuple[str, ...] = ()) -> str:
    for secret in secret_values:
        if len(secret) >= 8:
            value = value.replace(secret, "[REDACTED_ENV_SECRET]")
    for pattern, replacement in REDACTION_PATTERNS:
        value = pattern.sub(replacement, value)
    return value


def split_log(data: bytes, output_dir: pathlib.Path, chunk_bytes: int = MAX_CHUNK_BYTES) -> dict:
    if not isinstance(data, bytes):
        raise TypeError("data must be bytes")
    if not 1 <= chunk_bytes <= MAX_CHUNK_BYTES:
        raise ValueError(f"chunk_bytes must be between 1 and {MAX_CHUNK_BYTES}")

    output_dir.mkdir(parents=True, exist_ok=True)
    for old in output_dir.glob("latest*"):
        if old.is_file():
            old.unlink()

    chunks = [data[offset:offset + chunk_bytes] for offset in range(0, len(data), chunk_bytes)]
    if not chunks:
        chunks = [b""]

    parts = []
    for index, chunk in enumerate(chunks, start=1):
        filename = "latest" if index == 1 else f"latest.part{index:03d}"
        (output_dir / filename).write_bytes(chunk)
        parts.append({
            "path": filename,
            "bytes": len(chunk),
            "sha256": hashlib.sha256(chunk).hexdigest(),
        })

    metadata = {
        "schema_version": 1,
        "aggregate_bytes": len(data),
        "aggregate_lines": data.count(b"\n") + (1 if data and not data.endswith(b"\n") else 0),
        "aggregate_sha256": hashlib.sha256(data).hexdigest(),
        "max_part_bytes": chunk_bytes,
        "part_count": len(parts),
        "log_parts": parts,
    }
    (output_dir / "latest.metadata.json").write_text(
        json.dumps(metadata, indent=2) + "\n", encoding="utf-8"
    )
    return metadata


def aggregate_logs(log_dir: pathlib.Path) -> bytes:
    secret_values = tuple(
        value for key, value in os.environ.items()
        if re.search(r"(TOKEN|SECRET|PASSWORD|PASSWD|PRIVATE_KEY)", key, re.I) and value
    )
    sections = []
    for path in sorted(log_dir.iterdir()):
        if path.is_file():
            raw = path.read_text(encoding="utf-8", errors="replace")
            sections.append(f"\n========== {path.name} ==========\n{redact_text(raw, secret_values)}\n")
    return "".join(sections).encode("utf-8")


def publish(output_dir: pathlib.Path, repository: str, branch: str) -> bool:
    token = os.environ.get("HUSK_LOGS_GITHUB_TOKEN", "")
    if not token:
        print("HUSK_LOGS_GITHUB_TOKEN is not configured; logs remain in build artifacts.")
        return False

    with tempfile.TemporaryDirectory(prefix="husk-log-publish-") as temporary:
        worktree = pathlib.Path(temporary)
        for path in output_dir.iterdir():
            if path.is_file():
                shutil.copy2(path, worktree / path.name)

        env = os.environ.copy()
        env.update({
            "GIT_AUTHOR_NAME": "Husk Build Logs",
            "GIT_AUTHOR_EMAIL": "husk-build-logs@users.noreply.github.com",
            "GIT_COMMITTER_NAME": "Husk Build Logs",
            "GIT_COMMITTER_EMAIL": "husk-build-logs@users.noreply.github.com",
        })
        subprocess.run(["git", "init", "-q", str(worktree)], check=True)
        subprocess.run(["git", "-C", str(worktree), "add", "."], check=True)
        subprocess.run(
            ["git", "-C", str(worktree), "commit", "-q", "-m", "chore(logs): replace latest Husk build log"],
            check=True,
            env=env,
        )
        auth = base64.b64encode(f"x-access-token:{token}".encode()).decode()
        result = subprocess.run(
            [
                "git", "-C", str(worktree),
                "-c", f"http.extraheader=AUTHORIZATION: basic {auth}",
                "push", "--force",
                f"https://github.com/{repository}.git",
                f"HEAD:refs/heads/{branch}",
            ],
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            env=env,
        )
        if result.returncode:
            print("WARNING: GitHub rejected the log-branch push; build artifacts remain available.")
            print(result.stdout[-4000:])
            if "403" in result.stdout or "denied" in result.stdout.lower():
                print(
                    "ACTION REQUIRED: replace Codemagic HUSK_LOGS_GITHUB_TOKEN with a token "
                    "that has access to this repository and Contents: Read and write "
                    "(fine-grained token), or classic PAT repo scope. Recheck the "
                    "husk-ios environment group and restart the build."
                )
            return False
        print(f"Published redacted log parts to {repository}@{branch}.")
        return True


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log-dir", required=True, type=pathlib.Path)
    parser.add_argument("--output-dir", required=True, type=pathlib.Path)
    parser.add_argument("--repository", required=True)
    parser.add_argument("--branch", default="husk-build-logs")
    args = parser.parse_args()

    if not args.log_dir.is_dir():
        raise SystemExit(f"log directory does not exist: {args.log_dir}")
    metadata = split_log(aggregate_logs(args.log_dir), args.output_dir)
    print(
        f"Prepared {metadata['aggregate_bytes']} bytes in {metadata['part_count']} "
        f"part(s), maximum {metadata['max_part_bytes']} bytes each."
    )
    publish(args.output_dir, args.repository, args.branch)


if __name__ == "__main__":
    main()
