const panelUI = require("./ui/panel/index.ui.js").default;

// 终端侧真实路径。插件跑在宿主侧，用 Tools.System.terminal 真正落地执行。
const HUB = "/data/user/0/app.operit/files/artex_hub";
const CTL = HUB + "/hubctl.sh";

// 旧 ARTEX 插件那次踩过两个坑，这里直接带上：
//   1. /proc/net/tcp 在 proot 内被拒，端口判断必须靠 socket connect_ex
//   2. pkill -f 'xxx.sh' 会把执行它的 shell 自己也杀掉，停止一律走 hubctl 的 pidfile 路径
async function run(cmd, timeoutMs) {
    try {
        const r = await Tools.System.terminal.hiddenExec(cmd, {
            executorKey: "service_hub",
            timeoutMs: timeoutMs || 30000
        });
        return {
            ok: true,
            exitCode: r ? r.exitCode : -1,
            output: String((r && r.output) || "")
        };
    } catch (e) {
        return { ok: false, exitCode: -1, output: "", error: String(e) };
    }
}

// 只启动注册表里标了 autostart 的服务，且是幂等的：已在跑就跳过
async function bootAutostart(reason) {
    const scan = await run("HUB_ROOT=" + HUB + " sh " + CTL + " scan", 20000);
    if (!scan.ok) return { ok: false, reason, error: scan.error };

    let list = [];
    try {
        const line = scan.output.trim().split("\n").filter(Boolean).pop() || "[]";
        list = JSON.parse(line);
    } catch (e) {
        return { ok: false, reason, error: "注册表解析失败: " + e };
    }

    const targets = list.filter(s => s.autostart && s.status !== "running");
    const started = [];
    for (const s of targets) {
        const r = await run(
            "HUB_ROOT=" + HUB + " sh " + CTL + " do '" + s.id + "' start",
            60000
        );
        started.push({ id: s.id, message: r.output.trim().slice(0, 120) });
    }
    return { ok: true, reason, candidates: targets.length, started };
}

async function onApplicationCreate() {
    return await bootAutostart("application_on_create");
}

async function onApplicationForeground() {
    // 前台补一次，兜住后台被系统回收的情况
    return await bootAutostart("application_on_foreground");
}

function registerToolPkg() {
    ToolPkg.registerUiRoute({
        id: "service_hub_panel",
        route: "toolpkg:com.square.service_hub:ui:service_hub_panel",
        runtime: "compose_dsl",
        screen: panelUI,
        title: { zh: "服务中枢", en: "Service Hub" }
    });

    // 侧边栏位：这是主入口，order 尽量靠前，和 ARTEX 那个旧的区分开
    ToolPkg.registerNavigationEntry({
        id: "service_hub_sidebar",
        route: "toolpkg:com.square.service_hub:ui:service_hub_panel",
        surface: "main_sidebar_plugins",
        icon: "Dashboard",
        title: { zh: "服务中枢", en: "Service Hub" },
        order: 5
    });

    // 工具箱也挂一份，侧边栏没刷新时从工具箱能进去
    ToolPkg.registerNavigationEntry({
        id: "service_hub_toolbox",
        route: "toolpkg:com.square.service_hub:ui:service_hub_panel",
        surface: "toolbox",
        icon: "Dashboard",
        title: { zh: "服务中枢", en: "Service Hub" },
        order: 10
    });

    ToolPkg.registerAppLifecycleHook({
        id: "service_hub_on_create",
        event: "application_on_create",
        function: onApplicationCreate
    });

    ToolPkg.registerAppLifecycleHook({
        id: "service_hub_on_foreground",
        event: "application_on_foreground",
        function: onApplicationForeground
    });

    return true;
}

exports.registerToolPkg = registerToolPkg;
exports.onApplicationCreate = onApplicationCreate;
exports.onApplicationForeground = onApplicationForeground;