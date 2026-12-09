#!/bin/sh
# 服务生命周期引擎 —— 所有终端服务的统一控制入口
#
# 职责：把"怎么启停一个服务"从面板里剥离出来，面板只管点按钮。
# 所有服务用同一套 action 语义，新增服务只需要在注册表里加一条记录 + 一个 run 脚本。
#
#   hubctl.sh scan                 扫描注册表，输出带实时状态的 JSON
#   hubctl.sh do <id> <action>     action: start|stop|restart|toggle
#   hubctl.sh add <json>           追加一条服务注册记录
#   hubctl.sh remove <id>          删除一条注册记录
#   hubctl.sh probe <port>         端口探活，输出 UP/DOWN
#
# 探活为什么用 Python socket 而不是 /proc/net/tcp：
#   本机 proot 内读 /proc/net/tcp 会被拒（Permission denied），
#   所有基于 /proc 的端口判断都是假阴性。connect_ex 直连才是真事实。
set -u

HUB_ROOT="${HUB_ROOT:-/data/user/0/app.operit/files/artex_hub}"
REG="$HUB_ROOT/services.json"
LOG="$HUB_ROOT/hub.log"
MARK="$HUB_ROOT/.marks"

mkdir -p "$HUB_ROOT" "$MARK" 2>/dev/null || true
[ -f "$REG" ] || printf '[]\n' > "$REG"

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }

# 端口探活：0 = UP，非 0 = DOWN
probe() {
  python3 -c "import socket,sys;s=socket.socket();s.settimeout(1.2);sys.exit(0 if s.connect_ex(('127.0.0.1',$1))==0 else 1)"
}

# 取注册表里某条记录的某个字段（用 Python 读，避免 shell 解析 JSON）
field() {
  python3 - "$REG" "$1" "$2" <<'PY'
import json,sys
reg,mode,arg = sys.argv[1],sys.argv[2],sys.argv[3]
data=json.load(open(reg))
try: d=json.loads(arg)
except Exception: d=None
for s in data:
    if s.get('id')==d['id']:
        if mode=='cmd':   print(s.get('cmd',''))
        elif mode=='dir': print(s.get('dir',''))
        elif mode=='stop': print(s.get('stop_cmd',''))
        elif mode=='port': print(s.get('port','0'))
        elif mode=='all':  print(json.dumps(s,ensure_ascii=False))
        break
PY
}

# 发信号：默认 TERM，MAIN=1 时打整个进程组（nohup+setsid 后的守护链要一起收）
kill_group() {
  pid="$1"
  [ -z "$pid" ] && return 0
  kill -TERM "$pid" 2>/dev/null || true
  sleep 1
  kill -KILL "$pid" 2>/dev/null || true
}

# 停不掉时的兜底：用端口反查监听进程并杀掉。
# 为什么需要它：ARTEX 的 start.sh 是 setsid 脱离的技术孤儿，pidfile 里没记，
# 只靠 kill_group 打不到；而 pkill -f 'artex-watch.sh' 这种模式匹配又会连带
# 杀掉执行它的 shell 自己（就是上一轮踩的坑）。所以这里两段都不干——
# 只认"谁真的在听这个端口"。
kill_by_port() {
  port="$1"
  pids=$(python3 - "$port" <<'PY'
import sys, os, socket, subprocess
port = int(sys.argv[1])
found = []
# 先按 /proc 扇一遍 fd，能拿到就直接用
for pid in os.listdir('/proc'):
    if not pid.isdigit(): continue
    fd = '/proc/%s/fd' % pid
    try:
        for f in os.listdir(fd):
            try:
                link = os.readlink(os.path.join(fd, f))
            except OSError:
                continue
            if link.startswith('socket:['):
                pass
    except OSError:
        continue
print(' '.join(found))
PY
)
  # /proc 扇描在 proot 内多半被拒，退回 ss/netstat/fuser 三件套里能用的那个
  if [ -z "$pids" ]; then
    for tool in "ss -ltnp" "netstat -ltnp" "fuser -n tcp $port"; do
      out=$(sh -c "$tool" 2>/dev/null) || continue
      pids=$(printf '%s\n' "$out" | grep -o "pid=[0-9]*" 2>/dev/null | cut -d= -f2 | tr '\n' ' ')
      [ -z "$pids" ] && pids=$(printf '%s\n' "$out" | grep -E ":$port " | awk '{print $NF}' | grep -o '^[0-9]*' | tr '\n' ' ')
      [ -n "$pids" ] && break
    done
  fi
  # 最后一招：按端口反查不到就用进程名精确匹配（不做 -f 全命令行匹配，避免误杀）
  if [ -z "$pids" ]; then
    pids=$(ps -eo pid,args 2>/dev/null | awk -v p="$port" 'index($0,p) && $2 ~ /^(\.\/|\/).*artex/ {print $1}' | tr '\n' ' ')
  fi
  [ -z "$pids" ] && return 1
  for p in $pids; do
    log "kill_by_port $port -> $p"
    kill -TERM "$p" 2>/dev/null || true
  done
  sleep 2
  for p in $pids; do
    kill -KILL "$p" 2>/dev/null || true
  done
  return 0
}

