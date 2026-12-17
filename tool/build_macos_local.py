"""Local Mac-only build, without changing pubspec.yaml or publishing anything."""
import argparse
import os
from pathlib import Path
import platform
import plistlib
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
CPUS = {"arm64": "arm64", "amd64": "x86_64"}


def build(args):
    if not re.fullmatch(r'\d+\.\d+\.\d+\+[1-9]\d*', args.version):
        raise ValueError("Expected --version X.Y.Z+build")
    version, build_number = args.version.split("+")
    if args.arch not in CPUS:
        raise ValueError("Specify --arch arm64 or amd64")
    if not args.base_url.startswith("https://"):
        raise ValueError("Use the HTTPS directory above the architecture folders")
    base_url = args.base_url.rstrip("/")
    if args.dry_run:
        return (version, build_number, args.arch, args.channel,
                f"{base_url}/{args.arch}/appcast.xml")
    if sys.platform != "darwin":
        raise ValueError("The build requires macOS and Xcode")
    if platform.machine() != CPUS[args.arch]:
        raise ValueError("Use a matching build host for the selected core")
    for path in ("core/Clash.Meta/go.mod", "lib/sdk/flutter_xboard_sdk/pubspec.yaml"):
        if not (ROOT / path).is_file():
            raise ValueError(f"Missing source dependency {path}")
    # Only ask for the public key. A missing identity must be configured on
    # the signing Mac by its owner. Never initialize, export or log keys here.
    result = subprocess.run([args.bin.resolve() / "generate_keys", "-p"],
                            capture_output=True, text=True)
    key = result.stdout.strip()
    if result.returncode or not re.fullmatch(r"[a-zA-Z0-9+/]{43}=", key):
        raise ValueError("No default Sparkle public key in the login keychain")
    prefix = "CLOUD_MAC_PRE" if args.channel == "pre" else "CLOUD_MAC"
    settings = {f"{prefix}_UPDATE_PUBLIC_KEY": key,
                f"{prefix}_UPDATE_BASE_URL": base_url}

    def run(*cmd, cwd=ROOT, extra=None):
        subprocess.run(cmd, cwd=cwd, check=True, env={**os.environ, **(extra or {})})

    sdk = ROOT / "lib/sdk/flutter_xboard_sdk"
    run("flutter", "pub", "get")
    run("flutter", "pub", "get", cwd=sdk)
    for directory in (sdk, ROOT):
        run("dart", "run", "build_runner", "build", "--delete-conflicting-outputs", cwd=directory)
    run("dart", "setup.dart", "macos", "--out", "core", "--arch", args.arch,
        "--env", args.channel, extra=settings)
    run("flutter", "build", "macos", "--release", "--no-pub",
        f"--build-name={version}", f"--build-number={build_number}",
        f"--dart-define=APP_ENV={args.channel}")
    app = ROOT / "build/macos/Build/Products/Release/Cloud.app"
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    expected = {
        "CFBundleIdentifier": "com.follow.clash",
        "CFBundleVersion": build_number, "CFBundleShortVersionString": version,
        "SUPublicEDKey": key, "SUFeedURL": f"{base_url}/{args.arch}/appcast.xml",
        "SURequireSignedFeed": True, "SUVerifyUpdateBeforeExtraction": True,
    }
    for field, value in expected.items():
        if info.get(field) != value:
            raise ValueError(f"Built app has unexpected {field}")
    if not (app / "Contents/Frameworks/Sparkle.framework/Sparkle").is_file():
        raise ValueError("Sparkle was not embedded")
    cpu = CPUS[args.arch]
    for binary in (info["CFBundleExecutable"], "FlClashCore"):
        archs = subprocess.check_output(["/usr/bin/lipo", "-archs", app / "Contents/MacOS" / binary],
                                        text=True).split()
        if cpu not in archs or (binary == "FlClashCore" and len(archs) != 1):
            raise ValueError(f"Wrong architecture for {binary}")
    return app


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin", required=True, type=Path, help="Official Sparkle 2.11 bin directory")
    parser.add_argument("--base-url", required=True)
    parser.add_argument("--arch", required=True, choices=list(CPUS))
    parser.add_argument("--channel", choices=["pre", "stable"], default="pre")
    parser.add_argument("--version", required=True)
    parser.add_argument("--dry-run", action="store_true", help="Show target only. No build or key access.")
    try:
        print(build(parser.parse_args()))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
