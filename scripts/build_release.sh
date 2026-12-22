#!/usr/bin/env bash
# 可颂 Android 正式包：只打 arm64-v8a 与 armeabi-v7a 两个分架构包。
# x86_64 仅模拟器使用，不再打进正式分发包。
# 用法：bash scripts/build_release.sh（默认已内置 Gitee 主清单 + GitHub 回退清单）
# 临时覆盖：KESONG_UPDATE_MANIFEST_URL=https://... bash scripts/build_release.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="$HOME/.local/flutter-sdk/flutter/bin:$PATH"
export JAVA_HOME="${JAVA_HOME:-$HOME/.local/jdk17/Contents/Home}"
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"

cd "$ROOT"

EXTRA=()
if [ -n "${KESONG_UPDATE_MANIFEST_URL:-}" ]; then
  EXTRA+=("--dart-define=KESONG_UPDATE_MANIFEST_URL=${KESONG_UPDATE_MANIFEST_URL}")
fi

flutter build apk --release --split-per-abi \
  --target-platform android-arm,android-arm64 ${EXTRA[@]+"${EXTRA[@]}"}

OUT="$ROOT/build/app/outputs/flutter-apk"
ls -lh "$OUT/app-arm64-v8a-release.apk" "$OUT/app-armeabi-v7a-release.apk"
