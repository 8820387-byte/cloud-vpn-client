"""Test the local build contract without invoking Xcode or accessing Keychain."""
import base64
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from argparse import Namespace
from unittest.mock import patch

import build_macos_local as mac


class LocalBuildTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.args = Namespace(arch="arm64", channel="pre", version="2.6.2+2026121701",
                              base_url="https://example.org/test/", bin=self.root / "tools",
                              dry_run=False)
        self.app = self.root / "build/macos/Build/Products/Release/Cloud.app"
        for file in [self.app / "Contents/Frameworks/Sparkle.framework/Sparkle",
                     self.root / "core/Clash.Meta/go.mod",
                     self.root / "lib/sdk/flutter_xboard_sdk/pubspec.yaml"]:
            file.parent.mkdir(parents=True, exist_ok=True)
            file.touch()
        self.key = base64.b64encode(b"x" * 32).decode()
        self.wrong = False
        self.steps = []
        for mocker in [patch.object(mac, "ROOT", self.root),
                       patch.object(mac.sys, "platform", "darwin"),
                       patch.object(mac.platform, "machine", side_effect=lambda: mac.CPUS[self.args.arch]),
                       patch.object(mac.subprocess, "run", side_effect=self.command),
                       patch.object(mac.subprocess, "check_output",
                                    side_effect=lambda *a, **k: mac.CPUS[self.args.arch])]:
            mocker.start()
            self.addCleanup(mocker.stop)

    def command(self, cmd, **opts):
        self.steps.append((cmd, opts))
        if Path(cmd[0]).name == "generate_keys":
            self.assertEqual(cmd[1:], ["-p"])
            return subprocess.CompletedProcess(cmd, 0, stdout=self.key)
        if cmd[:3] == ("flutter", "build", "macos"):
            info = dict(CFBundleExecutable="Cloud", CFBundleIdentifier="com.follow.clash",
                        CFBundleShortVersionString="2.6.2", CFBundleVersion="2026121701",
                        SUPublicEDKey=self.key, SURequireSignedFeed=True, SUVerifyUpdateBeforeExtraction=True,
                        SUFeedURL=self.args.base_url + ("bad" if self.wrong else self.args.arch) + "/appcast.xml")
            (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        return subprocess.CompletedProcess(cmd, 0)

    def test_build_channels_and_architectures(self):
        for arch, channel in [("arm64", "pre"), ("amd64", "stable")]:
            self.args.arch, self.args.channel = arch, channel
            self.assertEqual(mac.build(self.args), self.app)
            core, flutter = self.steps[-2:]
            self.assertEqual(core[0][-4:], ("--arch", arch, "--env", channel))
            prefix = "CLOUD_MAC_PRE" if channel == "pre" else "CLOUD_MAC"
            self.assertEqual(core[1]["env"][prefix + "_UPDATE_PUBLIC_KEY"], self.key)
            self.assertIn("--build-number=2026121701", flutter[0])
            self.assertIn("--build-name=2.6.2", flutter[0])
            self.assertIn("--dart-define=APP_ENV=" + channel, flutter[0])

    def test_mixed_architecture_metadata_rejected(self):
        self.wrong = True
        with self.assertRaisesRegex(ValueError, "SUFeedURL"):
            mac.build(self.args)

    def test_dry_run_and_bad_inputs_never_call_external_tools(self):
        self.args.dry_run = True
        self.assertTrue(mac.build(self.args)[-1].endswith("/arm64/appcast.xml"))
        self.args.dry_run = False
        self.args.version = "2.6.1"
        with self.assertRaises(ValueError):
            mac.build(self.args)
        self.assertFalse(self.steps)


if __name__ == "__main__":
    unittest.main()
