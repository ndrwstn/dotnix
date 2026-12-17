#!/usr/bin/env python3

import importlib.util
import pathlib
import unittest
from unittest import mock


SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "scripts" / "check-hydra.py"
SPEC = importlib.util.spec_from_file_location("check_hydra", SCRIPT)
check_hydra = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(check_hydra)


class CheckAncestryTest(unittest.TestCase):
    def test_pinned_behind_channel_is_built(self):
        with mock.patch.object(
            check_hydra,
            "curl_json",
            return_value={"status": "behind", "behind_by": 3, "ahead_by": 0},
        ) as curl_json:
            self.assertEqual(check_hydra.check_ancestry("pinned", "channel"), "built")
            url = curl_json.call_args.args[0]
            self.assertTrue(url.endswith("/compare/channel...pinned"))

    def test_identical_is_built(self):
        with mock.patch.object(
            check_hydra, "curl_json", return_value={"status": "identical"}
        ):
            self.assertEqual(check_hydra.check_ancestry("same", "same"), "built")

    def test_newer_than_channel_is_not_built(self):
        with mock.patch.object(
            check_hydra,
            "curl_json",
            return_value={"status": "ahead", "behind_by": 0, "ahead_by": 5},
        ):
            self.assertIsNone(check_hydra.check_ancestry("newer", "channel"))

    def test_diverged_is_not_built(self):
        with mock.patch.object(
            check_hydra, "curl_json", return_value={"status": "diverged"}
        ):
            self.assertIsNone(check_hydra.check_ancestry("pinned", "channel"))

    def test_missing_channel_rev_is_not_built(self):
        with mock.patch.object(check_hydra, "curl_json") as curl_json:
            self.assertIsNone(check_hydra.check_ancestry("pinned", ""))
            curl_json.assert_not_called()


class CheckHydraEvalTest(unittest.TestCase):
    def test_successful_latest_build_matches_rev(self):
        build = [
            {
                "buildstatus": 0,
                "nixname": "nixpkgs-tarball-26.05pre1.abcdef123456",
                "jobsetevals": None,
            }
        ]
        with mock.patch.object(check_hydra, "curl_json", return_value=build):
            self.assertEqual(
                check_hydra.check_hydra_eval("abcdef1234567890", "release-26.05"),
                "built",
            )

    def test_failed_latest_build_is_not_built(self):
        build = [
            {"buildstatus": 1, "nixname": "nixpkgs-tarball-26.05pre1.abcdef123456"}
        ]
        with mock.patch.object(check_hydra, "curl_json", return_value=build):
            self.assertIsNone(
                check_hydra.check_hydra_eval("abcdef1234567890", "release-26.05")
            )

    def test_newer_pinned_rev_does_not_match(self):
        build = [
            {"buildstatus": 0, "nixname": "nixpkgs-tarball-26.05pre1.abcdef123456"}
        ]
        with mock.patch.object(check_hydra, "curl_json", return_value=build):
            self.assertIsNone(
                check_hydra.check_hydra_eval("1111111111111111", "release-26.05")
            )


if __name__ == "__main__":
    unittest.main()
