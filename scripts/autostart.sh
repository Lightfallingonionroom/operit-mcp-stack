#!/bin/bash
# autostart.sh —— Operit 服务自愈钩子（v2）
#
# 用法（和旧版一样）：cat scripts/autostart.sh >> ~/.bashrc
#
# v2 的三处改动，都是旧版真实踩过的坑：
#
# 1. 探活方式
#    旧版：(echo > /dev/tcp/127.0.0.1/$p) —— 在部分 shell（dash、busybox ash、
#          非交互 bash）里 /dev/tcp 不存在，探活永久失败，钩子每次都去拉一遍。
#    v2：  统一走 hubctl probe，内部是 Python socket connect_ex，只认事实。
#
# 2. 并发保护
#    旧版：flock -n 200 || exit 0。锁文件放 /tmp，进程被杀时锁能释放，
#          但 `|| exit 0` 在函数里是直接 return，行为依赖调用上下文。
#    v2：  保留 flock，但把锁路径固定到 HUB_ROOT 下，并在锁外先做一次快路径判断。
#
# 3. 拉起范围
#    旧版：硬编码端口 3000 3001 3010 3014。
#    v2：  读注册表里标了 autostart 的条目，加服务不用再来改这个文件。

HUB_ROOT="${HUB_ROOT:-/root/mcp_servers}"
HUBCTL="${HUBCTL:-/root/mcp_servers/hubctl.sh}"

operit_autostart() {
  [ -x "$HUBCTL" ] || return 0

  # 快路径：注册表里所有 autostart 服务都在跑，直接返回，零干扰
  local need
  need=$(HUB_ROOT="$HUB_ROOT" python3 - "$HUB_ROOT/services.json" "$HUBCTL" <<'PY'
import json, os, socket, sys, subprocess

reg = sys.argv[1]
if not os.path.exists(reg):
    print(0); raise SystemExit

try:
    data = json.load(open(reg))
except Exception:
    print(0); raise SystemExit

def up(port):
    if not port: return None
    try:
        s = socket.socket(); s.settimeout(0.8)
        r = s.connect_ex(('127.0.0.1', int(port))); s.close()
        return r == 0
    except Exception:
        return False

missing = 0
for s in data:
    if not s.get('autostart'): continue
    p = s.get('port') or 0
    if p and not up(p):
        missing += 1
print(missing)
PY
)

  [ "${need:-0}" = "0" ] && return 0

  # 慢路径：串行化拉起。锁文件放 HUB_ROOT 下，卸载时一并清掉。
  mkdir -p "$HUB_ROOT" 2>/dev/null
  (
    flock -n 200 || exit 0
    HUB_ROOT="$HUB_ROOT" bash "$HUBCTL" do-all-start >> "$HUB_ROOT/logs/autostart.log" 2>&1
  ) 200>"$HUB_ROOT/.autostart.lock" &
  disown
}

# 只在 hubctl 实际存在时挂载，避免在别的机器上每次开 shell 都报错
[ -x "$HUBCTL" ] || HUBCTL="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." 2>/dev/null && pwd)/hub/hubctl.sh"
[ -x "$HUBCTL" ] && operit_autostart
