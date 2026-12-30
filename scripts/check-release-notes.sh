#!/bin/bash
# 保留原入口。写稿时可以加 --draft，发布前用 scripts/yilan verify <完整版本号>。
set -euo pipefail
exec "$(dirname "$0")/yilan" notes "$@"
