/* METADATA
{
    "name": "hub_ctl",
    "api_version": "2.0.1",
    "description": {
        "zh": "服务中枢：扫描已注册的终端服务，启停/重启它们，注册新服务或移除已有服务",
        "en": "Service hub: scan registered terminal services, start/stop/restart them, register or remove services"
    },
    "enabledByDefault": true,
    "tools": [
        {
            "name": "hub_services",
            "description": {
                "zh": "列出所有已注册服务及其实时状态（运行中/已停止/启动中）、端口、PID、是否开机自启",
                "en": "List all registered services with live status, port, PID and autostart flag"
            },
            "parameters": []
        },
        {
            "name": "hub_do",
            "description": {
                "zh": "对某个服务执行动作：start 启动 / stop 停止 / restart 重启 / toggle 切换",
                "en": "Run an action on a service: start, stop, restart or toggle"
            },
            "parameters": [
                {
                    "name": "id",
                    "description": {
                        "zh": "服务 ID，先用 hub_services 查",
                        "en": "Service id, look it up with hub_services first"
                    },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "action",
                    "description": {
                        "zh": "动作",
                        "en": "Action"
                    },
                    "type": "string",
                    "required": true,
                    "enum": ["start", "stop", "restart", "toggle"]
                }
            ]
        },
        {
            "name": "hub_register",
            "description": {
                "zh": "注册一个新服务，或按 id 覆盖更新已有服务。只需提供 id/name/port/dir/cmd，stop_cmd 可选（不给则只按 pid 杀进程组）",
                "en": "Register a new service or overwrite an existing one by id. Requires id/name/port/dir/cmd; stop_cmd optional"
            },
            "parameters": [
                {
                    "name": "id",
                    "description": {
                        "zh": "唯一 ID，小写字母数字下划线，如 myapi",
                        "en": "Unique id, lowercase alnum and underscore, e.g. myapi"
                    },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "name",
                    "description": {
                        "zh": "面板显示名",
                        "en": "Display name"
                    },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "port",
                    "description": {
                        "zh": "监听端口；0 表示无端口服务，只按进程存活判断",
                        "en": "Listening port; 0 means portless, liveness judged by process only"
                    },
                    "type": "integer",
                    "required": true
                },
                {
                    "name": "dir",
                    "description": {
                        "zh": "工作目录（终端真实路径，不是 VFS）",
                        "en": "Working directory (terminal path, not VFS)"
                    },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "cmd",
                    "description": {
                        "zh": "启动命令，可用相对路径如 ./run.sh",
                        "en": "Start command, relative like ./run.sh"
                    },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "stop_cmd",
                    "description": {
                        "zh": "停止命令，可选；不给则按 PID 发 TERM/KILL",
                        "en": "Stop command, optional; otherwise TERM/KILL the pid"
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "desc",
                    "description": {
                        "zh": "一句话描述",
                        "en": "One-line description"
                    },
                    "type": "string",
                    "required": false
                },
                {
                    "name": "autostart",
                    "description": {
                        "zh": "是否随 Operit2 启动自动拉起",
                        "en": "Start automatically when Operit2 boots"
                    },
                    "type": "boolean",
                    "required": false
                }
            ]
        },
        {
            "name": "hub_unregister",
            "description": {
                "zh": "从注册表移除一个服务（不杀进程，只取消登记）",
                "en": "Remove a service from the registry (does not kill the process)"
            },
            "parameters": [
                {
                    "name": "id",
                    "description": {
                        "zh": "服务 ID",
                        "en": "Service id"
                    },
                    "type": "string",
                    "required": true
                }
            ]
        },
        {
            "name": "hub_log",
            "description": {
                "zh": "读取某个服务的日志尾部",
                "en": "Read the tail of a service log"
            },
            "parameters": [
                {
                    "name": "id",
                    "description": {
                        "zh": "服务 ID",
                        "en": "Service id"
                    },
                    "type": "string",
                    "required": true
                },
                {
                    "name": "lines",
                    "description": {
                        "zh": "行数，默认 60",
                        "en": "Line count, default 60"
                    },
                    "type": "integer",
                    "required": false
                }
            ]
        }
    ]
}
*/

/// <reference path="../../types/v201/index.d.ts" />

