#!/usr/bin/env bash
# 可颂音效共享 C++ DSP 核的主机单测（任意 macOS / Linux 开发机可跑，不依赖 Flutter）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CXX="${CXX:-g++}"
OUT="$(mktemp -t kesong-dsp-test.XXXXXX)"
trap 'rm -f "$OUT"' EXIT

"$CXX" -std=c++11 -O2 -Wall -Wextra \
  "$ROOT/native/dsp/kesong_dsp.cpp" \
  "$ROOT/native/dsp/tests/dsp_test.cpp" \
  -lm -o "$OUT"
"$OUT"
