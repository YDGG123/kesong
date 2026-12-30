#!/usr/bin/env bash
# 可颂 2.0 本地质量门禁：格式检查 + 静态分析 + 全部测试。
# 说明：Intel Mac 上 flutter test 结束时 frontend_server 可能不响应 SIGTERM，
# 这里监控测试输出，拿到结果后主动清理残留进程，避免命令一直挂着。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="$HOME/.local/flutter-sdk/flutter/bin:$PATH"
export JAVA_HOME="${JAVA_HOME:-$HOME/.local/jdk17/Contents/Home}"
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"

cd "$ROOT" || exit 1

echo "== dart format"
if ! dart format --output=none --set-exit-if-changed lib test; then
  echo "格式不干净：请先执行 dart format lib test"
  exit 1
fi

echo "== dsp tests"
if [ -x "$ROOT/scripts/check_dsp.sh" ]; then
  if ! "$ROOT/scripts/check_dsp.sh"; then
    exit 1
  fi
fi

echo "== flutter analyze"
if ! flutter analyze; then
  exit 1
fi

echo "== flutter test"
LOG="$(mktemp -t kesong-test.XXXXXX)"
flutter test --reporter compact >"$LOG" 2>&1 &
TEST_PID=$!
STATUS=""

cleanup() {
  # 释放 flutter_tools 等待的 frontend_server（仅清理本机遗留进程）。
  pkill -9 -f frontend_server_aot >/dev/null 2>&1 || true
  wait "$TEST_PID" >/dev/null 2>&1 || true
}

for _ in $(seq 1 600); do
  if grep -q "All tests passed!" "$LOG" 2>/dev/null; then
    STATUS="pass"
    break
  fi
  if grep -q "Some tests failed." "$LOG" 2>/dev/null; then
    STATUS="fail"
    break
  fi
  if ! kill -0 "$TEST_PID" 2>/dev/null; then
    break
  fi
  sleep 0.5
done

cat "$LOG"

if [ -z "$STATUS" ]; then
  if grep -q "All tests passed!" "$LOG" 2>/dev/null; then
    STATUS="pass"
  else
    STATUS="fail"
  fi
fi

cleanup
rm -f "$LOG"

if [ "$STATUS" = "pass" ]; then
  echo "== 全部门禁通过"
  exit 0
fi

echo "== 门禁未通过"
exit 1