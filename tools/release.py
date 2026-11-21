#!/usr/bin/env python3
"""Cut a release of the pack, or check a published one.

    python3 tools/release.py VERSION --message MSG [--changelog FILE] [--dry-run]
    python3 tools/release.py VERSION --recut [--dry-run]
    python3 tools/release.py --check-published VERSION

A release, from a clean tree synced to a tagged apworld (`synced.json` has a
`tag` and no `prerelease`): sets `package_version` in manifest.json, commits,
tags `vVERSION`, builds `nfsu2-poptracker-VERSION.zip` from the tag
reproducibly (`git archive` of the tagged tree, mtime fixed to the commit's
author date, so a rebuild is byte-identical), then puts a new entry first in
versions.json (download URL from the tag and zip name, sha256, changelog) and
commits that after the tag: the entry needs the zip's sha256, and
versions.json does not ship. A version with a `-suffix` (`0.2-beta.1`) is a
beta: versions.json is left alone, so the update check does not offer it.
Every build refuses a zip that holds what `.gitattributes` keeps out, or no
manifest.json.

`VERSION --recut` re-cuts an unpublished release in place, from a clean tree
synced to a tagged apworld as a release is: the annotated tag moves onto HEAD
with its own message, the zip is rebuilt from it and the
versions.json entry takes the new sha256.

`--dry-run` builds the zip from the current HEAD's tree into the scratch
directory and prints what would change, committing nothing; it exits 1 when
the real run would refuse.
`--check-published` downloads the release asset of `vVERSION` and compares
its sha256 with the versions.json entry.

The zip is left in `dist/`; the maintainer pushes the commit and the tag and
uploads it as the GitHub release asset.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
PACK = TOOLS.parent
REPO_URL = "https://github.com/rdpeake/nfsu2-poptracker"
ZIP = "nfsu2-poptracker-{version}.zip"


def git(*args: str, capture: bool = True) -> str:
    out = subprocess.run(["git", "-C", str(PACK), *args], check=True,
                         capture_output=capture, text=True)
    return out.stdout.strip() if capture else ""


def download_url(version: str) -> str:
    return f"{REPO_URL}/releases/download/v{version}/{ZIP.format(version=version)}"


#: top-level paths a release zip never holds (`.gitattributes` export-ignore)
NOT_SHIPPED = {"tools", "tests", "data", "synced.json", "versions.json", ".gitattributes", ".gitignore"}


def build_zip(treeish: str, out: Path) -> str:
    """Archive `treeish`'s tree reproducibly; return the zip's sha256."""
    commit = git("rev-parse", f"{treeish}^{{commit}}")
    stamp = git("log", "-1", "--format=%at", commit)
    out.parent.mkdir(parents=True, exist_ok=True)
    git("archive", "--format=zip", f"--mtime=@{stamp}", f"{treeish}^{{tree}}", "-o", str(out))
    with zipfile.ZipFile(out) as archive:
        names = archive.namelist()
    leaked = sorted({name.split("/")[0] for name in names} & NOT_SHIPPED)
    if leaked or "manifest.json" not in names:
        raise SystemExit(f"! the zip of {treeish} is not the pack: {leaked or 'no manifest.json'}")
    return hashlib.sha256(out.read_bytes()).hexdigest()


def commit_versions(versions: dict, version: str) -> None:
    validate_versions(versions)
    write_json("versions.json", versions)
    git("commit", "-m", f"versions.json: {version}", "--", "versions.json", capture=False)


def validate_versions(doc: dict) -> None:
    import jsonschema
    schema = json.loads((TOOLS / "versions.schema.json").read_text(encoding="utf-8"))
    jsonschema.validate(doc, schema)


def read_json(name: str) -> dict:
    return json.loads((PACK / name).read_text(encoding="utf-8"))


def write_json(name: str, doc: dict) -> None:
    (PACK / name).write_text(json.dumps(doc, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def check_published(version: str) -> int:
    entry = next((v for v in read_json("versions.json")["versions"]
                  if v["package_version"] == version), None)
    if entry is None:
        print(f"! versions.json has no entry for {version}")
        return 1
    with urllib.request.urlopen(entry["download_url"]) as response:
        digest = hashlib.sha256(response.read()).hexdigest()
    if digest != entry["sha256"]:
        print(f"! the published {version} has sha256 {digest}, versions.json says {entry['sha256']}")
        return 1
    print(f"{version}: the published asset matches versions.json ({digest})")
    return 0


UNTAGGED_APWORLD = ("synced.json is not a tagged apworld release: sync to one first "
                    "(tools/sync_apworld.py)")


def synced_to_release(synced: dict) -> bool:
    """Whether synced.json records a tagged apworld release."""
    return bool(synced.get("tag")) and not synced.get("prerelease")


def release(version: str, message: str, changelog: list[str], dry_run: bool) -> int:
    beta = "-" in version
    problems = []
    if git("status", "--porcelain", "--untracked-files=no"):
        problems.append("the working tree has uncommitted changes")
    synced = read_json("synced.json")
    if not synced_to_release(synced):
        problems.append(UNTAGGED_APWORLD)
    if git("tag", "--list", f"v{version}"):
        problems.append(f"tag v{version} exists")
    if problems and not dry_run:
        for problem in problems:
            print(f"! {problem}")
        return 1

    manifest = read_json("manifest.json")
    versions = read_json("versions.json")
    print(f"release {version}{' (beta)' if beta else ''}: apworld {synced.get('tag')} "
          f"({synced.get('world_version')}), package_version "
          f"{manifest['package_version']} -> {version}")
    for problem in problems:
        print(f"  would refuse: {problem}")

    if dry_run:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / ZIP.format(version=version)
            digest = build_zip("HEAD", out)
            with zipfile.ZipFile(out) as archive:
                names = archive.namelist()
            print(f"  zip of HEAD's tree: {len(names)} entries, {out.stat().st_size} bytes, "
                  f"sha256 {digest}")
            print(f"  top level: {sorted({n.split('/')[0] for n in names})}")
            again = build_zip("HEAD", Path(tmp) / "again.zip")
            print(f"  rebuilt byte-identical: {again == digest}")
        if not beta:
            print(f"  versions.json would gain: {download_url(version)}")
        print("  dry run: nothing written")
        return 1 if problems else 0

    manifest["package_version"] = version
    write_json("manifest.json", manifest)
    paths = ["manifest.json"]
    git("commit", "-m", message, "--", *paths, capture=False)
    git("tag", "-a", f"v{version}", "-m", message, capture=False)
    dist = PACK / "dist" / ZIP.format(version=version)
    digest = build_zip(f"v{version}", dist)
    if not beta:
        versions["versions"].insert(0, {
            "package_version": version,
            "download_url": download_url(version),
            "sha256": digest,
            "changelog": changelog or [message],
        })
        commit_versions(versions, version)
    print(f"built {dist} (sha256 {digest}); push the commits and v{version}, "
          f"then upload the zip as the release asset")
    return 0


def recut(version: str, dry_run: bool) -> int:
    """Re-cut an unpublished release in place: move the annotated tag
    `vVERSION` onto HEAD with its own message, rebuild the zip from it and
    record the new sha256 in versions.json."""
    tag = f"v{version}"
    problems = []
    if git("status", "--porcelain", "--untracked-files=no"):
        problems.append("the working tree has uncommitted changes")
    tagged = git("tag", "--list", tag)
    if not tagged:
        problems.append(f"there is no tag {tag} to move")
    manifest = read_json("manifest.json")
    if manifest["package_version"] != version:
        problems.append(f"manifest.json is at {manifest['package_version']}, not {version}")
    versions = read_json("versions.json")
    entry = next((v for v in versions["versions"] if v["package_version"] == version), None)
    if entry is None and "-" not in version:
        problems.append(f"versions.json has no entry for {version}")
    if not synced_to_release(read_json("synced.json")):
        problems.append(UNTAGGED_APWORLD)
    message = git("tag", "--list", "--format=%(contents)", tag) if not problems else ""
    tagged_commit = git("rev-parse", "--short", tag + "^{commit}") if tagged else "-"
    print(f"re-cut {version}: {tag} {tagged_commit} -> {git('rev-parse', '--short', 'HEAD')}")
    for problem in problems:
        print(f"  would refuse: {problem}" if dry_run else f"! {problem}")
    if problems and not dry_run:
        return 1
    if dry_run:
        with tempfile.TemporaryDirectory() as tmp:
            digest = build_zip("HEAD", Path(tmp) / ZIP.format(version=version))
        print(f"  zip of HEAD's tree: sha256 {digest}")
        print("  dry run: nothing written")
        return 1 if problems else 0
    git("tag", "-f", "-a", tag, "-m", message.strip(), "HEAD", capture=False)
    dist = PACK / "dist" / ZIP.format(version=version)
    digest = build_zip(tag, dist)
    if entry is not None and entry["sha256"] != digest:
        entry["sha256"] = digest
        commit_versions(versions, version)
    print(f"built {dist} (sha256 {digest}); push the commits and {tag} (forced), "
          f"then upload the zip as the release asset")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Cut or check a pack release.",
                                     epilog="See tools/README.md, Releasing.")
    parser.add_argument("version", nargs="?", help="the package version to release")
    parser.add_argument("--message", help="the release commit and tag message")
    parser.add_argument("--changelog", type=Path,
                        help="a file of changelog lines for versions.json")
    parser.add_argument("--dry-run", action="store_true", help="build and report only")
    parser.add_argument("--check-published", metavar="VERSION",
                        help="compare the published asset with versions.json")
    parser.add_argument("--recut", action="store_true",
                        help="move an unpublished release's tag onto HEAD and rebuild it")
    args = parser.parse_args()
    if args.check_published:
        return check_published(args.check_published)
    if args.recut:
        if not args.version:
            parser.error("--recut needs VERSION")
        return recut(args.version, args.dry_run)
    if not args.version or not args.message:
        parser.error("a release needs VERSION and --message")
    changelog = []
    if args.changelog:
        changelog = [line.strip() for line in args.changelog.read_text(encoding="utf-8").splitlines()
                     if line.strip()]
    return release(args.version, args.message, changelog, args.dry_run)


if __name__ == "__main__":
    sys.exit(main())
