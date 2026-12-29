#!/usr/bin/env python3
"""生成 App 内更新清单 update.json。

用法示例：

  python3 scripts/gen_update_json.py \\
    --version 1.0.0 --build 2 --tag v1.0.0 \\
    --notes "可颂 1.0.0 正式发布。第一次见面，请多指教！" \\
    --android-arm64 dist/kesong-1.0.0-arm64-v8a.apk \\
    --android-v7a dist/kesong-1.0.0-armeabi-v7a.apk \\
    --ios dist/kesong-1.0.0-unsigned.ipa \\
    --previous update.json --output update.json

- 主下载地址是 Gitee Release（国内稳定），`mirrors` 填 GitHub Release 镜像。
- 正式公开清单不传 `--build`，输出不包含构建号；开发内部清单可按需传入。
- 自动计算每个安装包的 size 与 sha256。
- `--previous` 指向上一版 update.json 时，会把上一版的 version/notes 收进
  `history`（新的在前），并把旧 history 一并保留，主面板只展示最新 notes。
"""

from __future__ import annotations

import argparse
import datetime as _dt
import hashlib
import json
import sys
from pathlib import Path

GITEE_REPO = "DsgGyida/kesong"
GITHUB_REPO = "YDGG123/kesong"


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _artifact(
    path: Path,
    tag: str,
    gitee_base: str,
    github_base: str,
    include_mirrors: bool = True,
) -> dict:
    if not path.is_file():
        raise SystemExit(f"找不到安装包：{path}")
    name = path.name
    gitee_url = f"{gitee_base}/{tag}/{name}"
    artifact = {
        "url": gitee_url,
        "sha256": _sha256(path),
        "size": path.stat().st_size,
        "fileName": name,
    }
    if include_mirrors:
        artifact["mirrors"] = [f"{github_base}/{tag}/{name}"]
    return artifact


def _load_history(previous: Path | None, new_version: str) -> list[dict]:
    if previous is None or not previous.is_file():
        return []
    try:
        old = json.loads(previous.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise SystemExit(f"读取上一版清单失败（{previous}）：{error}") from error
    if not isinstance(old, dict):
        raise SystemExit(f"上一版清单格式不对：{previous}")
    entries: list[dict] = []
    old_version = str(old.get("version", "")).strip()
    old_notes = str(old.get("notes", "")).strip()
    if old_version and old_version != new_version:
        entries.append({"version": old_version, "notes": old_notes})
    for item in old.get("history", []) or []:
        if not isinstance(item, dict):
            continue
        version = str(item.get("version", "")).strip()
        if not version or version == new_version or version == old_version:
            continue
        if any(entry["version"] == version for entry in entries):
            continue
        entries.append({"version": version, "notes": str(item.get("notes", "")).strip()})
    return entries


def main() -> int:
    parser = argparse.ArgumentParser(description="生成可颂 App 内更新清单 update.json")
    parser.add_argument("--version", required=True, help="对外版本号，如 1.0.0")
    parser.add_argument(
        "--build",
        type=int,
        default=None,
        help="内部构建号（可选；正式公开清单不传，输出不写 build 字段）",
    )
    parser.add_argument("--tag", required=True, help="Git Release 标签，如 v1.0.0")
    parser.add_argument("--notes", required=True, help="本版更新说明（主面板只显示这一条）")
    parser.add_argument("--published-at", default="", help="发布时间（ISO 8601，默认取当前东八区时间）")
    parser.add_argument("--android-arm64", type=Path, help="arm64-v8a 分架构 APK")
    parser.add_argument("--android-v7a", type=Path, help="armeabi-v7a 分架构 APK")
    parser.add_argument("--ios", type=Path, help="未签名 IPA")
    parser.add_argument("--previous", type=Path, help="上一版 update.json（用于把旧版收进 history）")
    parser.add_argument("--output", type=Path, default=Path("update.json"), help="输出文件路径")
    parser.add_argument(
        "--gitee-base",
        default=f"https://gitee.com/{GITEE_REPO}/releases/download",
        help="Gitee Release 下载地址前缀",
    )
    parser.add_argument(
        "--github-base",
        default=f"https://github.com/{GITHUB_REPO}/releases/download",
        help="GitHub Release 下载地址前缀",
    )
    parser.add_argument(
        "--no-mirrors",
        action="store_true",
        help="不生成 mirrors 镜像字段（开发通道清单只走单个下载源，例如备份仓 Release）",
    )
    args = parser.parse_args()
    include_mirrors = not args.no_mirrors

    manifest: dict = {"version": args.version.strip()}
    if args.build is not None:
        manifest["build"] = args.build
    manifest["notes"] = args.notes.strip()
    manifest["publishedAt"] = (
        args.published_at.strip()
        or _dt.datetime.now(_dt.timezone(_dt.timedelta(hours=8))).isoformat(timespec="seconds")
    )

    if args.ios:
        manifest["ios"] = _artifact(
            args.ios, args.tag, args.gitee_base, args.github_base, include_mirrors
        )
    android: dict[str, dict] = {}
    if args.android_arm64:
        android["arm64-v8a"] = _artifact(
            args.android_arm64, args.tag, args.gitee_base, args.github_base, include_mirrors
        )
    if args.android_v7a:
        android["armeabi-v7a"] = _artifact(
            args.android_v7a, args.tag, args.gitee_base, args.github_base, include_mirrors
        )
    if android:
        manifest["android"] = android

    if "ios" not in manifest and not android:
        raise SystemExit("至少要提供一个安装包：--android-arm64 / --android-v7a / --ios")

    manifest["history"] = _load_history(args.previous, manifest["version"])

    args.output.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"已生成 {args.output}")
    for platform, entry in (
        [("ios", manifest.get("ios"))]
        + [(f"android/{abi}", item) for abi, item in android.items()]
    ):
        if entry:
            print(f"  {platform}: {entry['size']} bytes  sha256={entry['sha256']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())