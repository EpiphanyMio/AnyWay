"""Carry forward verified release packages whose build inputs are unchanged."""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


PRODUCT = "AnyWay"
REPOSITORY = f"EpiphanyMio/{PRODUCT}"
PACKAGES = {
    "mac": ("macOS-arm64.pkg", "macOS-Android.apk", "macOS-SHA256SUMS.txt"),
    "windows": ("Windows-Setup.exe", "Windows-Android.apk", "Windows-SHA256SUMS.txt"),
    "ios": ("iOS-unsigned.ipa", "iOS-SHA256SUMS.txt"),
}
INPUTS = {
    "mac": (
        "LICENSE", "THIRD_PARTY.md", "licenses", "mac/Sources", "mac/Resources", "mac/Package.swift", "mac/Package.resolved", "mac/scripts",
        "mac/android", ":(exclude)mac/android/README.md", "assets/app-icon-macos.png",
        "scripts/build_icns.py",
    ),
    "windows": (
        "LICENSE", "THIRD_PARTY.md", "licenses", "mac/Sources/AnyWay/Resources", "windows/anyway", "windows/android-companion", "windows/scripts", "windows/packaging",
        "windows/AnyWay.spec", "windows/launcher.py", "windows/requirements.txt",
        "windows/requirements-build.txt", "assets/app-icon.png", "assets/app-icon.ico",
    ),
    # The iOS Xcode project also compiles these files from the Mac source group.
    "ios": (
        "LICENSE", "THIRD_PARTY.md", "mac/Sources/AnyWay/Resources", "ios",
        *(f"mac/Sources/AnyWay/{name}.swift" for name in (
            "LiveRoute", "LocalPreferences", "MotionProfile", "PlaceSearchController",
            "ReleaseNotes", "Route", "RouteConfiguration", "TrackTemplate", "UpdateChecker", "LocalTransfer", "Language", "GPXImportView", "GPX",
        )),
    ),
}
WORKFLOW = ".github/workflows/release.yml"
MANIFEST = f"{PRODUCT}-builds.json"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
DOWNLOADS = Path("release-assets")


def run(*args: str) -> str:
    return subprocess.check_output(args, text=True).strip()


def names_for(platform: str, version: str) -> tuple[str, ...]:
    return tuple(f"{PRODUCT}-{version}-{suffix}" for suffix in PACKAGES[platform])


def package_names(platform: str, available) -> tuple[str, ...]:
    pattern = re.compile(rf"{re.escape(PRODUCT)}-({VERSION})-{re.escape(PACKAGES[platform][0])}")
    versions = [match[1] for name in available if (match := pattern.fullmatch(name))]
    if len(versions) != 1:
        raise ValueError(f"Expected one {platform} installer, found {len(versions)}")
    return names_for(platform, versions[0])


def verify_packages(directory, names, expected=None) -> dict[str, str]:
    digests = {}
    for name in names:
        digest = hashlib.sha256()
        with (directory / name).open("rb") as file:
            for chunk in iter(lambda: file.read(1024 * 1024), b""):
                digest.update(chunk)
        digests[name] = digest.hexdigest()
    listed = {}
    for line in (directory / names[-1]).read_text(encoding="utf-8-sig").splitlines():
        digest, name = line.split(maxsplit=1)
        name = name.removeprefix("*")
        if name in listed or not re.fullmatch(r"[a-fA-F0-9]{64}", digest):
            raise ValueError("Duplicate or invalid package checksum")
        listed[name] = digest.lower()
    if listed != {name: digests[name] for name in names[:-1]}:
        raise ValueError("SHA-256 checksum mismatch")
    if expected is not None and any(expected.get(name) != digest for name, digest in digests.items()):
        raise ValueError("Package does not match the release manifest")
    return digests


def build_recipe(workflow: str, platform: str) -> str:
    jobs = re.split(r"(?m)^  ([a-z][a-z0-9_-]*):[ \t]*$", workflow)
    job = dict(zip(jobs[1::2], jobs[2::2])).get(platform, "")
    recipe = job.partition("    runs-on:")[2].strip()
    if not recipe:
        raise ValueError(f"Missing build steps for {platform}")
    return recipe


def unchanged(platform: str, base: str, head: str, old_workflow: str, new_workflow: str) -> bool:
    # VERSION and release notes describe the release. Neither makes existing binaries stale.
    if build_recipe(old_workflow, platform) != build_recipe(new_workflow, platform):
        return False
    changes = run("git", "diff", "--name-only", base, head, "--", *INPUTS[platform])
    return not changes


def download(tag: str, directory: Path, names) -> None:
    patterns = [argument for name in names for argument in ("--pattern", name)]
    run("gh", "release", "download", tag, "--dir", str(directory), *patterns)


def release_info(tag: str) -> dict:
    return json.loads(run("gh", "api", f"repos/{{owner}}/{{repo}}/releases/tags/{tag}"))


def releases() -> list[dict]:
    pages = json.loads(run("gh", "api", "--paginate", "--slurp", "repos/{owner}/{repo}/releases?per_page=100"))
    return [release for page in pages for release in page]


