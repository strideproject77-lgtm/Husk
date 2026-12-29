#!/usr/bin/env python3
"""Redact and archive CodeMagic build logs on the dedicated Husk log branch.

Authentication intentionally matches Stride's proven Git HTTPS push flow:
x-access-token:<PAT> over HTTP Basic via git's http.extraheader. The token is
never placed in the remote URL or printed in diagnostics.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

MAX_PART_BYTES = 4 * 1024 * 1024
LOG_PREFIX = ".build-logs"


def redact(data: bytes) -> bytes:
    text = data.decode("utf-8", errors="replace")
    patterns = [
        (re.compile(r"(?i)(authorization\s*[:=]\s*bearer\s+)[^\s]+"), r"\1[REDACTED]"),
        (re.compile(r"(?i)\b(gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"), "[REDACTED_GITHUB_TOKEN]"),
        (re.compile(r"(?i)(\b(?:token|password|passwd|client_secret|api[_-]?key)\b\s*[:=]\s*)[^\s,;]+"), r"\1[REDACTED]"),
        (re.compile(r"\bAKIA[0-9A-Z]{16}\b"), "[REDACTED_AWS_KEY]"),
        (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----", re.S), "[REDACTED_PRIVATE_KEY]"),
    ]
    for pattern, replacement in patterns:
        text = pattern.sub(replacement, text)
    return text.encode("utf-8")


def split_bytes(data: bytes, maximum: int = MAX_PART_BYTES) -> list[bytes]:
    if not 1 <= maximum <= MAX_PART_BYTES:
        raise ValueError(f"part size must be between 1 and {MAX_PART_BYTES}")
    return [data[offset:offset + maximum] for offset in range(0, len(data), maximum)] or [b""]


def collect_logs(directory: Path) -> bytes:
    if not directory.is_dir():
        raise FileNotFoundError(f"log directory does not exist: {directory}")
    sections = []
    for path in sorted(directory.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        if path.suffix.lower() not in {".log", ".txt", ".json", ".out"}:
            continue
        sections.extend((
            b"\n========== " + path.relative_to(directory).as_posix().encode() + b" ==========\n",
            redact(path.read_bytes()), b"\n",
        ))
    payload = b"".join(sections)
    if not payload.strip():
        raise ValueError("no non-empty log content found; refusing to publish an empty snapshot")
    return payload


def build_archive_files(payload: bytes, builder: str, commit: str, build_id: str,
                        published_at: str | None = None) -> dict[str, bytes]:
    if builder != "codemagic":
        raise ValueError("only CodeMagic logs may be archived by this publisher")
    safe_id = re.sub(r"[^A-Za-z0-9._-]", "-", build_id).strip(".-")
    if not safe_id:
        safe_id = hashlib.sha256(payload).hexdigest()[:16]
    prefix = f"{LOG_PREFIX}/codemagic/builds/{safe_id}"
    chunks = split_bytes(payload)
    parts = []
    files: dict[str, bytes] = {}
    for index, chunk in enumerate(chunks, start=1):
        path = f"{prefix}/part-{index:03d}.log"
        parts.append({"path": path, "bytes": len(chunk), "sha256": hashlib.sha256(chunk).hexdigest()})
        files[path] = chunk

    published_at = published_at or time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    metadata = {
        "schema_version": 1, "project": "Husk", "builder": builder,
        "source_commit": commit, "build_id": build_id, "published_at": published_at,
        "aggregate_bytes": len(payload),
        "aggregate_lines": payload.count(b"\n") + (1 if payload and not payload.endswith(b"\n") else 0),
        "aggregate_sha256": hashlib.sha256(payload).hexdigest(),
        "max_part_bytes": MAX_PART_BYTES, "part_count": len(parts), "parts": parts,
    }
    files[f"{prefix}/metadata.json"] = json.dumps(metadata, indent=2, sort_keys=True).encode()
    files[f"{LOG_PREFIX}/codemagic/latest.json"] = json.dumps({
        "project": "Husk", "builder": "codemagic", "build_id": build_id,
        "source_commit": commit, "metadata_path": f"{prefix}/metadata.json",
        "published_at": published_at,
    }, indent=2, sort_keys=True).encode()
    return files


def git_auth_header(token: str) -> str:
    encoded = base64.b64encode(f"x-access-token:{token}".encode()).decode("ascii")
    return f"AUTHORIZATION: basic {encoded}"


def github_permission_hint(detail: str) -> str:
    lowered = detail.lower()
    denied = (
        "403" in lowered
        or ("permission to " in lowered and "denied" in lowered)
        or "write access to repository not granted" in lowered
        or "resource not accessible by personal access token" in lowered
    )
    if not denied:
        return ""
    return (
        " GitHub rejected the log-branch write (HTTP 403). Verify that "
        "HUSK_LOGS_GITHUB_TOKEN is set in CodeMagic's 'husk-ios' environment "
        "group, and that the token is authorized for strideproject77-lgtm/Husk "
        "with repository Contents: Read and write. Updating GitHub Actions "
        "repository secrets alone does not update CodeMagic environment groups."
    )


class GitPublisher:
    def __init__(self, token: str, repository: str, branch: str):
        if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository):
            raise ValueError("HUSK_LOGS_REPOSITORY must be in owner/repository form")
        if branch != "husk-codemagic-logs":
            raise ValueError("CodeMagic logs must be published to husk-codemagic-logs")
        self.repository = repository
        self.branch = branch
        self.remote = f"https://github.com/{repository}.git"
        self.header = git_auth_header(token)

    def git(self, cwd: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
        command = ["git", "-c", f"http.extraheader={self.header}", *args]
        result = subprocess.run(command, cwd=cwd, text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, check=False)
        if check and result.returncode:
            detail = (result.stderr or result.stdout).strip()[-3000:]
            raise RuntimeError(f"Git operation '{' '.join(args[:2])}' failed "
                               f"(exit {result.returncode}): {detail}")
        return result

    def check_write_access(self) -> str:
        """Test GitHub receive-pack permission with a local-only dry run."""
        with tempfile.TemporaryDirectory(prefix="husk-log-preflight-") as temporary:
            work = Path(temporary)
            self.git(work, "init", "--initial-branch", self.branch)
            self.git(work, "config", "user.name", "Husk CodeMagic Permission Preflight")
            self.git(work, "config", "user.email", "husk-codemagic-preflight@users.noreply.github.com")
            self.git(work, "remote", "add", "origin", self.remote)
            probe = self.git(work, "ls-remote", "--exit-code", "--heads", "origin",
                             f"refs/heads/{self.branch}", check=False)
            if probe.returncode == 0 and probe.stdout.strip():
                self.git(work, "fetch", "--no-tags", "origin", f"refs/heads/{self.branch}")
                self.git(work, "checkout", "-B", self.branch, "FETCH_HEAD")
            elif probe.returncode == 2:
                # git init already created the empty destination branch locally.
                pass
            else:
                detail = (probe.stderr or probe.stdout).strip()[-3000:]
                raise RuntimeError(
                    f"Cannot inspect destination branch {self.branch} "
                    f"(git ls-remote exit {probe.returncode}): {detail}"
                    f"{github_permission_hint(detail)}"
                )
            self.git(work, "commit", "--allow-empty", "-m",
                     "CodeMagic log publisher permission preflight")
            dry_run = self.git(work, "push", "--dry-run", "origin",
                                f"HEAD:refs/heads/{self.branch}", check=False)
            if dry_run.returncode:
                detail = (dry_run.stderr or dry_run.stdout).strip()[-3000:]
                raise RuntimeError(
                    f"GitHub log-branch write preflight failed (exit {dry_run.returncode}): "
                    f"{detail}{github_permission_hint(detail)}"
                )
            return f"https://github.com/{self.repository}/tree/{self.branch}"

    def publish(self, files: dict[str, bytes], build_id: str) -> str:
        with tempfile.TemporaryDirectory(prefix="husk-log-publish-") as temporary:
            work = Path(temporary)
            self.git(work, "init", "--initial-branch", self.branch)
            self.git(work, "config", "user.name", "Husk CodeMagic Log Publisher")
            self.git(work, "config", "user.email", "husk-codemagic-logs@users.noreply.github.com")
            self.git(work, "remote", "add", "origin", self.remote)

            probe = self.git(work, "ls-remote", "--exit-code", "--heads", "origin",
                             f"refs/heads/{self.branch}", check=False)
            if probe.returncode == 0 and probe.stdout.strip():
                self.git(work, "fetch", "--no-tags", "origin", f"refs/heads/{self.branch}")
                self.git(work, "checkout", "-B", self.branch, "FETCH_HEAD")
            elif probe.returncode != 2:
                detail = (probe.stderr or probe.stdout).strip()[-3000:]
                raise RuntimeError(f"Cannot inspect destination branch {self.branch} "
                                   f"(git ls-remote exit {probe.returncode}): {detail}")

            for attempt in range(1, 4):
                for relative, content in files.items():
                    destination = work / relative
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    destination.write_bytes(content)
                self.git(work, "add", "--all")
                status = self.git(work, "status", "--porcelain")
                if not status.stdout.strip():
                    raise RuntimeError(f"Build {build_id} produced no new archive changes")
                self.git(work, "commit", "-m", f"codemagic logs: archive build {build_id}")
                push = self.git(work, "push", "origin", f"HEAD:refs/heads/{self.branch}", check=False)
                if push.returncode == 0:
                    return (f"https://github.com/{self.repository}/tree/{self.branch}/"
                            f"{LOG_PREFIX}/codemagic/builds/{build_id}")
                if attempt == 3:
                    detail = (push.stderr or push.stdout).strip()[-3000:]
                    hint = github_permission_hint(detail)
                    raise RuntimeError(f"Git push to {self.branch} failed after {attempt} attempts "
                                       f"(exit {push.returncode}): {detail}{hint}")

                # Another CodeMagic run may have advanced the branch. Refresh its
                # tip, then replay this build's immutable archive and latest pointer.
                fetch = self.git(work, "fetch", "--no-tags", "origin",
                                 f"refs/heads/{self.branch}", check=False)
                if fetch.returncode:
                    detail = (fetch.stderr or fetch.stdout).strip()[-3000:]
                    raise RuntimeError(f"Push failed and destination branch could not be refreshed: {detail}")
                self.git(work, "checkout", "-B", self.branch, "FETCH_HEAD")
            raise RuntimeError("unreachable: log publication retry loop exhausted")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log_directory", type=Path, nargs="?")
    parser.add_argument("--builder", choices=("codemagic",), default="codemagic")
    parser.add_argument("--check-access", action="store_true",
                        help="verify log-branch push permission without changing the remote")
    args = parser.parse_args()
    token = os.environ.get("HUSK_LOGS_GITHUB_TOKEN", "")
    repository = os.environ.get("HUSK_LOGS_REPOSITORY") or os.environ.get("GITHUB_REPOSITORY", "")
    branch = os.environ.get("HUSK_LOGS_BRANCH", "husk-codemagic-logs")
    if not token:
        parser.error("CodeMagic environment group 'husk-ios' must define HUSK_LOGS_GITHUB_TOKEN")
    if not repository:
        parser.error("HUSK_LOGS_REPOSITORY is missing")
    try:
        publisher = GitPublisher(token, repository, branch)
        if args.check_access:
            url = publisher.check_write_access()
            print(f"GitHub log-branch write preflight passed: {url}")
            return 0
        if args.log_directory is None:
            parser.error("log_directory is required unless --check-access is used")
        payload = collect_logs(args.log_directory)
        commit = os.environ.get("CM_COMMIT") or "unknown"
        build_id = os.environ.get("CM_BUILD_ID") or os.environ.get("CM_BUILD_NUMBER")
        build_id = build_id or f"unknown-{int(time.time())}"
        files = build_archive_files(payload, args.builder, commit, build_id)
        url = publisher.publish(files, build_id)
    except Exception as error:
        print(f"ERROR: build-log publication failed: {error}", file=sys.stderr)
        return 1
    print(f"Archived {len(payload)} redacted bytes in {len(split_bytes(payload))} parts: {url}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
