# operit-mcp-stack

**English** | [中文](README.md)

A **self-hosted service stack** for Android + Operit: one registry controls every long-running service, plus a sidebar panel to flip the switches.

> The original project only covered "how to attach an MCP server and keep it alive".
> v2 widens the scope to "every service running in the terminal" — MCP servers, web
> apps, background jobs — all registered in one table with one set of start/stop semantics.

## What this solves

Operit runs on Android inside a proot Linux. There is no cron, no systemd, no init:

- The whole proot generation is replaced when the app exits — every process dies with it
- No service manager, so nothing restarts a dead process
- Port probing via `/proc/net/tcp` is denied inside proot (`Permission denied`)
- `pkill -f 'xxx.sh'` also kills the shell that runs it

So the real problem was never "how to start a service". It is **how to know it is still
alive, and how to manage the Nth service the same way as the first**.

## Architecture

```
Operit2 (Android)
   │
   ├── sidebar plugin com.square.service_hub   ← where you tap
   │        │ Tools.System.terminal.hiddenExec
   │        ▼
   └── hubctl.sh                               ← single source of truth
            │  reads services.json (the registry)
            ├── liveness via socket connect_ex
            ├── starts under setsid, records a pidfile
            └── falls back to port→PID lookup when the stop command misses
                     │
                     ▼
              ARTEX :8787 / dream :8790 / MCP :3010 …
```

**The core rule: the UI does not compute state, and the script does not guess.**
A port is up if and only if you can connect to it.

## Layout

| Path | Purpose |
|---|---|
| `hub/hubctl.sh` | Lifecycle engine. Scan, start, stop, register, remove |
| `toolpkg/src/` | Sidebar plugin source (manifest + main + subpackage + UI) |
| `toolpkg/service_hub.toolpkg` | Built artifact, import directly into Operit |
| `scripts/start_mcp.sh` | **Compatibility layer.** The old MCP launcher, now just translates the old table into registry records |
| `scripts/start_all.sh` | Start / stop / status across the registry |
| `scripts/autostart.sh` | Self-heal hook, append to `~/.bashrc` |
| `config/mcp_config.example.json` | Operit `mcp_config.json` snippet |

## Quick start

### 1. Install the engine

```bash
mkdir -p /root/mcp_servers
cp hub/hubctl.sh /root/mcp_servers/
chmod +x /root/mcp_servers/hubctl.sh
```

### 2. Write the registry

`/root/mcp_servers/services.json`:

```json
[
  {
    "id": "dream",
    "name": "Dream Garden",
    "kind": "web",
    "desc": "Conversational image generation",
    "port": 8790,
    "dir": "/root/dev/chat-image-ai",
    "cmd": "./run.sh",
    "stop_cmd": "./stop.sh",
    "autostart": true
  }
]
```

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Unique id, lowercase alnum and underscore |
| `name` | yes | Display name |
| `port` | yes | Listening port; `0` means portless (liveness by process only) |
| `dir` | yes | Working directory (real terminal path, not Operit's VFS path) |
| `cmd` | yes | Start command, relative paths like `./run.sh` are fine |
| `stop_cmd` | no | Stop command. Omit to fall back to pidfile / port lookup |
| `autostart` | no | Start with Operit |
| `kind` / `desc` | no | Display only |

### 3. Use it

```bash
./hubctl.sh scan                      # every service with live status
./hubctl.sh do dream start
./hubctl.sh do dream stop
./hubctl.sh do dream restart
./hubctl.sh do dream toggle           # running → stop, otherwise start
./hubctl.sh add '{"id":"x","name":"X","port":9000,"dir":"/root/x","cmd":"./run.sh"}'
./hubctl.sh remove x
```

Or the wrapper:

```bash
bash scripts/start_all.sh          # start every autostart service
bash scripts/start_all.sh status
bash scripts/start_all.sh stop
```

### 4. Self-heal hook

```bash
cat scripts/autostart.sh >> ~/.bashrc
```

Every shell entry first takes a zero-cost fast path: if all autostart services are
already up it returns immediately. Only when something is missing does it launch
`hubctl` in the background, serialized by flock.

### 5. Sidebar panel

Import `toolpkg/service_hub.toolpkg` into Operit (plugin manager → import package).
Once enabled, "Service Hub" shows up in the sidebar.

The panel shows status, toggles services, restarts them, opens them, tails logs,
registers new services and removes them. Adding a service needs no code change —
the form writes to `services.json`.

## Migrating from v1

The three old scripts keep their command lines unchanged:

```bash
./start_mcp.sh start|stop|restart|status
./start_mcp.sh log <name> [lines]
```

What changed underneath:

| v1 | v2 | Why |
|---|---|---|
| Each script probed liveness its own way (`curl`, `/dev/tcp`, `nc`) | One `hubctl probe` (socket connect_ex) | `curl` cannot tell "port closed" from "open but rejects empty body"; `/dev/tcp` does not exist in dash/busybox |
| `pkill -f "sleep 3600"` / `pkill -f "xxx.sh"` | Port→PID lookup, killing only the real listener | `-f` matches the whole command line and kills the calling shell too |
| Port list scattered across SERVICES, `~/.bashrc` and README | One `services.json` | Scattered lists always drift, and leave ghost entries |
| stdio MCP only | Any port-based service | Same abstraction, no reason for a separate implementation per service type |

## Known limits

- **Reading `/proc/net/tcp` inside proot is denied.** Liveness must be an active connect, never a table read.
- **Never put `pkill -f` in `stop_cmd`.** It can kill the caller. Use `./stop.sh`, or leave it empty and let `hubctl` fall back to port lookup.
- **Portless services rely on the pidfile.** A service that daemonizes away from its parent may be misjudged; give it a health port instead.
- **The registry is a single file.** Multiple Operit identities sharing one `hubctl.sh` need separate `HUB_ROOT` values.

## License

MIT
