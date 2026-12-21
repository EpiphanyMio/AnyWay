"""Run without a token, a network connection, or a real git push."""
import hashlib
import os
from pathlib import Path
import re
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import release_packages as rp


class ReleaseTests(unittest.TestCase):
    head = "a"*40

    def test_all_shared_xcode_inputs_tracked(self):
        source = (ROOT / "ios/AnyWay.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        group = next(line for line in source.splitlines() if 'path = "../mac/Sources/AnyWay"' in line)
        refs = re.findall(r"\b[A-F0-9]{24}\b", group.split("children = (")[1])
        self.assertGreater(len(refs), 5)
        for ref in refs:
            entry = next(line for line in source.splitlines() if line.lstrip().startswith(ref+" "))
            path = re.search(r'path = "?([^";]+)"?;', entry)[1]
            name = "mac/Sources/AnyWay/" + path
            self.assertTrue((ROOT / name).is_file(), name)
            self.assertTrue(any(name == p or name.startswith(p + "/") for p in rp.INPUTS["ios"]), name)
        self.assertIn("windows/launcher.py", rp.INPUTS["windows"])
        if (ROOT / "mac/Sources/AnyWay/Resources/Localizations.json").is_file():
            self.assertIn("mac/Sources/AnyWay/Resources", rp.INPUTS["windows"])

    def test_checksum_and_reused_version(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp)
            files = rp.names_for("windows", "0.1.5")
            self.assertEqual(rp.package_names("windows", files), files)
            with self.assertRaises(ValueError):
                rp.package_names("windows", files+rp.names_for("windows", "0.1.6"))
            sums = ""
            for name in files[:-1]:
                content = name.encode()
                (path/name).write_bytes(content)
                sums += f"{hashlib.sha256(content).hexdigest()}  {name}\n"
            (path/files[-1]).write_text(sums, encoding="utf-8-sig")
            digests = rp.verify_packages(path, files)
            self.assertEqual(rp.verify_packages(path, files, digests), digests)
            with self.assertRaises(ValueError):
                rp.verify_packages(path, files, {**digests,files[0]:"a"*64})
            (path/files[-1]).write_text(sums+sums, encoding="utf-8")
            with self.assertRaises(ValueError):
                rp.verify_packages(path, files)
            (path/files[-1]).write_text(sums, encoding="utf-8")
            (path/files[0]).write_bytes(b"damaged")
            with self.assertRaises(ValueError):
                rp.verify_packages(path, files)

    def test_release_guard_rejects_tags_drafts_stale_main_and_wrong_repo(self):
        ref = self.head + "\trefs/heads/main"
        with patch.dict(os.environ, GITHUB_REPOSITORY=rp.REPOSITORY, GITHUB_REF="refs/heads/main"), \
             patch.object(rp, "run") as run, patch.object(rp, "releases") as releases:
            releases.return_value = []
            run.return_value = ref
            self.assertEqual(rp.ensure_fresh("v1.2.3", self.head), [])
            for output in ("", ref.replace(self.head, "b"*40), ref+"\n"+self.head+"\trefs/tags/v1.2.3"):
                run.return_value = output
                with self.assertRaises(SystemExit):
                    rp.ensure_fresh("v1.2.3", self.head)
            run.return_value = ref
            for draft in (True,False):
                releases.return_value = [{"tag_name":"v1.2.3", "draft":draft}]
                with self.assertRaises(SystemExit):
                    rp.ensure_fresh("v1.2.3", self.head)
            releases.return_value = []
            os.environ["GITHUB_REPOSITORY"] = "another/repository"
            with self.assertRaises(SystemExit):
                rp.ensure_fresh("v1.2.3", self.head)

    def test_build_recipe_keeps_platforms_independent(self):
        workflow = (ROOT/rp.WORKFLOW).read_text(encoding="utf-8")
        edited = workflow.replace("Test Windows application", "Test Windows build")
        with patch.object(rp, "run", return_value="") as run:
            self.assertFalse(rp.unchanged("windows", "old", "new", workflow, edited))
            for platform in ("mac","ios"):
                self.assertTrue(rp.unchanged(platform,"old","new",workflow, edited))
            run.return_value = "mac/Sources/AnyWay/Route.swift"
            self.assertFalse(rp.unchanged("ios","old","new",workflow, workflow))
        with self.assertRaises(ValueError):
            rp.build_recipe("", "ios")


if __name__ == "__main__":
    unittest.main()