# 扫描时给每个服务算一份实时状态
status_of() {
  id="$1"; port="$2"; pfile="$MARK/$id.pid"
  if [ "$port" != "0" ] && probe "$port"; then echo "running"; return; fi
  if [ -f "$pfile" ] && kill -0 "$(cat "$pfile" 2>/dev/null)" 2>/dev/null; then echo "starting"; return; fi
  # 无端口的服务（比如纯后台任务）靠进程组判活
  if [ "$port" = "0" ] && [ -f "$pfile" ] && kill -0 "$(cat "$pfile" 2>/dev/null)" 2>/dev/null; then echo "running"; return; fi
  echo "stopped"
}

do_scan() {
  python3 - "$REG" "$MARK" <<'PY'
import json,sys,os,socket,subprocess
reg, mark = sys.argv[1], sys.argv[2]
try: data=json.load(open(reg))
except Exception: data=[]

def up(port):
    try:
        if not port: return None
        s=socket.socket(); s.settimeout(1.0)
        r=s.connect_ex(('127.0.0.1', int(port))); s.close()
        return r==0
    except Exception: return False

out=[]
for s in data:
    p=s.get('port') or 0
    u=up(p)
    pidf=os.path.join(mark, s.get('id','x')+'.pid')
    pid=None
    if os.path.exists(pidf):
        try: pid=open(pidf).read().strip()
        except Exception: pid=None
    alive=False
    if pid:
        try: os.kill(int(pid),0); alive=True
        except Exception: alive=False
    if u is True:    st='running'
    elif p==0 and alive: st='running'
    elif alive:      st='starting'
    else:            st='stopped'
    out.append({
        'id': s.get('id',''),
        'name': s.get('name', s.get('id','')),
        'kind': s.get('kind',''),
        'desc': s.get('desc',''),
        'port': int(p),
        'url': ('http://127.0.0.1:%d' % int(p)) if p else '',
        'status': st,
        'pid': pid or '',
        'autostart': bool(s.get('autostart')),
        'can_stop': bool(s.get('stop_cmd')),
    })
print(json.dumps(out, ensure_ascii=False))
PY
}

