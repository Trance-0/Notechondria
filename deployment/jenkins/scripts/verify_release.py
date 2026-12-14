"""Verify the published tag, Jenkins result, backend source and Pages artifact."""
import hashlib
import json
import re
import sys
from pathlib import Path
from urllib.request import Request, urlopen

API = "https://api.github.com/repos/Trance-0/Notechondria"
HOME = Path("/home")


def source_hash():
    """Hash runtime inputs, excluding generated timestamps and host-specific metadata."""
    digest = hashlib.sha256()
    for name in ("notechondria", "sample", "frontend", "VERSION", "AGENTS.md"):
        root = HOME / name
        for file in sorted(root.rglob("*")) if root.is_dir() else [root]:
            if file.is_file():
                digest.update(str(file.relative_to(HOME)).encode() + b"\0")
                digest.update(hashlib.sha256(file.read_bytes()).digest())
    return digest.hexdigest()


def get(path):
    with urlopen(Request(API + path, headers={"User-Agent": "Notechondria-release"}), timeout=20) as response:
        return json.load(response)


def verify(tag, expected, source=None):
    if not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        raise ValueError("expected a stable version tag")
    release = get("/releases/tags/" + tag)
    if release["draft"] or release["prerelease"] or release["tag_name"] != tag or not release["published_at"]:
        raise ValueError("the requested release is not published and stable")
    commit = get("/commits/" + tag)["sha"]
    if not re.fullmatch(r"[a-f0-9]{40}", commit) or (expected and expected != commit):
        raise ValueError("the release tag does not point to this checkout")
    statuses = get(f"/commits/{commit}/status")["statuses"]
    check = next((s for s in statuses if s["context"] == "jenkins/notechondria"), None)
    if not check or check["state"] != "success":
        raise ValueError("no successful Jenkins verification for this commit")
    backend, pages = check["description"].split()
    if not all(re.fullmatch(r"[a-f0-9]{64}", value) for value in (backend, pages)):
        raise ValueError("invalid Jenkins checksums")
    if source and source != backend:
        raise ValueError("backend files differ from the Jenkins build")
    if not any(asset["name"] == f"notechondria-pages-{tag}.tar.gz" and
               asset.get("digest") == "sha256:" + pages for asset in release["assets"]):
        raise ValueError("site checksum differs from the artifact verified by Jenkins")
    return commit


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["--hash"]:
            print(source_hash())
        elif sys.argv[1:] == ["--stamp"]:
            # Some cloud builders omit the Git commit. Only stamp the tagged
            # SHA after matching the actual files to the tested image.
            path = HOME / "BUILD_COMMIT"
            version = (HOME / "VERSION").read_text().strip()
            sha = verify("v" + version, path.read_text().strip(), (HOME / "SOURCE_SHA256").read_text().strip())
            path.write_text(sha + "\n")
            print("Verified release", version, sha)
        else:
            print(verify(*sys.argv[1:]))
    except (ValueError, OSError, KeyError, TypeError) as exc:
        sys.exit(f"Deployment blocked: Jenkins.Release/verify — {exc}")
