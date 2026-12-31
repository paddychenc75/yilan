#!/usr/bin/env python3
"""把 release.sh 已检查、签名的同一份应用制成 ZIP 和只读 DMG。"""
import hashlib
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import unicodedata
from pathlib import Path


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as file:
        for block in iter(lambda: file.read(1024 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()


def manifest(app):
    """校验签名并逐文件比较，兼容 HFS+ 分解形式的文件名。"""
    if app.is_symlink() or not app.is_dir():
        raise ValueError(f"缺少完整的应用目录 {app}")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    contents = {}
    for path in app.rglob("*"):
        name = unicodedata.normalize("NFC", path.relative_to(app).as_posix())
        if name in contents:
            raise ValueError(f"应用内存在同名文件 {name}")
        if path.is_symlink():
            contents[name] = ("link", os.readlink(path))
        elif path.is_file():
            contents[name] = ("file", digest(path), path.stat().st_mode & 0o111)
        elif path.is_dir():
            contents[name] = ("folder",)
        else:
            raise ValueError(f"无法核对应用中的特殊文件 {name}")
    return contents


def verify_dmg(dmg: Path, expected_app: Path) -> None:
    """提供给 scripts/yilan 复用。只读挂载到本次独有的目录，不在访达中打开。"""
    try:
        subprocess.run(["hdiutil", "verify", "-quiet", dmg], check=True)
        mount = Path(tempfile.mkdtemp(suffix=".noindex")).resolve()
        try:
            subprocess.run(["hdiutil", "attach", "-quiet", "-readonly", "-nobrowse",
                            "-noautoopen", "-mountpoint", mount, dmg], check=True)
            if not mount.is_mount() or not os.statvfs(mount).f_flag & os.ST_RDONLY:
                raise ValueError("DMG 未挂载为只读卷")
            link = mount / "Applications"
            if not link.is_symlink() or os.readlink(link) != "/Applications" or not link.is_dir():
                raise ValueError("DMG 缺少指向 /Applications 的有效链接")
            if manifest(mount / "Yilan.app") != manifest(expected_app):
                raise ValueError("DMG 内的应用与 ZIP 不一致")
        finally:
            # 即使挂载命令部分失败也要卸载。绝不递归清理仍挂载着的目录。
            if mount.is_mount():
                subprocess.run(["hdiutil", "detach", "-quiet", mount], check=True)
            mount.rmdir()
    except (OSError, subprocess.CalledProcessError) as exc:
        raise ValueError(f"DMG 校验或卸载失败，{exc}") from exc


def install_pair(archive, image, dist):
    """临时文件与 dist 同卷。第二次替换失败时把第一份还原。"""
    target = dist / archive.name
    previous = archive.with_suffix(".previous")
    if target.exists():
        os.link(target, previous)
    os.replace(archive, target)
    try:
        os.replace(image, dist / image.name)
    except BaseException:
        if previous.exists():
            os.replace(previous, target)
        else:
            target.unlink()
        raise


def package(app: Path, dist: Path, version: str):
    if app.name != "Yilan.app" or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("请提供 Yilan.app 和完整发布号")
    with (app / "Contents/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if info.get("CFBundleIdentifier") != "com.yilan.viewer" or info.get("CFBundleShortVersionString") != version:
        raise ValueError("待打包的应用标识或版本与工程不匹配")
    expected = manifest(app)
    dist.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dist, suffix=".noindex") as tmp:
        root = Path(tmp)
        archive = root / f"Yilan-{version}.zip"
        image = root / f"Yilan-{version}.dmg"
        # 镜像取自实际解压的 ZIP。保留原 ZIP 的根目录结构，不把安装链接放进 ZIP。
        source = root / "source"
        subprocess.run(["ditto", "-c", "-k", "--norsrc", "--keepParent", app, archive], check=True)
        subprocess.run(["ditto", "-x", "-k", archive, source], check=True)
        extracted = source / app.name
        if set(source.iterdir()) != {extracted} or manifest(extracted) != expected:
            raise ValueError("ZIP 解压后的应用与构建结果不一致")
        (source / "Applications").symlink_to("/Applications")
        subprocess.run(["hdiutil", "create", "-quiet", "-format", "UDZO", "-fs", "HFS+",
                        "-volname", "一览", "-srcfolder", source, image], check=True)
        verify_dmg(image, extracted)
        hashes = {path.name: digest(path) for path in (archive, image)}
        install_pair(archive, image, dist)
    print("==> SHA-256")
    for name, sha in hashes.items():
        print(f"{sha}  {dist / name}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("用法：release_package.py Yilan.app 输出目录 版本号")
    try:
        package(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), sys.argv[3])
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        sys.exit(f"制作发布包失败，{error}")
