#!/usr/bin/env python3
"""Redact and archive build logs; CodeMagic runs are retained on their own branch."""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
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
        sections.extend((b"\n========== " + path.relative_to(directory).as_posix().encode() + b" ==========\n",
                         redact(path.read_bytes()), b"\n"))
    payload = b"".join(sections)
    if not payload.strip():
        raise ValueError("no non-empty log content found; refusing to publish an empty snapshot")
    return payload


class GitHub:
    def __init__(self, token: str, repository: str):
        self.token = token
        self.repository = repository
        self.root = f"https://api.github.com/repos/{repository}"

    def request(self, method: str, path: str, body: dict | None = None) -> dict:
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(
            self.root + path, data=data, method=method,
            headers={
                "Authorization": f"Bearer {self.token}",
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28",
                "User-Agent": "Husk-CodeMagic-Build-Log-Uploader",
                **({"Content-Type": "application/json"} if data is not None else {}),
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=90) as response:
                raw = response.read().decode()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as error:
            detail = error.read().decode("utf-8", errors="replace")[:1000]
            if error.code == 403:
                raise RuntimeError(
                    "GitHub rejected log upload with HTTP 403. The token must have "
                    "repository access and Contents: Read and write permission "
                    "(fine-grained PAT), or classic PAT 'repo' scope; verify that "
                    "the token is authorized for strideproject77-lgtm/Husk. "
                    f"GitHub response: {detail}"
                ) from error
            raise RuntimeError(f"GitHub API HTTP {error.code}: {detail}") from error

    def publish(self, payload: bytes, builder: str, commit: str, build_id: str) -> str:
        safe_id = re.sub(r"[^A-Za-z0-9._-]", "-", build_id).strip(".-") or hashlib.sha256(payload).hexdigest()[:16]
        if builder != "codemagic":
            raise ValueError("only CodeMagic logs may be archived by this publisher")
        branch = os.environ.get("HUSK_LOGS_BRANCH", "husk-codemagic-logs")
        prefix = f"{LOG_PREFIX}/codemagic/builds/{safe_id}"
        latest_path = f"{LOG_PREFIX}/codemagic/latest.json"

        chunks = split_bytes(payload)
        parts = [{
            "path": f"{prefix}/part-{index:03d}.log",
            "bytes": len(chunk),
            "sha256": hashlib.sha256(chunk).hexdigest(),
            "data": chunk,
        } for index, chunk in enumerate(chunks, start=1)]
        published_at = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        metadata = {
            "schema_version": 1, "project": "Husk", "builder": builder,
            "source_commit": commit, "build_id": build_id, "published_at": published_at,
            "aggregate_bytes": len(payload),
            "aggregate_lines": payload.count(b"\n") + (1 if payload and not payload.endswith(b"\n") else 0),
            "aggregate_sha256": hashlib.sha256(payload).hexdigest(),
            "max_part_bytes": MAX_PART_BYTES, "part_count": len(parts),
            "parts": [{key: value for key, value in part.items() if key != "data"} for part in parts],
        }
        files = [(f"{prefix}/metadata.json", json.dumps(metadata, indent=2, sort_keys=True).encode())]
        files.extend((part["path"], part["data"]) for part in parts)
        if latest_path:
            files.append((latest_path, json.dumps({
                "project": "Husk", "builder": "codemagic", "build_id": build_id,
                "source_commit": commit, "metadata_path": f"{prefix}/metadata.json",
                "published_at": published_at,
            }, indent=2, sort_keys=True).encode()))

        # Append an immutable build directory; only latest.json is replaced.
        for attempt in range(1, 4):
            ref = self.request("GET", f"/git/ref/heads/{branch}")
            parent = ref["object"]["sha"]
            current = self.request("GET", f"/git/trees/{parent}?recursive=1")
            entries = []
            for path, content in files:
                blob = self.request("POST", "/git/blobs", {
                    "content": base64.b64encode(content).decode("ascii"), "encoding": "base64",
                })
                entries.append({"path": path, "mode": "100644", "type": "blob", "sha": blob["sha"]})
            tree = self.request("POST", "/git/trees", {"base_tree": current["sha"], "tree": entries})
            commit_obj = self.request("POST", "/git/commits", {
                "message": f"{builder} logs: archive build {safe_id}",
                "tree": tree["sha"], "parents": [parent],
            })
            try:
                self.request("PATCH", f"/git/refs/heads/{branch}", {"sha": commit_obj["sha"], "force": False})
                return commit_obj.get("html_url", f"https://github.com/{self.repository}/tree/{branch}/{prefix}")
            except RuntimeError:
                if attempt == 3:
                    raise
                time.sleep(attempt)
        raise RuntimeError(f"could not publish logs to {branch} after three attempts")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log_directory", type=Path)
    parser.add_argument("--builder", choices=("codemagic",), default="codemagic")
    args = parser.parse_args()
    token = os.environ.get("HUSK_LOGS_GITHUB_TOKEN", "")
    repository = os.environ.get("HUSK_LOGS_REPOSITORY") or os.environ.get("GITHUB_REPOSITORY", "")
    if not token or "/" not in repository:
        parser.error("set HUSK_LOGS_GITHUB_TOKEN and HUSK_LOGS_REPOSITORY (or GITHUB_REPOSITORY)")
    if os.environ.get("HUSK_LOGS_BRANCH", "husk-codemagic-logs") != "husk-codemagic-logs":
        parser.error("CodeMagic logs must be published to husk-codemagic-logs")
    try:
        payload = collect_logs(args.log_directory)
        commit = os.environ.get("CM_COMMIT")
        build_id = os.environ.get("CM_BUILD_ID") or os.environ.get("CM_BUILD_NUMBER")
        build_id = build_id or f"unknown-{int(time.time())}"
        url = GitHub(token, repository).publish(payload, args.builder, commit or "unknown", build_id)
    except Exception as error:
        print(f"ERROR: build-log publication failed: {error}", file=sys.stderr)
        return 1
    print(f"Archived {len(payload)} redacted bytes in {len(split_bytes(payload))} parts: {url}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
