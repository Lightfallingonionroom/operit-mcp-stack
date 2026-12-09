#!/bin/bash
# start_all.sh —— Operit 一键启动（v2）
#
# 用法:
#   bash /root/start_all.sh           所有服务
#   bash /root/start_all.sh status    只看状态
#   bash /root/start_all.sh stop      全停
#
# v2 变化：不再分别调度 ncm.sh 和 start_mcp.sh，统一走 hubctl。
# 谁在注册表里就管谁；ncm 那两个服务只要登记进注册表，这里自动覆盖。
# 幂等：已在跑的服务会被跳过，启动脚本自身不重复拉起。

set -u

HUB_ROOT="${HUB_ROOT:-/root/mcp_servers}"
HUBCTL="${HUBCTL:-/root/mcp_servers/hubctl.sh}"
[ -x "$HUBCTL" ] || HUBCTL="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)/hub/hubctl.sh"

if [ ! -x "$HUBCTL" ]; then
  echo "找不到 hubctl.sh，先确认项目已部署：" >&2
  echo "  HUB_ROOT=$HUB_ROOT" >&2
  echo "  HUBCTL=$HUBCTL" >&2
  exit 1
fi

case "${1:-start}" in
  status)
    HUB_ROOT="$HUB_ROOT" bash "$HUBCTL" scan | python3 -c '
import json,sys
data=json.load(sys.stdin)
print("%-14s %-18s %-8s %s" % ("ID","名称","状态","端口"))
for s in data:
    st={"running":"运行中","starting":"启动中","stopped":"未运行"}.get(s["status"],s["status"])
    print("%-14s %-18s %-8s %s" % (s["id"], s["name"], st, s["port"] or "-"))
run=sum(1 for s in data if s["status"]=="running")
print("\n%d / %d 运行中" % (run, len(data)))
'
    ;;
  stop)
    HUB_ROOT="$HUB_ROOT" bash "$HUBCTL" do-all-stop
    ;;
  start|"")
    echo "== 启动注册表内所有 autostart 服务 =="
    HUB_ROOT="$HUB_ROOT" bash "$HUBCTL" do-all-start
    echo
    echo "== 状态总览 =="
    "$0" status
    ;;
  *)
    echo "用法: $0 [start|stop|status]"
    exit 1
    ;;
esac
