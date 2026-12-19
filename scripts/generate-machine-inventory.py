#!/usr/bin/env python3

import argparse
import json
import subprocess
import sys
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parent.parent
MACHINES_DIR = REPO_ROOT / "machines"
BEGIN_MARKER = "<!-- BEGIN MACHINE INVENTORY -->"
END_MARKER = "<!-- END MACHINE INVENTORY -->"


def machine_names() -> list[str]:
    return sorted(
        path.name
        for path in MACHINES_DIR.iterdir()
        if path.is_dir()
        and (path / "configuration.nix").is_file()
        and (path / "metadata.nix").is_file()
    )


def read_metadata(name: str) -> dict:
    metadata_path = MACHINES_DIR / name / "metadata.nix"
    result = subprocess.run(
        ["nix", "eval", "--json", "--file", str(metadata_path)],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit(
            f"Failed to evaluate {metadata_path}:\n{result.stderr.strip()}"
        )
    return json.loads(result.stdout)


def render_table() -> str:
    lines = [
        "| Machine | System | Role | Features |",
        "| --- | --- | --- | --- |",
    ]
    for name in machine_names():
        metadata = read_metadata(name)
        features = ", ".join(metadata.get("features", [])) or "—"
        lines.append(
            f"| `{name}` | `{metadata.get('system', '?')}` | "
            f"`{metadata.get('role', '?')}` | {features} |"
        )
    return "\n".join(lines)


def replace_inventory(document: str, table: str) -> str:
    begin = document.find(BEGIN_MARKER)
    end = document.find(END_MARKER)
    if begin == -1 or end == -1 or end < begin:
        raise ValueError(
            f"README must contain {BEGIN_MARKER!r} followed by {END_MARKER!r}"
        )
    return (
        document[: begin + len(BEGIN_MARKER)] + "\n\n" + table + "\n\n" + document[end:]
    )


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Render the machine inventory table from machine metadata."
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--update",
        metavar="README",
        help="Replace the marked inventory block in the given README.",
    )
    mode.add_argument(
        "--check",
        metavar="README",
        help="Fail if the marked inventory block in the given README is stale.",
    )
    args = parser.parse_args()

    table = render_table()
    if not args.update and not args.check:
        print(table)
        return 0

    readme_path = Path(args.update or args.check)
    original = readme_path.read_text()
    updated = replace_inventory(original, table)

    if args.update:
        readme_path.write_text(updated)
        print(f"Updated machine inventory in {readme_path}")
        return 0

    if updated != original:
        print(
            f"{readme_path} machine inventory is stale; run "
            f"scripts/generate-machine-inventory.py --update {readme_path}",
            file=sys.stderr,
        )
        return 1

    print(f"{readme_path} machine inventory is up to date")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
