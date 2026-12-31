#!/usr/bin/env python3
"""在临时仓库里验证流程，不读取维护者的私有版本文件，也不构建 App。"""
import hashlib
import plistlib
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class WorkflowTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name).resolve() / "test repo"
        self.repo.mkdir()
        self.command("git", "init", "-q")
        self.scripts = self.repo / "scripts"
        self.scripts.mkdir()
        for name in ("yilan", "test-summary.sh", "check-release-notes.sh"):
            shutil.copy(ROOT / "scripts" / name, self.scripts)
        shutil.copy(ROOT / ".gitignore", self.repo)
        self.notes = self.repo / "docs/release-notes/1.2.0.md"
        self.notes.parent.mkdir(parents=True)
        self.template = (ROOT / "docs/release-notes-template.md").read_text()
        self.notes.write_text(self.template)

    def command(self, *args, code=0):
        result = subprocess.run(args, cwd=self.repo, capture_output=True, text=True)
        self.assertEqual(code, result.returncode, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def cli(self, *args, code=0):
        return self.command("scripts/yilan", *args, code=code)

    def commit(self, *paths):
        self.command("git", "add", "--", *paths)
        self.command("git", "-c", "user.name=Tester", "-c", "user.email=test@example.org",
                     "-c", "commit.gpgsign=false", "commit", "-qm", "测试样例")
        return self.command("git", "rev-parse", "HEAD").strip()

    def test_start_and_resume(self):
        self.cli("start", "1.2.0")
        sheet = self.repo / "changes/v1.2/status.md"
        self.assertIn("发布授权 1.2.0", sheet.read_text())
        sheet.write_text("负责人仅确认了需求")
        self.cli("start", "v1.2", code=1)
        self.assertIn("负责人仅确认了需求", self.cli("status", "v1.2"))
        self.command("git", "symbolic-ref", "HEAD", "refs/heads/v1.1")
        self.assertIn("核对代码基线", self.cli("status", "v1.2"))
        self.assertNotIn("changes/", self.command("git", "status", "--short"))
        self.cli("start", "v1.2.1")
        self.assertTrue((self.repo / "changes/v1.2.1/status.md").exists())

    def test_guard_archives_and_private_files(self):
        base = self.repo / "changes"
        base.mkdir()
        (base / "README.md").write_text("| v1.2 | 归档 | 已发布 |\n")
        self.cli("start", "1.2", code=1)
        self.cli("start", "../1.2", code=1)
        (self.repo / ".gitignore").unlink()
        self.cli("start", "1.3", code=1)
        self.assertEqual(list(base.iterdir()), [base / "README.md"])

    def test_worktree_reads_main_materials(self):
        self.cli("start", "1.2")
        self.commit("scripts/yilan", ".gitignore")
        self.command("git", "tag", "v1.3.0")
        self.cli("start", "1.3", code=1)
        self.command("git", "worktree", "add", "--detach", "../other", "HEAD")
        self.assertIn("发布授权 1.2.0", self.command("../other/scripts/yilan", "status"))
        self.command("../other/scripts/yilan", "start", "1.4", code=1)

    def test_checklist_does_not_reuse_old_results(self):
        self.cli("start", "1.2")
        prd = self.repo / "changes/v1.2/prd.md"
        prd.write_text("# 验收\n- [x] AA1 过去通过\n- [ ] AA2 a|b\n")
        table = self.cli("checklist", "1.2")
        self.assertEqual(table.count("| 未测 |"), 2)
        self.assertIn(r"a\|b", table)
        self.assertIn("- [x]", prd.read_text())

    def test_draft_and_legacy_entry(self):
        self.command("scripts/check-release-notes.sh", "1.2.0", "--draft")
        self.cli("notes", "1.2.0", code=1)
        self.notes.write_text(self.template.replace("<发布脚本输出的值>", "abc"))
        self.cli("notes", "1.2.0", "--draft", code=1)

    def test_bad_sections_and_misaligned_groups(self):
        for before, after in [("## 中文", "## 中文\n## 中文"), ("### New", "### Fixed"),
                              ("### Improved", ""), ("### 修复", "### 修复\n![截图](foo)")]:
            with self.subTest(before=before):
                self.notes.write_text(self.template.replace(before, after))
                self.cli("notes", "1.2.0", "--draft", code=1)

    def artifact_fixture(self):
        package = self.repo / "dist/Yilan-1.2.0.zip"
        package.parent.mkdir()
        with zipfile.ZipFile(package, "w") as z:
            info = {"CFBundleIdentifier": "com.yilan.viewer", "CFBundleVersion": "7",
                    "CFBundleShortVersionString": "1.2.0"}
            z.writestr("Yilan.app/Contents/Info.plist", plistlib.dumps(info))
            z.writestr("Yilan.app/Contents/MacOS/Yilan", b"fixture")
        digest = hashlib.sha256(package.read_bytes()).hexdigest()
        self.notes.write_text(self.template.replace("<发布脚本输出的值>", digest))
        project = self.repo / "app/Yilan.xcodeproj/project.pbxproj"
        project.parent.mkdir(parents=True)
        (self.repo / "app/project.yml").write_text('MARKETING_VERSION: "1.2.0"\nCURRENT_PROJECT_VERSION: "7"')
        project.write_text("MARKETING_VERSION = 1.2.0;\nCURRENT_PROJECT_VERSION = 7;")
        return package, digest, project

    def test_verify_artifact(self):
        package, digest, project = self.artifact_fixture()
        self.assertIn(digest, self.cli("verify", "1.2.0"))
        commit = self.commit("app")
        self.commit("docs")
        self.cli("verify", "1.2.0", "--tested", commit, digest)
        self.cli("verify", "1.2.0", "--tested", commit, "0"*64, code=1)
        (self.repo / "app/new.swift").write_text("// 新代码")
        self.cli("verify", "1.2.0", "--tested", commit, digest, code=1)
        self.commit("app")
        self.cli("verify", "1.2.0", "--tested", commit, digest, code=1)
        project.write_text(project.read_text() + "\nCURRENT_PROJECT_VERSION = 8;")
        self.assertIn("CURRENT_PROJECT_VERSION", self.cli("verify", "1.2.0", code=1))
        package.write_bytes(b"new")
        self.assertIn("SHA-256", self.cli("verify", "1.2.0", code=1))

    def test_dual_notes(self):
        draft = self.template.replace("**SHA-256**", "**ZIP SHA-256**") + "\n**DMG SHA-256**: `<发布脚本输出的值>`\n"
        self.notes.write_text(draft)
        self.cli("notes", "1.2", "--draft")
        self.cli("notes", "1.2", code=1)
        for invalid in (draft.replace("DMG SHA", "ZIP SHA"), draft.replace("ZIP SHA", "SHA"),
                        draft.replace("<发布脚本输出的值>", "123", 1), draft + "**SHA-256**: `abc`\n"):
            self.notes.write_text(invalid)
            self.cli("notes", "1.2", "--draft", code=1)

    def test_dual_verify_and_tested_inputs(self):
        package, digest, _ = self.artifact_fixture()
        image = package.with_suffix(".dmg")
        image.write_bytes(b"fixture")
        image_sha = hashlib.sha256(image.read_bytes()).hexdigest()
        self.assertIn("DMG", self.cli("verify", "1.2", code=1))
        # 模拟系统挂载校验，只验证命令入口与实测记录。实际挂载另见 test-release-package.py。
        helper = self.scripts / "release_package.py"
        helper.write_text("import hashlib\ndef digest(p): return hashlib.sha256(p.read_bytes()).hexdigest()\n"
                          "def verify_dmg(image, app):\n"
                          "    if image.read_bytes() != (app / 'Contents/MacOS/Yilan').read_bytes():\n"
                          "        raise ValueError('应用不一致')\n")
        notes = self.notes.read_text().replace("**SHA-256**", "**ZIP SHA-256**") + f"\n**DMG SHA-256**: `{image_sha}`\n"
        self.notes.write_text(notes)
        commit = self.commit("app", "scripts/release_package.py")
        self.assertIn(image_sha, self.cli("verify", "1.2"))
        tested = ("verify", "1.2", "--tested", commit, digest)
        self.cli(*tested, code=1)
        self.cli(*tested, "--tested-dmg", "0" * 64, code=1)
        self.cli("verify", "1.2", "--tested-dmg", image_sha, code=1)
        self.cli(*tested, "--tested-dmg", image_sha)
        helper.write_text(helper.read_text() + "# 打包脚本已修改\n")
        self.assertIn("打包脚本", self.cli(*tested, "--tested-dmg", image_sha, code=1))
        image.write_bytes(b"changed")
        self.assertIn("DMG 的 SHA-256", self.cli("verify", "1.2", code=1))
        self.notes.write_text(notes.replace(image_sha, hashlib.sha256(image.read_bytes()).hexdigest()))
        self.assertIn("应用不一致", self.cli("verify", "1.2", code=1))
        image.unlink()
        self.cli("verify", "1.2", code=1)

    def run_fixture(self, content, code):
        runner = self.scripts / "run-tests.sh"
        runner.write_text("#!/bin/sh\n" + content + "\n")
        runner.chmod(0o755)
        output = self.cli("test", "-only-testing:YilanTests/Foo", code=code)
        log = Path(output.splitlines()[0].split()[-1])
        self.addCleanup(log.unlink)
        self.assertIn("-only-testing:YilanTests/Foo", log.read_text())
        return output

    def test_failure_propagates(self):
        output = self.run_fixture('echo "test: error: $1"\nexit 65', 65)
        self.assertIn("test: error: -only-testing:YilanTests/Foo", output)

    def test_empty_filter_fails(self):
        self.run_fixture('echo "✔ Test run with 0 tests passed after 0.01 seconds."', 1)
        self.run_fixture('echo "✔ Test run with 1 test in 1 suite passed after 0.1 seconds."', 0)

    def test_restarted_host_is_not_a_clean_pass(self):
        self.run_fixture('echo "Restarting after unexpected exit, crash, or test timeout"\n'
                         'echo "✔ Test run with 1 test in 1 suite passed after 1 second."', 1)


if __name__ == "__main__":
    unittest.main()
