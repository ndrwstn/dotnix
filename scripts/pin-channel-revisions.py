#!/usr/bin/env python3
"""Pin root nixpkgs inputs in flake.lock to Hydra channel revisions.

This intentionally overrides the branch-tip revisions selected by
`nix flake update` with the revisions currently advertised by the NixOS
channels. Channel revisions are only promoted after Hydra has finished
building and testing them, so the resulting lock can be built from cache
immediately.
"""

import json
import os
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path


CHANNELS = {
    "nixpkgs": "nixos-26.05",
    "nixpkgs-unstable": "nixos-unstable",
}
CHANNEL_URL = "https://channels.nixos.org/{channel}/git-revision"
COMMIT_URL = "https://api.github.com/repos/NixOS/nixpkgs/commits/{rev}"
REVISION_PATTERN = re.compile(r"^[0-9a-f]{40}$")


def curl(url: str, timeout: int = 30) -> str:
    """Fetch a URL with curl, raising on HTTP or transport errors."""
    command = ["curl", "-fsSL", "--max-time", str(timeout)]
    if "api.github.com" in url:
        command += ["-H", "Accept: application/vnd.github+json"]
        token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
        if token:
            command += ["-H", f"Authorization: Bearer {token}"]
    try:
        result = subprocess.run(
            command + [url],
            capture_output=True,
            text=True,
            timeout=timeout + 5,
            check=False,
        )
    except subprocess.TimeoutExpired as error:
        raise RuntimeError(f"Timed out fetching {url}") from error
    if result.returncode != 0:
        raise RuntimeError(
            f"Failed to fetch {url}: {result.stderr.strip() or result.stdout.strip()}"
        )
    return result.stdout.strip()


def get_channel_revision(name: str, channel: str) -> str:
    revision = curl(CHANNEL_URL.format(channel=channel))
    if not REVISION_PATTERN.fullmatch(revision):
        raise RuntimeError(f"{name}: unexpected revision from {channel}: {revision!r}")
    return revision


def prefetch_nar_hash(revision: str) -> str:
    result = subprocess.run(
        [
            "nix",
            "flake",
            "prefetch",
            "--json",
            f"github:NixOS/nixpkgs/{revision}",
        ],
        capture_output=True,
        text=True,
        timeout=300,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(
            f"Failed to prefetch nixpkgs {revision}: "
            f"{result.stderr.strip() or result.stdout.strip()}"
        )
    try:
        nar_hash = json.loads(result.stdout)["hash"]
    except (KeyError, json.JSONDecodeError) as error:
        raise RuntimeError(
            f"Unexpected nix flake prefetch output for {revision}: "
            f"{result.stdout.strip()}"
        ) from error
    if not isinstance(nar_hash, str) or not nar_hash.startswith("sha256-"):
        raise RuntimeError(f"Unexpected narHash for {revision}: {nar_hash!r}")
    return nar_hash


def get_last_modified(revision: str) -> int:
    data = json.loads(curl(COMMIT_URL.format(rev=revision)))
    try:
        date = data["commit"]["committer"]["date"]
        return int(datetime.fromisoformat(date.replace("Z", "+00:00")).timestamp())
    except (KeyError, TypeError, ValueError) as error:
        raise RuntimeError(
            f"Could not determine commit timestamp for {revision}"
        ) from error


def resolve_root_node(lock: dict, name: str) -> str:
    """Find the node referenced by a root flake input."""
    root = lock.get("nodes", {}).get("root", {})
    root_inputs = root.get("inputs", {}) if isinstance(root, dict) else {}
    node_key = root_inputs.get(name)
    if not isinstance(node_key, str):
        raise RuntimeError(f"Root input {name!r} not found in flake.lock")
    if node_key not in lock.get("nodes", {}):
        raise RuntimeError(f"Root input {name!r} points to missing node {node_key!r}")
    return node_key


def apply_pins(lock: dict, pins: dict[str, dict]) -> bool:
    """Write {rev, narHash, lastModified} pins into root input nodes."""
    changed = False
    for name, pin in pins.items():
        node_key = resolve_root_node(lock, name)
        node = lock["nodes"][node_key]
        locked = node.setdefault("locked", {})
        if locked.get("owner") != "NixOS" or locked.get("repo") != "nixpkgs":
            raise RuntimeError(
                f"Refusing to pin non-nixpkgs input {name!r} "
                f"({locked.get('owner')}/{locked.get('repo')})"
            )
        for field in ("rev", "narHash", "lastModified"):
            value = pin[field]
            if locked.get(field) != value:
                locked[field] = value
                changed = True
    return changed


def update_pins(lock_path: Path) -> bool:
    lock = json.loads(lock_path.read_text())
    pins = {}
    for name, channel in CHANNELS.items():
        node_key = resolve_root_node(lock, name)
        locked = lock["nodes"][node_key].get("locked", {})
        revision = get_channel_revision(name, channel)
        current_revision = locked.get("rev")
        if current_revision == revision:
            print(f"{name}: already pinned to {channel} revision {revision}")
            pins[name] = {
                "rev": revision,
                "narHash": locked.get("narHash"),
                "lastModified": locked.get("lastModified"),
            }
            continue
        nar_hash = prefetch_nar_hash(revision)
        last_modified = get_last_modified(revision)
        print(f"{name}: pinning {channel} revision {revision}")
        pins[name] = {
            "rev": revision,
            "narHash": nar_hash,
            "lastModified": last_modified,
        }

    changed = apply_pins(lock, pins)
    if changed:
        lock_path.write_text(json.dumps(lock, indent=2) + "\n")
        print(f"Updated {lock_path}")
    else:
        print(f"{lock_path} already reflects channel revisions")
    return changed


def main() -> int:
    lock_path = Path(sys.argv[1] if len(sys.argv) > 1 else "flake.lock")
    if not lock_path.exists():
        print(f"File not found: {lock_path}", file=sys.stderr)
        return 1
    try:
        update_pins(lock_path)
    except (OSError, RuntimeError, json.JSONDecodeError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
