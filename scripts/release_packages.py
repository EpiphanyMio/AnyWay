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


PACKAGES = {
    "mac": ("macOS-arm64.pkg", "macOS-Android.apk", "macOS-SHA256SUMS.txt"),
    "windows": ("Windows-Setup.exe", "Windows-Android.apk", "Windows-SHA256SUMS.txt"),
    "ios": ("iOS-unsigned.ipa", "iOS-SHA256SUMS.txt"),
}
INPUTS = {
    "mac": (
        "mac/Sources", "mac/Resources", "mac/Package.swift", "mac/Package.resolved", "mac/scripts",
        "mac/android", ":(exclude)mac/android/README.md", "assets/app-icon-macos.png",
        "scripts/build_icns.py",
    ),
    "windows": (
        "mac/Sources/AnyWay/Resources", "windows/anyway", "windows/android-companion", "windows/scripts", "windows/packaging",
        "windows/AnyWay.spec", "windows/launcher.py", "windows/requirements.txt",
        "windows/requirements-build.txt", "assets/app-icon.png", "assets/app-icon.ico",
    ),
    # The iOS Xcode project also compiles these files from the Mac source group.
    "ios": (
        "mac/Sources/AnyWay/Resources", "ios",
        *(f"mac/Sources/AnyWay/{name}.swift" for name in (
            "LiveRoute", "LocalPreferences", "MotionProfile", "PlaceSearchController",
            "ReleaseNotes", "Route", "RouteConfiguration", "TrackTemplate", "UpdateChecker", "LocalTransfer", "Language", "GPXImportView", "GPX",
        )),
    ),
}
WORKFLOW = ".github/workflows/release.yml"
MANIFEST = "AnyWay-builds.json"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
DOWNLOADS = Path("release-assets")


def run(*args: str) -> str:
    return subprocess.check_output(args, text=True).strip()


def names_for(platform: str, version: str) -> tuple[str, ...]:
    return tuple(f"AnyWay-{version}-{suffix}" for suffix in PACKAGES[platform])


def package_names(platform: str, available) -> tuple[str, ...]:
    pattern = re.compile(rf"AnyWay-({VERSION})-{re.escape(PACKAGES[platform][0])}")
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
        listed[name.removeprefix("*")] = digest.lower()
    if listed != {name: digests[name] for name in names[:-1]}:
        raise ValueError("SHA-256 checksum mismatch")
    if expected is not None and any(expected.get(name) != digest for name, digest in digests.items()):
        raise ValueError("Package does not match the release manifest")
    return digests


def build_recipe(workflow: str, platform: str) -> str:
    jobs = re.split(r"(?m)^  ([a-z][a-z0-9_-]*):[ \t]*$", workflow)
    job = dict(zip(jobs[1::2], jobs[2::2])).get(platform, "")
    return job.partition("    runs-on:")[2].strip()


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
    if tag == target_tag and not ancestor(base, head):
        raise SystemExit(f"Release {tag} already points to a newer or unrelated commit")

    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        expected = None
        if MANIFEST in remote_names:
            download(tag, directory, (MANIFEST,))
            manifest = json.loads((directory / MANIFEST).read_text(encoding="utf-8"))
            base, expected = manifest["commit"], manifest["sha256"]
            if not re.fullmatch(r"[0-9a-f]{40}", base) or not isinstance(expected, dict):
                raise ValueError("Invalid release build manifest")
            if tag == target_tag and not ancestor(base, head):
                raise SystemExit(f"Release {tag} already contains packages from a newer or unrelated commit")
        if not ancestor(base, head):
            raise ValueError(f"{tag} was not built from an ancestor of {head}")

        old_workflow = run("git", "show", f"{base}:{WORKFLOW}")
        new_workflow = Path(WORKFLOW).read_text(encoding="utf-8")
        reused = set()
        for platform in PACKAGES:
            if not unchanged(platform, base, head, old_workflow, new_workflow):
                continue
            try:
                names = (package_names(platform, expected) if expected is not None
                         else names_for(platform, tag[1:]))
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


def plan(tag: str, head: str) -> None:
    tags = [
        release["tag_name"] for release in releases()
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
    if tag == "v0.3.1" and not {"mac", "windows"} <= reused:
        raise SystemExit("0.3.1 requires verified desktop and Android packages from 0.3.0")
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
        if tag == "v0.3.1" and platform != "ios" and selected != names_for(platform, "0.3.0"):
            raise ValueError("0.3.1 must retain the original 0.3.0 desktop packages")
        digests.update(verify_packages(DOWNLOADS, selected))
    if names != digests.keys():
        raise ValueError(f"Unexpected release files: {sorted(names - digests.keys())}")

    manifest = DOWNLOADS / MANIFEST
    manifest.write_text(json.dumps({"commit": head, "sha256": digests}, indent=2) + "\n", encoding="utf-8")
    files = [str(DOWNLOADS / name) for name in digests]
    notes = ("--title", f"AnyWay {tag[1:]}", "--notes-file", "windows/RELEASE-NOTES.md")
    tag_ref = f"refs/tags/{tag}"
    existing_tag = subprocess.run(["git", "rev-parse", "--verify", "--quiet", tag_ref],
                                  capture_output=True, text=True, check=False).stdout.strip()
    if existing_tag and not ancestor(f"{tag_ref}^{{commit}}", head):
        raise SystemExit(f"Refusing to move {tag} back to {head}")
    release = next((release for release in releases() if release["tag_name"] == tag), None)
    if release is None:
        run("gh", "release", "create", tag, *files, str(manifest), "--target", head, *notes)
    else:
        update_release(tag, head, release, digests, manifest, notes)
    if existing_tag and run("git", "rev-parse", f"{tag_ref}^{{commit}}") != head:
        run("git", "push", f"--force-with-lease={tag_ref}:{existing_tag}", "origin", f"{head}:{tag_ref}")


def update_release(tag: str, head: str, release, digests, manifest, notes) -> None:
    previous = {asset["name"]: asset for asset in release["assets"]}
    # Record the intended bytes before replacing public assets so a partial upload is
    # detected on the next run even if the tag still points to the previous commit.
    run("gh", "release", "upload", tag, str(manifest), "--clobber")
    changed = [
        str(DOWNLOADS / name) for name, digest in digests.items()
        if previous.get(name, {}).get("digest") != f"sha256:{digest}"
    ]
    if changed:
        run("gh", "release", "upload", tag, *changed, "--clobber")
    suffixes = tuple(suffix for package in PACKAGES.values() for suffix in package)
    for name in previous.keys() - digests.keys():
        if any(re.fullmatch(rf"AnyWay-{VERSION}-{re.escape(suffix)}", name) for suffix in suffixes):
            run("gh", "release", "delete-asset", tag, name, "--yes")
    finish_draft = ("--draft=false",) if (
        release["draft"] and release["author"]["login"] == "github-actions[bot]"
    ) else ()
    run("gh", "release", "edit", tag, "--target", head, *finish_draft, *notes)


if __name__ == "__main__":
    version = Path("VERSION").read_text(encoding="utf-8").strip()
    head = run("git", "rev-parse", "HEAD")
    {"plan": plan, "publish": publish}[sys.argv[1]](f"v{version}", head)
