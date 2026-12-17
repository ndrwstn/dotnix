#!/usr/bin/env python3

import importlib.util
import pathlib
import unittest


SCRIPT = (
    pathlib.Path(__file__).resolve().parent.parent
    / "scripts"
    / "pin-channel-revisions.py"
)
SPEC = importlib.util.spec_from_file_location("pin_channel_revisions", SCRIPT)
pin_script = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(pin_script)


def make_lock():
    return {
        "nodes": {
            "root": {
                "inputs": {
                    "nixpkgs": "nixpkgs_2",
                    "nixpkgs-unstable": "nixpkgs-unstable",
                    "nixautopkgs": "nixautopkgs",
                }
            },
            "nixpkgs": {
                "locked": {
                    "owner": "NixOS",
                    "repo": "nixpkgs",
                    "rev": "nixautopkgs-rev",
                },
                "original": {"owner": "NixOS", "repo": "nixpkgs", "ref": "pinned"},
            },
            "nixpkgs_2": {
                "locked": {
                    "owner": "NixOS",
                    "repo": "nixpkgs",
                    "rev": "old-main",
                    "narHash": "sha256-old-main",
                    "lastModified": 1,
                },
                "original": {
                    "owner": "NixOS",
                    "repo": "nixpkgs",
                    "ref": "nixos-26.05",
                },
            },
            "nixpkgs-unstable": {
                "locked": {
                    "owner": "NixOS",
                    "repo": "nixpkgs",
                    "rev": "old-unstable",
                    "narHash": "sha256-old-unstable",
                    "lastModified": 2,
                },
                "original": {
                    "owner": "NixOS",
                    "repo": "nixpkgs",
                    "ref": "nixpkgs-unstable",
                },
            },
        }
    }


class ApplyPinsTest(unittest.TestCase):
    def test_updates_only_root_nixpkgs_nodes(self):
        lock = make_lock()
        pins = {
            "nixpkgs": {
                "rev": "new-main",
                "narHash": "sha256-new-main",
                "lastModified": 10,
            },
            "nixpkgs-unstable": {
                "rev": "new-unstable",
                "narHash": "sha256-new-unstable",
                "lastModified": 20,
            },
        }
        self.assertTrue(pin_script.apply_pins(lock, pins))
        self.assertEqual(lock["nodes"]["nixpkgs_2"]["locked"]["rev"], "new-main")
        self.assertEqual(
            lock["nodes"]["nixpkgs_2"]["locked"]["narHash"], "sha256-new-main"
        )
        self.assertEqual(lock["nodes"]["nixpkgs_2"]["locked"]["lastModified"], 10)
        self.assertEqual(
            lock["nodes"]["nixpkgs-unstable"]["locked"]["rev"], "new-unstable"
        )
        self.assertEqual(lock["nodes"]["nixpkgs"]["locked"]["rev"], "nixautopkgs-rev")

    def test_unchanged_pins_return_false(self):
        lock = make_lock()
        pins = {}
        for name, node_key in (
            ("nixpkgs", "nixpkgs_2"),
            ("nixpkgs-unstable", "nixpkgs-unstable"),
        ):
            locked = lock["nodes"][node_key]["locked"]
            pins[name] = {
                "rev": locked["rev"],
                "narHash": locked["narHash"],
                "lastModified": locked["lastModified"],
            }
        self.assertFalse(pin_script.apply_pins(lock, pins))

    def test_rejects_non_nixpkgs_node(self):
        lock = make_lock()
        lock["nodes"]["nixpkgs_2"]["locked"]["owner"] = "someone-else"
        pins = {
            "nixpkgs": {
                "rev": "new-main",
                "narHash": "sha256-new-main",
                "lastModified": 10,
            }
        }
        with self.assertRaises(RuntimeError):
            pin_script.apply_pins(lock, pins)

    def test_missing_root_input_raises(self):
        lock = make_lock()
        del lock["nodes"]["root"]["inputs"]["nixpkgs-unstable"]
        with self.assertRaises(RuntimeError):
            pin_script.resolve_root_node(lock, "nixpkgs-unstable")


if __name__ == "__main__":
    unittest.main()