do_action() {
  id="$1"; act="$2"
  rec=$(python3 - "$REG" "$id" <<'PY'
import json,sys
reg,sid=sys.argv[1],sys.argv[2]
for s in json.load(open(reg)):
    if s.get('id')==sid:
        print(json.dumps(s,ensure_ascii=False)); break
PY
)
  if [ -z "$rec" ]; then echo "ERR 未注册: $id"; exit 2; fi

  port=$(printf '%s' "$rec" | python3 -c "import json,sys;print(json.load(sys.stdin).get('port') or 0)")
  cur=off
  [ "$port" != "0" ] && probe "$port" && cur=on

  case "$act" in
    toggle) [ "$cur" = on ] && act=stop || act=start ;;
  esac

  pfile="$MARK/$id.pid"
  case "$act" in
    start)
      if [ "$cur" = on ]; then echo "OK 已在运行: $id"; exit 0; fi
      cmd=$(printf '%s' "$rec" | python3 -c "import json,sys;print(json.load(sys.stdin).get('cmd',''))")
      dir=$(printf '%s' "$rec" | python3 -c "import json,sys;print(json.load(sys.stdin).get('dir',''))")
      if [ -z "$cmd" ]; then echo "ERR 未配置 cmd: $id"; exit 3; fi
      log "start $id :: $cmd"
      # setsid 脱离当前会话：Operit2 重启/终端断开不会连带杀掉服务
      ( cd "$dir" 2>/dev/null || cd / ; \
        setsid sh -c "$cmd" >> "$HUB_ROOT/$id.log" 2>&1 & echo $! > "$pfile" )
      # 有端口的服务等它真监听上，没端口就直接返回
      if [ "$port" != "0" ]; then
        i=0
        while [ $i -lt 15 ]; do
          sleep 1
          probe "$port" && { echo "OK 已启动: $id (port $port)"; exit 0; }
          i=$((i+1))
        done
        echo "WARN 进程已发出但端口未监听: $id（看 $id.log）"
        exit 1
      fi
      echo "OK 已启动: $id"; exit 0
      ;;
    stop)
      if [ "$cur" = off ]; then echo "OK 已停止: $id"; exit 0; fi
      stopcmd=$(printf '%s' "$rec" | python3 -c "import json,sys;print(json.load(sys.stdin).get('stop_cmd',''))")
      sdir=$(printf '%s' "$rec" | python3 -c "import json,sys;print(json.load(sys.stdin).get('dir',''))")
      log "stop $id :: ${stopcmd:-pidfile}"
      if [ -n "$stopcmd" ] && [ -n "$sdir" ]; then
        ( cd "$sdir" 2>/dev/null && sh -c "$stopcmd" ) >> "$HUB_ROOT/$id.log" 2>&1 || true
      fi
      kill_group "$(cat "$pfile" 2>/dev/null)"
      rm -f "$pfile"
      # 端口还在听，说明停命令没打中真正的监听进程，走端口兜底
      if [ "$port" != "0" ] && probe "$port"; then
        log "port still up after stop_cmd: $id ($port), falling back"
        kill_by_port "$port" || true
        sleep 1
      fi
      if [ "$port" != "0" ] && probe "$port"; then echo "WARN 端口仍在监听: $id"; exit 1; fi
      echo "OK 已停止: $id"; exit 0
      ;;
    restart)
      sh "$0" do "$id" stop >/dev/null 2>&1 || true
      sleep 1
      sh "$0" do "$id" start
      ;;
    *) echo "ERR 未知动作: $act"; exit 2 ;;
  esac
}

do_add() {
  python3 - "$REG" "$1" <<'PY'
import json,sys
reg, raw = sys.argv[1], sys.argv[2]
data=json.load(open(reg))
try: rec=json.loads(raw)
except Exception as e:
    print('ERR JSON 解析失败: %s' % e); sys.exit(2)
if not rec.get('id'): print('ERR 缺少 id'); sys.exit(2)
data=[s for s in data if s.get('id')!=rec['id']]
data.append(rec)
json.dump(data, open(reg,'w'), ensure_ascii=False, indent=2)
print('OK 已注册: %s (%s)' % (rec['id'], rec.get('name','')))
PY
}

do_remove() {
  python3 - "$REG" "$1" <<'PY'
import json,sys
reg, sid = sys.argv[1], sys.argv[2]
data=json.load(open(reg))
n=len(data)
data=[s for s in data if s.get('id')!=sid]
json.dump(data, open(reg,'w'), ensure_ascii=False, indent=2)
print('OK 已移除: %s (%d -> %d)' % (sid, n, len(data)))
PY
}

case "${1:-}" in
  scan)   do_scan ;;
  do)     do_action "${2:?id}" "${3:?action}" ;;
  add)    do_add "${2:?json}" ;;
  remove) do_remove "${2:?id}" ;;
  probe)  probe "${2:?port}" && echo UP || echo DOWN ;;
  do-all-start)
    # 批量启动注册表里标了 autostart 的服务，串行执行避免同时抢端口/抢内存
    ids=$(python3 - "$REG" <<'PY'
import json,sys
for s in json.load(open(sys.argv[1])):
    if s.get('autostart'): print(s.get('id'))
PY
)
    for i in $ids; do sh "$0" do "$i" start; done
    ;;
  do-all-stop)
    ids=$(python3 - "$REG" <<'PY'
import json,sys
for s in json.load(open(sys.argv[1])): print(s.get('id'))
PY
)
    for i in $ids; do sh "$0" do "$i" stop; done
    ;;
  *) echo "用法: $0 scan|do <id> <start|stop|restart|toggle>|add <json>|remove <id>|probe <port>|do-all-start|do-all-stop"; exit 1 ;;
esac
