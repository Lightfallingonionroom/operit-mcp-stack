# operit-mcp-stack

**中文** | [English](README.en.md)

Android + Operit 环境下的**自托管服务栈**：一个注册表管住所有常驻服务，配一个侧边栏面板点开关。

> 前身只解决「MCP 服务怎么接进来、怎么自愈」。v2 把范围扩到「所有跑在终端里的服务」——
> MCP、Web 应用、后台进程，统统登记到同一张表，用同一套启停语义。

## 这个项目解决什么

Operit 跑在 Android 上，里面是个 proot Linux。这里没有 cron、没有 systemd、没有 init：

- App 一退出，proot 整个换代，所有进程陪葬
- 没有服务管理器，进程挂了没人拉
- 端口探活靠 `/proc/net/tcp` 会被拒（proot 内 Permission denied）
- `pkill -f 'xxx.sh'` 会把执行它的 shell 自己一起杀掉

所以真实问题从来不是「怎么启动一个服务」，而是**怎么知道它还活着、以及怎么用同一种方式管住第 N 个服务**。

## 架构

```
Operit2 (Android)
   │
   ├── 侧边栏插件 com.square.service_hub   ← 点开关的地方
   │        │ Tools.System.terminal.hiddenExec
   │        ▼
   └── hubctl.sh                           ← 唯一的状态真相来源
            │  读 services.json（注册表）
            ├── socket connect_ex 探活
            ├── setsid 拉起，pidfile 记账
            └── 停不掉时按端口反查 PID 兜底
                     │
                     ▼
              ARTEX :8787 / 叙梦の笺 :8790 / MCP :3010 …
```

**核心约定：UI 不算状态，脚本也不猜。** 端口通不通只有一个判据——能不能连上。

## 目录

| 路径 | 说明 |
|---|---|
| `hub/hubctl.sh` | 生命周期引擎。扫描、启停、注册、移除。所有判断都在这里 |
| `toolpkg/src/` | 侧边栏插件的源码（manifest + 主入口 + 子包 + UI） |
| `toolpkg/service_hub.toolpkg` | 打包好的成品，可直接导入 Operit |
| `scripts/start_mcp.sh` | **兼容层**。老的 MCP 启动脚本，现在只是把老服务表翻译成注册表记录 |
| `scripts/start_all.sh` | 一键启动 / 停止 / 查看状态，走注册表 |
| `scripts/autostart.sh` | 追加进 `~/.bashrc` 的自愈钩子 |
| `config/mcp_config.example.json` | Operit `mcp_config.json` 片段 |

## 快速开始

### 1. 放好引擎

```bash
mkdir -p /root/mcp_servers
cp hub/hubctl.sh /root/mcp_servers/
chmod +x /root/mcp_servers/hubctl.sh
```

### 2. 写注册表

`/root/mcp_servers/services.json`：

```json
[
  {
    "id": "dream",
    "name": "叙梦の笺",
    "kind": "web",
    "desc": "对话式生图 AI",
    "port": 8790,
    "dir": "/root/dev/chat-image-ai",
    "cmd": "./run.sh",
    "stop_cmd": "./stop.sh",
    "autostart": true
  }
]
```

字段含义：

| 字段 | 必填 | 说明 |
|---|---|---|
| `id` | 是 | 唯一标识，小写字母数字下划线 |
| `name` | 是 | 面板显示名 |
| `port` | 是 | 监听端口；`0` 表示无端口服务，只按进程存活判断 |
| `dir` | 是 | 工作目录（终端真实路径，不是 Operit 的 VFS 路径） |
| `cmd` | 是 | 启动命令，可以是 `./run.sh` 这种相对路径 |
| `stop_cmd` | 否 | 停止命令。不给则按 pidfile / 端口反查杀 |
| `autostart` | 否 | 是否随 Operit 启动自动拉起 |
| `kind` / `desc` | 否 | 只是展示用 |

### 3. 用起来

```bash
./hubctl.sh scan                      # 所有服务 + 实时状态
./hubctl.sh do dream start            # 启动
./hubctl.sh do dream stop             # 停止
./hubctl.sh do dream restart          # 重启
./hubctl.sh do dream toggle           # 在跑就停，没跑就起
./hubctl.sh add '{"id":"x","name":"X","port":9000,"dir":"/root/x","cmd":"./run.sh"}'
./hubctl.sh remove x
```

或者走一键脚本：

```bash
bash scripts/start_all.sh          # 拉起所有 autostart
bash scripts/start_all.sh status
bash scripts/start_all.sh stop
```

### 4. 自愈钩子

```bash
cat scripts/autostart.sh >> ~/.bashrc
```

之后每次进 shell 会先做一次零开销快路径判断：所有 autostart 服务都在跑就直接返回，
有缺的才在后台拉起，用 flock 串行化。

### 5. 侧边栏面板

把 `toolpkg/service_hub.toolpkg` 导入 Operit（插件管理 → 导入包），启用后侧边栏出现「服务中枢」。

面板能做的：看状态、点开关、重启、打开、看日志、加服务、删服务。
加服务不需要改代码——表单写进 `services.json` 就生效。

## 从旧版迁移

旧版的三个脚本命令行完全没变，老的调用不用改：

```bash
./start_mcp.sh start|stop|restart|status
./start_mcp.sh log <name> [行数]
```

改动在这一层之下：

| 旧版 | v2 | 为什么 |
|---|---|---|
| 每个脚本自己探活（`curl` / `/dev/tcp` / `nc`） | 统一 `hubctl probe`（socket connect_ex） | `curl` 分不清「端口没开」和「开了但不收空包」；`/dev/tcp` 在 dash/busybox 里不存在 |
| `pkill -f "sleep 3600"` / `pkill -f "xxx.sh"` | 按端口反查 PID，只杀真正在听的进程 | `-f` 是全命令行匹配，会连带杀掉执行它的 shell |
| 端口清单散在三处（SERVICES、`~/.bashrc`、README） | 只改 `services.json` 一处 | 散着就一定漂移，一定有幽灵条目 |
| 只覆盖 stdio MCP | 任意端口服务 | 同一个抽象，没必要为每类服务写一套 |

## 已知边界

- **proot 内读 `/proc/net/tcp` 会被拒。** 所以端口判断只能靠主动连接，不能靠读系统表。
- **`stop_cmd` 里不要写 `pkill -f`。** 它在某些调用上下文会误杀调用者。写 `./stop.sh`，或者留空让 hubctl 按端口兜底。
- **没有端口的服务靠 pidfile 判活**，进程自己 fork 脱离父进程时可能误判，这种服务建议给个健康检查端口。
- **注册表是单文件。** 多个 Operit 身份（identity）共用一个 `hubctl.sh` 时要分别设 `HUB_ROOT`。

## License

MIT
