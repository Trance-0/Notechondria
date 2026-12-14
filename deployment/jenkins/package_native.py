"""Build native distribution files from a Jenkins-verified checkout."""
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
target = sys.argv[1]
version = (root / "VERSION").read_text().strip()
major, minor, patch = map(int, version.split("."))
number = major * 1_000_000 + minor * 1000 + patch
if f"v{version}" != os.environ.get("GITHUB_REF_NAME", f"v{version}"):
    sys.exit("Packaging blocked: Jenkins.Release/version — tag differs from VERSION")
dist = root / "dist"
dist.mkdir(exist_ok=True)


def flutter(directory, *args):
    subprocess.run([shutil.which("flutter"), *args], cwd=directory, check=True)


def scaffold(app, title):
    """Keep generated platform files out of source and leave the app code intact."""
    if (app / target).exists():
        return
    with tempfile.TemporaryDirectory() as tmp:
        flutter(tmp, "create", "--no-pub", "--org", "com.trance0.notechondria",
                f"--platforms={target}", app.name)
        shutil.copytree(Path(tmp, app.name, target), app / target)
    if target == "android":
        manifest = app / "android/app/src/main/AndroidManifest.xml"
        xml = manifest.read_text().replace(
            "<application", '<uses-permission android:name="android.permission.INTERNET"/>\n    <application', 1
        ).replace(f'android:label="{app.name}"', f'android:label="{title}"')
        manifest.write_text(xml)
    elif target == "macos":
        entitlements = app / "macos/Runner/Release.entitlements"
        data = plistlib.loads(entitlements.read_bytes())
        for name in ("network.client", "files.user-selected.read-write"):
            data["com.apple.security." + name] = True
        entitlements.write_bytes(plistlib.dumps(data))
    elif target == "ios":
        info = app / "ios/Runner/Info.plist"
        data = plistlib.loads(info.read_bytes())
        data["CFBundleDisplayName"] = title
        info.write_bytes(plistlib.dumps(data))
    elif target == "linux":
        source = app / "linux/runner/my_application.cc"
        source.write_text(source.read_text().replace(f'"{app.name}"', f'"{title}"'))


def package(app):
    output = app / "build"
    name = dist / f"{app.name}-v{version}-{target}"
    if target == "android":
        # The generated runner uses a development key. Never label this as a store-signed APK.
        shutil.copyfile(output / "app/outputs/flutter-apk/app-release.apk", f"{name}-dev-key.apk")
    elif target == "windows":
        shutil.make_archive(f"{name}-x64", "zip", output / "windows/x64/runner/Release")
    elif target == "linux":
        shutil.make_archive(f"{name}-x64", "gztar", output / "linux/x64/release/bundle")
    else:
        folder = output / ("ios/iphoneos" if target == "ios" else "macos/Build/Products/Release")
        bundle, = folder.glob("*.app")
        suffix = "-unsigned" if target == "ios" else ""
        subprocess.run(["ditto", "-c", "-k", "--keepParent", bundle, f"{name}{suffix}.zip"], check=True)


shared = root / "frontend/notechondria_shared"
flutter(shared, "pub", "get", "--enforce-lockfile")
flutter(shared, "gen-l10n")
for key, label in (("editor", "Editor"), ("planner", "Library"), ("portal", "Portal")):
    directory = root / f"frontend/{key}_app"
    scaffold(directory, f"Notechondria {label}")
    flutter(directory, "pub", "get", "--enforce-lockfile")
    flutter(directory, "build", "apk" if target == "android" else target,
            "--release", "--no-pub", "--no-tree-shake-icons",
            f"--build-name={version}", f"--build-number={number}",
            f"--dart-define=APP_VERSION={version}", *(["--no-codesign"] if target == "ios" else []))
    package(directory)
