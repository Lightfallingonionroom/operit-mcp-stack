#!/bin/bash
# start_mcp.sh —— MCP 服务启动脚本（兼容层，v2）
#
# 历史：这个脚本原本自己管一套超时探测 + fifo 保活 + pkill 收尾。
# 从 v2 起，真正的生命周期全部交给 hubctl.sh（注册表驱动），
# 本脚本退化为「把这张老表翻译成注册表记录」，保留原有命令行用法。
#
# 为什么改成这样：
#   1. 老的 pkill -f "sleep 3600" 模式匹配，在某些调用上下文里会连带杀掉
#      执行它的 shell 自己。v2 改用 port→pid 反查，只杀真正在听端口的进程。
#   2. 老的探活用 curl POST {}，失败分不清「端口没开」和「开了但不收空包」。
#      v2 用 socket connect_ex，只回答「有没有人在听」。
#   3. 老的每加一个服务要改三处（SERVICES、~/.bashrc 端口清单、README）。
#      v2 只改一处：服务表，状态由 hubctl 统一算。
#
# 用法（与旧版一致，老调用不用改）：
#   ./start_mcp.sh start|stop|restart|status
#   ./start_mcp.sh log <name> [行数]

set -u

HUB_ROOT="${HUB_ROOT:-/root/mcp_servers}"
HUBCTL="${HUBCTL:-/root/mcp_servers/hubctl.sh}"
[ -x "$HUBCTL" ] || HUBCTL="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)/hub/hubctl.sh"

export PATH="/root/.local/share/pnpm/bin:$PATH"
LOGDIR="$HUB_ROOT/logs"
mkdir -p "$LOGDIR" "$HUB_ROOT/.marks"

# 服务表 —— 唯一需要改的地方
# 格式：name|port|command|stop_cmd（stop_cmd 可空，空则走端口反查兜底）
SERVICES=(
  "paper_search|3010|supergateway --stdio paper-search-mcp-nodejs --port 3010 --outputTransport streamableHttp|"
  "academix|3014|supergateway --stdio /root/mcp_servers/academix/.venv/bin/academix --port 3014 --outputTransport streamableHttp|"
)

# 把老表同步进 v2 注册表（幂等，每次调用刷一遍，保证两边不漂移）
sync_registry() {
  for s in "${SERVICES[@]}"; do
    IFS='|' read -r name port cmd stop <<< "$s"
    dir="$HUB_ROOT/$name"
    [ -d "$dir" ] || dir="$HUB_ROOT"
    json=$(printf '{"id":"%s","name":"%s","kind":"mcp","desc":"MCP stdio via supergateway","port":%s,"dir":"%s","cmd":"%s","stop_cmd":"%s","autostart":true}' \
      "$name" "$name" "$port" "$dir" "$cmd" "$stop")
    HUB_ROOT="$HUB_ROOT" bash "$HUBCTL" add "$json" >/dev/null 2>&1 || true
  done
}

case "${1:-start}" in
  start)
    sync_registry
    for s in "${SERVICES[@]}"; do
      IFS='|' read -r name _ _ _ <<< "$s"
      HUB_ROOT="$HUB_ROOT" bash "$HUBCTL" do "$name" start
    done
    ;;
  stop)
    for s in "${SERVICES[@]}"; do
      IFS='|' read -r name _ _ _ <<< "$s"
      HUB_ROOT="$HUB_ROOT" bash "$HUBCTL" do "$name" stop
    done
    ;;
  restart)
    "$0" stop
    sleep 2
    "$0" start
    ;;
  status)
    printf '%-8s%-16s%s\n' "端口" "服务" "状态"
    for s in "${SERVICES[@]}"; do
      IFS='|' read -r name port _ _ <<< "$s"
      if HUB_ROOT="$HUB_ROOT" bash "$HUBCTL" probe "$port" | grep -q UP; then
        st="运行中"
      else
        st="未运行"
      fi
      printf '%-8s%-16s%s\n' "$port" "$name" "$st"
    done
    ;;
  log)
    name="${2:?用法: $0 log <name> [行数]}"
    lines="${3:-30}"
    for f in "$HUB_ROOT/$name.log" "$LOGDIR/$name.log"; do
      if [ -f "$f" ]; then tail -n "$lines" "$f"; exit 0; fi
    done
    echo "没有找到 $name 的日志"
    ;;
  *)
    echo "用法: $0 start|stop|restart|status|log <name> [行数]"
    exit 1
    ;;
esac
