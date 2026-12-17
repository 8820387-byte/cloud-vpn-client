"""Package a signed, notarized Cloud.app locally using Sparkle 2.11 and Keychain."""

import argparse
import base64
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit
import xml.etree.ElementTree as ET
from xml.parsers.expat import ExpatError


SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
ARCHITECTURES = {"arm64": "arm64", "amd64": "x86_64"}


def run(*args):
    result = subprocess.run(args, capture_output=True, text=True, errors="replace")
    if result.returncode:
        # Do not echo Keychain tool output to build logs.
        raise ValueError(f"{Path(args[0]).name} failed (exit {result.returncode})")
    return result.stdout.strip()


def check_base64(value, size, field):
    try:
        if isinstance(value, str) and len(base64.b64decode(value, validate=True)) == size:
            return
    except ValueError:
        pass
    raise ValueError(f"{field} must encode {size} bytes in Base64")


def feed_location(url):
    if isinstance(url, str) and url.startswith("https://") and not re.search(r"[\s\\?#\x00-\x1f\x7f]", url):
        parts = urlsplit(url)
        match = re.search(r"/(arm64|amd64)/appcast\.xml\Z", parts.path)
        if match and parts.hostname and parts.username is None and parts.port != 0:
            return url.rsplit("/", 1)[0] + "/", match.group(1)
    raise ValueError("SUFeedURL must end in /{arm64|amd64}/appcast.xml on HTTPS")


def check_app(app, tools, previous_build):
    if app.name != "Cloud.app":
        raise ValueError("--app must point to Cloud.app")
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if not isinstance(info, dict):
        raise ValueError("Invalid Info.plist")
    if info.get("CFBundleIdentifier") != "com.follow.clash":
        raise ValueError("Bundle identifier does not match Cloud 2.6.1 for Mac")
    if not (app / "Contents/Frameworks/Sparkle.framework/Sparkle").is_file():
        raise ValueError("Missing embedded Sparkle framework")
    for flag in ("SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction"):
        if info.get(flag) is not True:
            raise ValueError(f"{flag} must be true")
    key = info.get("SUPublicEDKey")
    check_base64(key, 32, "SUPublicEDKey")
    prefix, arch = feed_location(info.get("SUFeedURL"))
    build = info.get("CFBundleVersion")
    if (not isinstance(build, str) or not re.fullmatch("[0-9]+", build)
            or previous_build < 0 or int(build) <= previous_build):
        raise ValueError("CFBundleVersion must be an integer above --previous-build (>= 0)")

    name = info.get("CFBundleExecutable")
    if not isinstance(name, str) or not name or Path(name).name != name:
        raise ValueError("Missing or invalid CFBundleExecutable")
    macos = app / "Contents/MacOS"
    executable, core = macos / name, macos / "FlClashCore"
    if executable == core or not executable.is_file() or not core.is_file():
        raise ValueError("Expected both the app executable and FlClashCore")
    cpu = ARCHITECTURES[arch]
    if cpu not in run("/usr/bin/lipo", "-archs", executable).split():
        raise ValueError(f"App executable lacks {cpu}")
    # CloudUpdater reads a thin Mach-O header. A one-slice fat file can
    # still report just one CPU to lipo and would disable updates at runtime.
    with core.open("rb") as stream:
        thin = stream.read(4) == bytes.fromhex("cf fa ed fe")
    if not thin or run("/usr/bin/lipo", "-archs", core).split() != [cpu]:
        raise ValueError(f"FlClashCore must be a thin {cpu} executable matching SUFeedURL")
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
    run("/usr/sbin/spctl", "--assess", "--type", "execute", app)
    if run(tools / "generate_keys", "-p") != key:
        raise ValueError("SUPublicEDKey does not match the Sparkle Keychain public key")
    return build, prefix, arch


def verify_release(tools, feed, archive, build, prefix):
    # Sparkle extracts the embedded XML signature and checks the signed length.
    verify = tools / "sign_update"
    run(verify, "--verify", feed)
    root = ET.parse(feed).getroot()
    items = root.findall("channel/item")
    if root.tag != "rss" or len(items) != 1 or len(root.findall(".//enclosure")) != 1:
        raise ValueError("Expected one full update in appcast.xml")
    item = items[0]
    enclosure = item.find("enclosure")
    if enclosure is None or item.findtext(SPARKLE + "version") != build:
        raise ValueError("Appcast item does not match CFBundleVersion")
    if enclosure.get("url") != prefix + archive.name:
        raise ValueError("Unexpected download URL in appcast.xml")
    size = archive.stat().st_size
    if not size or enclosure.get("length") != str(size):
        raise ValueError("Appcast length does not match ZIP size")
    signature = enclosure.get(SPARKLE + "edSignature")
    check_base64(signature, 64, "sparkle:edSignature")
    run(verify, "--verify", archive, signature)


def package(app, tools, output, previous_build):
    app, tools, output = app.resolve(), tools.resolve(), output.resolve()
    if output == app or app in output.parents:
        raise ValueError("Choose an output directory outside Cloud.app")
    if output.exists() and (not output.is_dir() or any(output.iterdir())):
        raise ValueError("Choose a new or empty output directory")
    build, prefix, arch = check_app(app, tools, previous_build)
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as staging:
        archive = Path(staging) / f"Cloud-{build}-{arch}.zip"
        feed = Path(staging) / "appcast.xml"
        run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive)
        run(tools / "generate_appcast", "--download-url-prefix", prefix,
            "--maximum-deltas", "0", staging)
        verify_release(tools, feed, archive, build, prefix)
        for file in (archive, feed):
            file.rename(output / file.name)
    return output / archive.name, output / feed.name


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path, help="Path to Cloud.app")
    parser.add_argument("--bin", required=True, type=Path, help="Sparkle 2.11 bin directory")
    parser.add_argument("--output", required=True, type=Path, help="New or empty directory")
    parser.add_argument("--previous-build", required=True, type=int,
                        help="Last published CFBundleVersion for this architecture")
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("Run this command on macOS")
    try:
        archive, feed = package(args.app, args.bin, args.output, args.previous_build)
    except (ValueError, OSError, plistlib.InvalidFileException, ET.ParseError, ExpatError) as exc:
        parser.exit(1, f"Release failed: {exc}\n")
    print(f"Verified local files (nothing uploaded):\n{archive}\n{feed}")


if __name__ == "__main__":
    main()
