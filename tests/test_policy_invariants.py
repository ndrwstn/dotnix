#!/usr/bin/env python3

import re
import subprocess
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parent.parent
MACHINES_DIR = REPO_ROOT / "machines"
USERS_DIR = REPO_ROOT / "users"

APPROVED_CACHIX_PUBLISHERS = {
    "molybdenum",
    "naphthalene",
    "siberia",
    "silver",
}

LITERAL_PASSWORD_HASH = re.compile(r'hashedPassword\s*=\s*"\$[0-9a-z]+\$')
PRIVATE_KEY_MARKER = re.compile(r"BEGIN (?:OPENSSH |RSA |EC |DSA )?PRIVATE KEY")


def metadata_features(machine_dir: Path) -> set[str]:
    text = (machine_dir / "metadata.nix").read_text()
    block = re.search(r"features\s*=\s*\[(.*?)\];", text, re.S)
    if block is None:
        raise AssertionError(f"{machine_dir.name}/metadata.nix has no features list")
    return set(re.findall(r'"([^"]+)"', block.group(1)))


def tracked_files(*paths: str) -> list[str]:
    result = subprocess.run(
        ["git", "ls-files", "-z", "--", *paths],
        cwd=REPO_ROOT,
        capture_output=True,
        check=True,
    )
    return [item for item in result.stdout.decode().split("\0") if item]


class AccountPolicyTest(unittest.TestCase):
    def test_no_literal_password_hashes(self):
        offenders = []
        for path in sorted(USERS_DIR.rglob("*.nix")):
            if LITERAL_PASSWORD_HASH.search(path.read_text()):
                offenders.append(str(path.relative_to(REPO_ROOT)))
        self.assertEqual(offenders, [], "literal password hashes must stay in agenix")


class CachePolicyTest(unittest.TestCase):
    def test_cachix_publishers_are_approved(self):
        publishers = {
            path.name
            for path in sorted(MACHINES_DIR.iterdir())
            if path.is_dir()
            and (path / "metadata.nix").is_file()
            and "cachix-push" in metadata_features(path)
        }
        self.assertEqual(publishers, APPROVED_CACHIX_PUBLISHERS)


class MachineLayoutTest(unittest.TestCase):
    def test_every_machine_has_metadata_and_configuration(self):
        for path in sorted(MACHINES_DIR.iterdir()):
            if not path.is_dir():
                continue
            has_metadata = (path / "metadata.nix").is_file()
            has_configuration = (path / "configuration.nix").is_file()
            if has_metadata or has_configuration:
                self.assertTrue(
                    has_metadata,
                    f"{path.name} has configuration.nix but no metadata.nix",
                )
                self.assertTrue(
                    has_configuration,
                    f"{path.name} has metadata.nix but no configuration.nix",
                )


class SecretPolicyTest(unittest.TestCase):
    def test_no_plaintext_secret_files_are_tracked(self):
        forbidden = [
            path
            for path in tracked_files("secrets")
            if path.endswith((".json", ".key", ".pem"))
        ]
        self.assertEqual(forbidden, [])

    def test_no_private_key_material_is_tracked_in_text_files(self):
        offenders = []
        for path in tracked_files(
            "secrets", "users", "machines", "systems", "features", "common", "flake.nix"
        ):
            full_path = REPO_ROOT / path
            try:
                text = full_path.read_text()
            except UnicodeDecodeError:
                continue
            if PRIVATE_KEY_MARKER.search(text):
                offenders.append(path)
        self.assertEqual(offenders, [])


if __name__ == "__main__":
    unittest.main()
