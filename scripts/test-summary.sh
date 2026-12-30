#!/bin/bash
# 摘出错误、跳过项和最终结果。避免错误过多时丢失末尾的测试总数。
set -eu
log=${1:-/tmp/yilan-test.log}
grep -aE '^✘ (Test |Suite )|^↳ [^ ].* seconds$|: error: |➜ Suite .* skipped|^未找到 RAW|^另一份测试' "$log" | head -40
grep -aE '^[✔✘] Test run|^\*\* TEST' "$log" | tail -5
if grep -a '^Restarting after unexpected exit' "$log"; then
  echo "测试宿主中途重启，不能仅凭最后一段判定整轮通过" >&2
  exit 1
fi
if grep -aqE '^✘ Test run|^\*\* TEST FAILED' "$log"; then exit 1; fi
# xcodebuild 即使筛选到零条用例也可能返回 0。项目测试使用 Swift Testing。
grep -aqE '^✔ Test run with [1-9][0-9]* tests? .*passed' "$log"
