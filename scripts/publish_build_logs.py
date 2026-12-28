#!/usr/bin/env python3
"""Redact, split and publish a latest-run build-log snapshot into this repo's main branch."""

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
        relative = path.relative_to(directory).as_posix()
        sections.append(b"\n========== " + relative.encode() + b" ==========\n")
        sections.append(redact(path.read_bytes()))
        sections.append(b"\n")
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
        req = urllib.request.Request(
            self.root + path, data=data, method=method,
            headers={
                "Authorization": f"Bearer {self.token}",
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28",
                "User-Agent": "Husk-Build-Log-Uploader",
                **({"Content-Type": "application/json"} if data is not None else {}),
            },
        )
        try:
            with urllib.request.urlopen(req, timeout=90) as response:
                return json.loads(response.read().decode())
        except urllib.error.HTTPError as error:
            detail = error.read().decode("utf-8", errors="replace")[:1000]
            raise RuntimeError(f"GitHub API HTTP {error.code}: {detail}") from error

    def publish(self, payload: bytes, builder: str, commit: str, build_id: str) -> str:
        prefix = f"{LOG_PREFIX}/{builder}/latest"
        chunks = split_bytes(payload)
        parts = []
        for index, chunk in enumerate(chunks, start=1):
            parts.append({
                "path": f"{prefix}/part-{index:03d}.log",
                "bytes": len(chunk),
                "sha256": hashlib.sha256(chunk).hexdigest(),
                "data": chunk,
            })
        metadata = {
            "schema_version": 1,
            "project": "Husk",
            "builder": builder,
            "source_commit": commit,
            "build_id": build_id,
            "published_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "aggregate_bytes": len(payload),
            "aggregate_lines": payload.count(b"\n") + (1 if payload and not payload.endswith(b"\n") else 0),
            "aggregate_sha256": hashlib.sha256(payload).hexdigest(),
            "max_part_bytes": MAX_PART_BYTES,
            "part_count": len(parts),
            "parts": [{k: v for k, v in part.items() if k != "data"} for part in parts],
        }
        files = [(f"{prefix}/metadata.json", json.dumps(metadata, indent=2, sort_keys=True).encode())]
        files.extend((part["path"], part["data"]) for part in parts)

        # Use a compare-and-swap update against main; never create or push a source branch.
        for attempt in range(1, 4):
            ref = self.request("GET", "/git/ref/heads/main")
            parent = ref["object"]["sha"]
            current = self.request("GET", f"/git/trees/{parent}?recursive=1")
            entries_by_path = {
                item["path"]: {"path": item["path"], "mode": "100644", "type": "blob", "sha": None}
                for item in current.get("tree", [])
                if item.get("type") == "blob" and item.get("path", "").startswith(prefix + "/")
            }
            for path, content in files:
                blob = self.request("POST", "/git/blobs", {
                    "content": base64.b64encode(content).decode("ascii"),
                    "encoding": "base64",
                })
                entries_by_path[path] = {"path": path, "mode": "100644", "type": "blob", "sha": blob["sha"]}
            tree = self.request("POST", "/git/trees", {"base_tree": current["sha"], "tree": list(entries_by_path.values())})
            commit_obj = self.request("POST", "/git/commits", {
                "message": f"build-logs({builder}): replace latest redacted log parts",
                "tree": tree["sha"],
                "parents": [parent],
            })
            try:
                self.request("PATCH", "/git/refs/heads/main", {"sha": commit_obj["sha"], "force": False})
                return commit_obj["html_url"]
            except RuntimeError:
                if attempt == 3:
                    raise
                time.sleep(attempt)
        raise RuntimeError("could not publish log snapshot after three main-branch update attempts")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log_directory", type=Path)
    parser.add_argument("--builder", choices=("codemagic", "github-actions"), required=True)
    args = parser.parse_args()

    token = os.environ.get("HUSK_LOGS_GITHUB_TOKEN", "")
    repository = os.environ.get("HUSK_LOGS_REPOSITORY") or os.environ.get("GITHUB_REPOSITORY", "")
    branch = os.environ.get("HUSK_LOGS_BRANCH", "main")
    if branch != "main":
        parser.error("Husk build logs are written to main; separate branches are not used")
    if not token or not repository or "/" not in repository:
        parser.error("set HUSK_LOGS_GITHUB_TOKEN and HUSK_LOGS_REPOSITORY (or GITHUB_REPOSITORY)")
    try:
        payload = collect_logs(args.log_directory)
        url = GitHub(token, repository).publish(
            payload, args.builder,
            os.environ.get("CM_COMMIT") or os.environ.get("GITHUB_SHA", "unknown"),
            os.environ.get("CM_BUILD_ID") or os.environ.get("GITHUB_RUN_ID", "unknown"),
        )
    except Exception as error:
        print(f"ERROR: build-log publication failed: {error}", file=sys.stderr)
        return 1
    print(f"Published {len(payload)} redacted bytes in {len(split_bytes(payload))} parts: {url}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