def ancestor(commit: str, head: str) -> bool:
    return subprocess.run(
        ["git", "merge-base", "--is-ancestor", commit, head], check=False,
    ).returncode == 0


def reuse(tag: str, head: str, target_tag: str) -> set[str]:
    release = release_info(tag)
    remote_names = {asset["name"] for asset in release["assets"] if asset["state"] == "uploaded"}
    base = run("git", "rev-parse", f"refs/tags/{tag}^{{commit}}")
    if tag == target_tag:
        raise SystemExit(f"Cannot replace {tag}")

    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        if MANIFEST not in remote_names:
            raise ValueError("Missing build manifest")
        download(tag, directory, (MANIFEST,))
        manifest = json.loads((directory / MANIFEST).read_text(encoding="utf-8"))
        if manifest["commit"] != base or not isinstance(manifest["sha256"], dict):
            raise ValueError("Release manifest does not match the tagged revision")
        expected = manifest["sha256"]
        if not ancestor(base, head):
            raise ValueError(f"{tag} was not built from an ancestor of {head}")

        old_workflow = run("git", "show", f"{base}:{WORKFLOW}")
        new_workflow = Path(WORKFLOW).read_text(encoding="utf-8")
        reused = set()
        for platform in PACKAGES:
            if not unchanged(platform, base, head, old_workflow, new_workflow):
                continue
            try:
                names = package_names(platform, expected)
                if not remote_names.issuperset(names):
                    raise ValueError("A package or checksum is missing")
                download(tag, directory, names)
                verify_packages(directory, names, expected)
            except (OSError, ValueError, subprocess.CalledProcessError) as error:
                print(f"Build {platform}: cannot reuse {tag}: {error}")
                continue
            DOWNLOADS.mkdir(exist_ok=True)
            for name in names:
                shutil.move(directory / name, DOWNLOADS / name)
            reused.add(platform)
            print(f"Reuse {platform} packages from {tag}: {names[0]}")
        return reused


def ensure_fresh(tag: str, head: str) -> list[dict]:
    """Publishing may only create a new tag from the reviewed tip of main."""
    if not re.fullmatch(rf"v{VERSION}", tag) or not re.fullmatch(r"[a-f0-9]{40}", head):
        raise SystemExit("Invalid release version or commit")
    if os.getenv("GITHUB_REPOSITORY") != REPOSITORY or os.getenv("GITHUB_REF") != "refs/heads/main":
        raise SystemExit(f"Run this workflow on {REPOSITORY} main")
    refs = run("git", "ls-remote", "--refs", "origin", "refs/heads/main", f"refs/tags/{tag}")
    if refs.split() != [head, "refs/heads/main"]:
        raise SystemExit(f"Tag {tag} already exists or main has advanced")
    existing = releases()
    if any(item["tag_name"] == tag for item in existing):
        raise SystemExit(f"Release or draft {tag} already exists")
    return existing


def plan(tag: str, head: str) -> None:
    existing = ensure_fresh(tag, head)
    tags = [
        release["tag_name"] for release in existing
        if not release["draft"] and not release["prerelease"]
        and re.fullmatch(rf"v{VERSION}", release["tag_name"])
    ]
    reused = set()
    if tags:
        base = max(tags, key=tag_version)
        if tag_version(base) > tag_version(tag):
            raise SystemExit(f"{tag} is older than the published release {base}")
        try:
            reused = reuse(base, head, tag)
        except (OSError, ValueError, TypeError, KeyError, subprocess.CalledProcessError) as error:
            print(f"Build all platforms: cannot reuse {base}: {error}")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        for platform in PACKAGES:
            print(f"build_{platform}={str(platform not in reused).lower()}", file=output)
        print(f"has_reused={str(bool(reused)).lower()}", file=output)


def tag_version(tag: str) -> tuple[int, ...]:
    return tuple(map(int, tag[1:].split(".")))


def publish(tag: str, head: str) -> None:
    digests = {}
    names = {file.name for file in DOWNLOADS.iterdir() if file.is_file()}
    for platform in PACKAGES:
        selected = package_names(platform, names)
        digests.update(verify_packages(DOWNLOADS, selected))
    if names != digests.keys():
        raise ValueError(f"Unexpected release files: {sorted(names - digests.keys())}")

    manifest = DOWNLOADS / MANIFEST
    manifest.write_text(json.dumps({"commit": head, "sha256": digests}, indent=2) + "\n", encoding="utf-8")
    files = [str(DOWNLOADS / name) for name in digests]
    ensure_fresh(tag, head)
    # A normal tag push cannot move an existing tag to a different commit.
    run("git", "push", "origin", f"{head}:refs/tags/{tag}")
    run("gh", "release", "create", tag, *files, str(manifest), "--verify-tag",
        "--target", head, "--title", f"{PRODUCT} {tag[1:]}", "--notes-file", "windows/RELEASE-NOTES.md")


if __name__ == "__main__":
    version = Path("VERSION").read_text(encoding="utf-8").strip()
    head = run("git", "rev-parse", "HEAD")
    {"plan": plan, "publish": publish}[sys.argv[1]](f"v{version}", head)
