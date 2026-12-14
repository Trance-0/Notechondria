"""Stage an exact, committed Git snapshot for Jenkins. Never copy the working directory."""
import hashlib
import subprocess
import sys
from pathlib import Path

source, target = (Path(arg).resolve() for arg in sys.argv[1:3])
if source == target or source in target.parents or target in source.parents:
    raise SystemExit("Snapshot refused: Jenkins.Source/copy — source and destination overlap")
target.mkdir(parents=True, exist_ok=True)


def git(*args):
    return subprocess.check_output(["git", "-C", str(source), *args]).decode().strip()


sha = git("rev-parse", "--verify", "HEAD^{commit}")
for path in git("ls-tree", "-r", "--name-only", "-z", sha).split("\0"):
    if path != "sample.env" and (path.endswith((".env", ".pem", ".p12", ".key"))
            or Path(path).name.startswith(".env") or path.startswith(("logs/", "artifacts/"))):
        raise SystemExit("Snapshot refused: Jenkins.Source/copy — unexpected private path in commit")
archive = target / "source.tar.gz"
git("archive", "--format=tar.gz", "-o", str(archive), sha)
digest = hashlib.sha256(archive.read_bytes()).hexdigest()
(target / "SHA256SUMS").write_text(f"{digest}  source.tar.gz\n", encoding="ascii", newline="\n")
print(f"Prepared {sha} in {target}")
