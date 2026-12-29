#!/usr/bin/env python3

from __future__ import annotations

import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[3]
PROJECT = REPO_ROOT / "ADFinder.xcodeproj/project.pbxproj"
BUILD_SCRIPT = REPO_ROOT / "build-support/adflib/build-for-xcode.sh"
WORKFLOW_ROOT = REPO_ROOT / ".github/workflows"


class ADFinderXcodeContractTests(unittest.TestCase):
    def test_adflib_build_phase_uses_requested_architecture_and_fails_fast(self) -> None:
        project = PROJECT.read_text(encoding="utf-8")

        self.assertNotIn("$(CURRENT_ARCH)", project)
        self.assertEqual(
            project.count('ADFLIB_BUILD_ROOT = "$(BUILD_DIR)/adflib/$(CONFIGURATION)/$(ARCHS)";'),
            4,
        )
        self.assertIn(r'\"$ADFLIB_VERIFIED_SOURCE_ROOT\" \"$BUILD_DIR\"', project)
        self.assertIn(r'set -euo pipefail\narch=\"$ARCHS\"', project)
        self.assertIn(r'\"$CONFIGURATION\" \"$arch\"', project)

    def test_xcode_build_uses_the_provisioning_python_interpreter(self) -> None:
        build_script = BUILD_SCRIPT.read_text(encoding="utf-8")
        build_adfinder = (WORKFLOW_ROOT / "build-adfinder.yml").read_text(encoding="utf-8")

        self.assertIn('PYTHON="${ADFLIB_PYTHON:?adflib_python_required}"', build_script)
        self.assertNotIn('python3 "$STAGER"', build_script)
        self.assertIn('ADFLIB_PYTHON="$(command -v python3)"', build_adfinder)
        self.assertIn('echo "ADFLIB_PYTHON=$ADFLIB_PYTHON" >> "$GITHUB_ENV"', build_adfinder)
        consumer_ci_path = WORKFLOW_ROOT / "adflib-consumers-ci.yml"
        if consumer_ci_path.is_file():
            consumer_ci = consumer_ci_path.read_text(encoding="utf-8")
            self.assertIn('ADFLIB_PYTHON="$(command -v python3)"', consumer_ci)
            self.assertIn('echo "ADFLIB_PYTHON=$ADFLIB_PYTHON" >> "$GITHUB_ENV"', consumer_ci)

    def test_packaging_scripts_do_not_deep_sign_sparkle_with_app_entitlements(self) -> None:
        build_and_package = (REPO_ROOT / "distribution/build_and_package.sh").read_text(encoding="utf-8")
        gendmg = (REPO_ROOT / "distribution/gendmg.sh").read_text(encoding="utf-8")

        for name, script in (("build_and_package.sh", build_and_package), ("gendmg.sh", gendmg)):
            for line in script.splitlines():
                stripped = line.strip()
                if stripped.startswith("#"):
                    continue
                if "codesign" in stripped and "--sign" in stripped:
                    self.assertNotIn(
                        "--deep",
                        stripped,
                        f"{name} must not combine codesign --sign with --deep (corrupts Sparkle XPC entitlements)",
                    )

        self.assertIn("Installer.xpc", build_and_package)
        self.assertIn("com.apple.security.app-sandbox", build_and_package)


if __name__ == "__main__":
    unittest.main()
