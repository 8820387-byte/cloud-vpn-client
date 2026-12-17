"""Offline tests: run python3 -B tool/test_macos_release.py on any platform."""

import base64
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch

if __package__:
    from . import macos_release as release
else:
    import macos_release as release


KEY = base64.b64encode(b"K" * 32).decode()
SIGNATURE = base64.b64encode(b"S" * 64).decode()
HOST = "https://cloud.ihezu.me/nft/updates/macos/"


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name).resolve()
        self.app = root / "Cloud.app"
        self.tools = root / "Sparkle Tools/bin"
        self.out = root / "output"
        self.macos = self.app / "Contents/MacOS"
        self.macos.mkdir(parents=True)
        (self.macos / "Cloud").touch()
        (self.macos / "FlClashCore").write_bytes(bytes.fromhex("cf fa ed fe"))
        sparkle = self.app / "Contents/Frameworks/Sparkle.framework"
        sparkle.mkdir(parents=True)
        (sparkle / "Sparkle").touch()
        self.info = dict(CFBundleExecutable="Cloud", CFBundleVersion="42",
                         CFBundleIdentifier="com.follow.clash",
                         SUFeedURL=HOST + "arm64/appcast.xml", SUPublicEDKey=KEY,
                         SURequireSignedFeed=True, SUVerifyUpdateBeforeExtraction=True)
        self.archs = {"Cloud": "x86_64 arm64", "FlClashCore": "arm64"}
        self.key = KEY
        self.calls = []
        self.fail = None
        self.edit = lambda xml: xml
        commands = patch.object(release.subprocess, "run", side_effect=self.fake_run)
        commands.start()
        self.addCleanup(commands.stop)

    def package(self, **updates):
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(self.info, **updates)))
        return release.package(self.app, self.tools, self.out, 41)

    def fake_run(self, args, **kwargs):
        tool, *params = args
        tool = Path(tool).name
        self.calls.append((tool, *params))
        out = ""
        if tool == "generate_keys":
            self.assertEqual(params, ["-p"])
            out = self.key + "\n"
        elif tool == "lipo":
            self.assertEqual(params[0], "-archs")
            out = self.archs[params[-1].name]
        elif tool == "ditto":
            self.assertEqual(params[:-1], ["-c", "-k", "--sequesterRsrc", "--keepParent", self.app])
            params[-1].write_bytes(b"zip")
        elif tool == "generate_appcast":
            prefix = self.info["SUFeedURL"].rsplit("/", 1)[0] + "/"
            self.assertEqual(params[:-1], ["--download-url-prefix", prefix, "--maximum-deltas", "0"])
            staging = Path(params[-1])
            archive, = staging.glob("*.zip")
            xml = f'''<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
                <channel><item><sparkle:version>42</sparkle:version>
                <enclosure url="{prefix}{archive.name}" length="3" sparkle:edSignature="{SIGNATURE}"/>
                </item></channel></rss>'''
            (staging / "appcast.xml").write_text(self.edit(xml), encoding="utf8")
        elif tool == "sign_update":
            self.assertEqual(params[0], "--verify")
            tool += params[1].suffix
        else:
            self.assertIn(tool, ("spctl", "codesign"))
            self.assertEqual(params[-1], self.app)
        return subprocess.CompletedProcess(args, int(self.fail == tool), stdout=out)

    def test_full_release(self):
        zip_path, feed_path = self.package()
        self.assertEqual(zip_path, self.out / "Cloud-42-arm64.zip")
        self.assertEqual(feed_path, self.out / "appcast.xml")
        self.assertEqual(set(self.out.iterdir()), {zip_path, feed_path})
        self.assertEqual([c[0] for c in self.calls], [
            "lipo", "lipo", "codesign", "spctl", "generate_keys", "ditto",
            "generate_appcast", "sign_update", "sign_update"])
        self.assertEqual(self.calls[-2][2].name, feed_path.name)
        self.assertEqual(len(self.calls[-2]), 3)
        self.assertEqual(self.calls[-1][2].name, zip_path.name)
        self.assertEqual(self.calls[-1][3], SIGNATURE)

    def test_custom_intel(self):
        self.out.mkdir()
        self.archs["FlClashCore"] = "x86_64"
        self.info["SUFeedURL"] = "https://example.org:8443/amd64/appcast.xml"
        self.assertEqual(self.package()[0].name, "Cloud-42-amd64.zip")

    def test_unsafe_metadata(self):
        invalid = {
            "CFBundleIdentifier": ["com.follow.clash.debug", "me.ihezu.cloud", ""],
            "CFBundleVersion": ["41", "40", "1.2", "42x", "", 42],
            "SUPublicEDKey": ["", KEY[:-4], "#" + KEY],
            "SURequireSignedFeed": [False, 1],
            "SUVerifyUpdateBeforeExtraction": [False, "YES"],
            "CFBundleExecutable": ["", "../Info.plist", "FlClashCore"],
            "SUFeedURL": [s + "/arm64/appcast.xml" for s in
                          ("http://x", "https://user@x", "https://", "https://x?q", "https://x#")]
                         + [HOST + "x86_64/appcast.xml", HOST + "arm64/bad.xml"],
        }
        for field, values in invalid.items():
            for value in values:
                with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                    self.package(**{field: value})
        self.assertFalse(self.calls)

    def test_missing_framework(self):
        (self.app / "Contents/Frameworks/Sparkle.framework/Sparkle").unlink()
        with self.assertRaisesRegex(ValueError, "Sparkle framework"):
            self.package()
        self.assertFalse(self.calls)

    def test_architecture_and_key(self):
        for exe, core in [("x86_64", "arm64"), ("arm64", "x86_64"), ("arm64", "arm64 x86_64")]:
            self.archs.update(Cloud=exe, FlClashCore=core)
            with self.assertRaises(ValueError):
                self.package()
        self.archs["FlClashCore"] = "arm64"
        self.key = base64.b64encode(b"X" * 32).decode()
        with self.assertRaisesRegex(ValueError, "Keychain"):
            self.package()
        self.assertFalse(self.out.exists())

    def test_reject_single_slice_fat_core(self):
        (self.macos / "FlClashCore").write_bytes(bytes.fromhex("ca fe ba be"))
        with self.assertRaisesRegex(ValueError, "thin"):
            self.package()

    def test_failed_commands_leave_no_release(self):
        for self.fail in ["codesign", "spctl", "generate_keys", "ditto", "generate_appcast",
                          "sign_update.xml", "sign_update.zip"]:
            with self.subTest(tool=self.fail), self.assertRaises(ValueError):
                self.package()
            self.assertFalse(self.out.exists() and any(self.out.iterdir()))

    def test_bad_appcast(self):
        for old, new in [('length="3"', 'length="2"'), ("42", "41"), (HOST, "https://x/"),
                         (SIGNATURE, ""), ("edSignature", "missing"), ("enclosure", "bogus")]:
            self.edit = lambda xml: xml.replace(old, new)
            with self.subTest(old=old), self.assertRaises(ValueError):
                self.package()
            self.assertFalse(any(self.out.iterdir()))

    def test_no_overwrite(self):
        self.out.mkdir()
        file = self.out / "appcast.xml"
        file.write_bytes(b"old")
        with self.assertRaises(ValueError):
            self.package()
        self.assertEqual(file.read_bytes(), b"old")
        self.assertFalse(self.calls)


if __name__ == "__main__":
    unittest.main()