// 终端侧真实路径。VFS 的 /operitapp/... 与这里不是同一个坐标，别混用。
const HUB = "/data/user/0/app.operit/files/artex_hub";
const CTL = HUB + "/hubctl.sh";

async function sh(command, timeoutMs) {
  const r = await Tools.System.terminal.hiddenExec(command, {
    executorKey: "service_hub",
    timeoutMs: timeoutMs || 30000
  });
  return {
    output: String((r && r.output) || ""),
    exitCode: r ? r.exitCode : -1,
    timedOut: !!(r && r.timedOut)
  };
}

function q(s) {
  // 单引号包裹，内部单引号转义，避免路径里的空格/中文被拆
  return "'" + String(s).replace(/'/g, "'\\''") + "'";
}

async function hub_services(params) {
  const r = await sh(
    "HUB_ROOT=" + q(HUB) + " sh " + q(CTL) + " scan",
    20000
  );
  const line = r.output.trim().split("\n").filter(Boolean).pop() || "[]";
  let list = [];
  try {
    list = JSON.parse(line);
  } catch (e) {
    return { success: false, error: "注册表解析失败: " + e, raw: line.slice(0, 400) };
  }
  const running = list.filter(s => s.status === "running").length;
  return {
    success: true,
    total: list.length,
    running: running,
    stopped: list.length - running,
    services: list
  };
}

async function hub_do(params) {
  const id = params && params.id;
  const action = params && params.action;
  if (!id) return { success: false, error: "缺少 id" };
  if (!action) return { success: false, error: "缺少 action" };

  const r = await sh(
    "HUB_ROOT=" + q(HUB) + " sh " + q(CTL) + " do " + q(id) + " " + q(action),
    action === "stop" ? 35000 : 60000
  );
  const out = r.output.trim();
  return {
    success: /^OK/.test(out),
    id: id,
    action: action,
    message: out,
    exitCode: r.exitCode
  };
}

async function hub_register(params) {
  const p = params || {};
  const need = ["id", "name", "dir", "cmd"];
  for (const k of need) {
    if (!p[k]) return { success: false, error: "缺少字段: " + k };
  }
  const rec = {
    id: String(p.id),
    name: String(p.name),
    kind: p.kind ? String(p.kind) : "web",
    desc: p.desc ? String(p.desc) : "",
    port: Number(p.port === undefined || p.port === null || p.port === "" ? 0 : p.port),
    url: Number(p.port) > 0 ? "http://127.0.0.1:" + Number(p.port) : "",
    dir: String(p.dir),
    cmd: String(p.cmd),
    stop_cmd: p.stop_cmd ? String(p.stop_cmd) : "",
    autostart: p.autostart === true
  };
  const json = JSON.stringify(rec);
  const r = await sh(
    "HUB_ROOT=" + q(HUB) + " sh " + q(CTL) + " add " + q(json),
    20000
  );
  return {
    success: /^OK/.test(r.output.trim()),
    message: r.output.trim(),
    record: rec
  };
}

async function hub_unregister(params) {
  const id = params && params.id;
  if (!id) return { success: false, error: "缺少 id" };
  const r = await sh(
    "HUB_ROOT=" + q(HUB) + " sh " + q(CTL) + " remove " + q(id),
    20000
  );
  return { success: /^OK/.test(r.output.trim()), message: r.output.trim() };
}

async function hub_log(params) {
  const id = (params && params.id) || "";
  const lines = Number((params && params.lines) || 60);
  if (!id) return { success: false, error: "缺少 id" };
  const candidates = [HUB + "/" + id + ".log"];
  // 注册表里可能有独立 log 路径，一并兜住
  for (const p of candidates) {
    const r = await sh("tail -n " + lines + " " + q(p) + " 2>/dev/null", 15000);
    if (r.output.trim()) return { success: true, id: id, path: p, content: r.output };
  }
  return { success: true, id: id, path: candidates[0], content: "(暂无日志)" };
}

const Api = {
  hub_services: hub_services,
  hub_do: hub_do,
  hub_register: hub_register,
  hub_unregister: hub_unregister,
  hub_log: hub_log
};

exports.hub_services = Api.hub_services;
exports.hub_do = Api.hub_do;
exports.hub_register = Api.hub_register;
exports.hub_unregister = Api.hub_unregister;
exports.hub_log = Api.hub_log;
