#!/usr/bin/env python3
"""在 macOS 临时目录验证双包，不读写仓库 dist，不构建或运行一览。"""
import hashlib
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True
import release_package as packaging


@unittest.skipUnless(sys.platform == "darwin", "需要 macOS 的签名与磁盘镜像工具")
class PackageTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(suffix=".noindex")
        self.addCleanup(scratch.cleanup)
        root = self.root = Path(scratch.name).resolve()
        self.dist = root / "发布 目录"
        self.dist.mkdir()
        self.archive = self.dist / "Yilan-1.2.3.zip"
        self.image = self.archive.with_suffix(".dmg")
        self.archive.write_bytes(b"old zip")
        self.image.write_bytes(b"old dmg")
        self.app = root / "Yilan.app"
        contents = self.app / "Contents"
        (contents / "MacOS").mkdir(parents=True)
        (contents / "Resources").mkdir()
        self.resource = contents / "Resources/示例.txt"
        self.resource.write_text("资源")
        (contents / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "com.yilan.viewer", "CFBundleVersion": "1",
            "CFBundleShortVersionString": "1.2.3", "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "Yilan",
        }))
        subprocess.run(["clang", "-x", "c", "-", "-o", contents / "MacOS/Yilan"],
                       input=b"int main(void) { return 0; }", check=True)
        self.sign()

    def sign(self):
        subprocess.run(["codesign", "--force", "-s", "-", self.app], check=True, capture_output=True)

    def build(self, **env):
        return subprocess.run([sys.executable, packaging.__file__, self.app, self.dist, "1.2.3"],
                              text=True, capture_output=True, env={**os.environ, **env})

    def assert_previous(self):
        self.assertEqual(set(self.dist.iterdir()), {self.archive, self.image})
        self.assertEqual(self.archive.read_bytes(), b"old zip")
        self.assertEqual(self.image.read_bytes(), b"old dmg")

    def test_real_disk_image_and_mismatch(self):
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(set(self.dist.iterdir()), {self.archive, self.image})
        for path in (self.archive, self.image):
            self.assertIn(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path}", result.stdout)
        with zipfile.ZipFile(self.archive) as archive:
            self.assertEqual({name.split("/")[0] for name in archive.namelist()}, {"Yilan.app"})
        # ditto 输出未必标出文件名的 UTF-8 标志，按 macOS 实际解压结果核对中文路径。
        unpacked = self.root / "解压"
        subprocess.run(["ditto", "-x", "-k", self.archive, unpacked], check=True)
        self.assertEqual((unpacked / self.resource.relative_to(self.root)).read_bytes(), self.resource.read_bytes())
        # 另一个有效签名、相同版本的应用，内容不同也必须失败，并且必须卸载。
        self.resource.write_text("第二版")
        self.sign()
        with self.assertRaisesRegex(ValueError, "不一致"):
            packaging.verify_dmg(self.image, self.app)
        mounts = plistlib.loads(subprocess.check_output(["hdiutil", "info", "-plist"]))["images"]
        self.assertNotIn(str(self.image), [entry["image-path"] for entry in mounts])

    def test_create_failure_does_not_report_stale_packages(self):
        fake = self.root / "hdiutil"
        fake.write_text("#!/bin/sh\nexit 39\n")
        fake.chmod(0o755)
        result = self.build(PATH=str(self.root) + ":" + os.environ["PATH"])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("39", result.stderr)
        self.assertNotIn("SHA-256", result.stdout)
        self.assert_previous()

    def test_invalid_signature_fails_before_packaging(self):
        self.resource.write_text("签名后改动")
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("SHA-256", result.stdout)
        self.assert_previous()

    def test_rollback_if_second_replace_fails(self):
        with tempfile.TemporaryDirectory(dir=self.dist) as temp:
            new_zip = Path(temp) / self.archive.name
            new_zip.write_bytes(b"new zip")
            with self.assertRaises(FileNotFoundError):
                packaging.install_pair(new_zip, Path(temp) / self.image.name, self.dist)
        self.assert_previous()


if __name__ == "__main__":
    unittest.main()
