/// <reference path="../../../types/v201/index.d.ts" />

// 服务中枢面板
// 设计约束：
// 1. 状态只有"注册表 + 端口探活"一个真相来源，UI 不自己猜。
// 2. 点开关 = 一次 IPC action，失败必须看得见，不吞异常。
// 3. 新增服务不改代码，走"注册服务"表单写进 services.json。

const GREEN = "#22c55e";
const RED = "#ef4444";
const AMBER = "#f59e0b";
const DIM = "#8a8a8a";

function Screen(ctx) {
    const [services, setServices] = ctx.useState("services", []);
    const [busyId, setBusyId] = ctx.useState("busyId", "");
    const [msg, setMsg] = ctx.useState("msg", "");
    const [loaded, setLoaded] = ctx.useState("loaded", false);

    // 注册表单
    const [showForm, setShowForm] = ctx.useState("showForm", false);
    const [fId, setFId] = ctx.useState("fId", "");
    const [fName, setFName] = ctx.useState("fName", "");
    const [fPort, setFPort] = ctx.useState("fPort", "");
    const [fDir, setFDir] = ctx.useState("fDir", "");
    const [fCmd, setFCmd] = ctx.useState("fCmd", "");
    const [fStop, setFStop] = ctx.useState("fStop", "");
    const [fDesc, setFDesc] = ctx.useState("fDesc", "");
    const [fAuto, setFAuto] = ctx.useState("fAuto", false);

    async function call(tool, args) {
        return await ctx.callTool("hub_ctl:" + tool, args || {});
    }

    async function refresh() {
        try {
            const r = await call("hub_services");
            if (r && r.success) {
                setServices(r.services || []);
                setLoaded(true);
                setMsg("");
            } else {
                setMsg("读取失败：" + ((r && (r.error || r.message)) || "未知"));
            }
        } catch (e) {
            setMsg("读取异常：" + e);
        }
    }

    // 首次进入自动拉一次，不给用户看空白面板
    ctx.useEffect("initial-load", () => {
        refresh();
        return () => {};
    }, []);

    async function act(svc, action) {
        setBusyId(svc.id);
        setMsg("");
        try {
            const r = await call("hub_do", { id: svc.id, action: action });
            const text = (r && (r.message || r.error)) || "";
            await ctx.showToast(svc.name + " · " + text);
            await refresh();
        } catch (e) {
            setMsg(action + " 异常：" + e);
        } finally {
            setBusyId("");
        }
    }

    async function submitRegister() {
        if (!fId || !fName || !fDir || !fCmd) {
            setMsg("id / 名称 / 目录 / 启动命令 四项必填");
            return;
        }
        setBusyId("__form__");
        try {
            const r = await call("hub_register", {
                id: fId.trim(),
                name: fName.trim(),
                port: fPort ? Number(fPort) : 0,
                dir: fDir.trim(),
                cmd: fCmd.trim(),
                stop_cmd: fStop.trim(),
                desc: fDesc.trim(),
                autostart: fAuto
            });
            if (r && r.success) {
                setMsg("已注册：" + fId);
                setFId(""); setFName(""); setFPort(""); setFDir("");
                setFCmd(""); setFStop(""); setFDesc(""); setFAuto(false);
                setShowForm(false);
                await refresh();
            } else {
                setMsg("注册失败：" + ((r && (r.error || r.message)) || "未知"));
            }
        } catch (e) {
            setMsg("注册异常：" + e);
        } finally {
            setBusyId("");
        }
    }

    async function removeSvc(svc) {
        setBusyId(svc.id);
        try {
            const r = await call("hub_unregister", { id: svc.id });
            setMsg((r && r.message) || "");
            await refresh();
        } catch (e) {
            setMsg("移除异常：" + e);
        } finally {
            setBusyId("");
        }
    }

    async function openUrl(svc) {
        if (!svc.url) {
            await ctx.showToast("这个服务没有端口");
            return;
        }
        await ctx.showToast(svc.url);
    }

    async function viewLog(svc) {
        try {
            const r = await call("hub_log", { id: svc.id, lines: 40 });
            const content = (r && r.content) || "(空)";
            setMsg(svc.id + " 日志尾部：\n" + content.slice(-1200));
        } catch (e) {
            setMsg("日志读取异常：" + e);
        }
    }

    function dotColor(st) {
        if (st === "running") return GREEN;
        if (st === "starting") return AMBER;
        return RED;
    }

    function dotLabel(st) {
        if (st === "running") return "运行中";
        if (st === "starting") return "启动中";
        return "已停止";
    }

    function card(svc) {
        const on = svc.status === "running" || svc.status === "starting";
        const busy = busyId === svc.id;
        return ctx.UI.Card({ padding: 0 }, [
            ctx.UI.Column({ padding: 12 }, [
                // 标题行
                ctx.UI.Row({ verticalAlignment: "center" }, [
                    ctx.UI.Box({
                        width: 9, height: 9, cornerRadius: 5,
                        background: dotColor(svc.status)
                    }, []),
                    ctx.UI.Column({ padding: { left: 9 } }, [
                        ctx.UI.Text({
                            text: svc.name,
                            fontSize: 15,
                            fontWeight: "bold"
                        }),
                        ctx.UI.Text({
                            text: dotLabel(svc.status) +
                                (svc.port ? " · :" + svc.port : "") +
                                (svc.pid ? " · pid " + svc.pid : ""),
                            fontSize: 11,
                            color: DIM
                        })
                    ]),
                    ctx.UI.Spacer({}),
                    busy ? ctx.UI.CircularProgressIndicator({ size: 16 })
                         : ctx.UI.Switch({
                             checked: on,
                             onCheckedChange: () => act(svc, on ? "stop" : "start")
                           })
                ]),

                svc.desc ? ctx.UI.Text({
                    text: svc.desc,
                    fontSize: 11,
                    color: DIM,
                    padding: { top: 6 }
                }) : ctx.UI.Spacer({ height: 0 }),

                // 操作行
                ctx.UI.Row({ padding: { top: 10 } }, [
                    ctx.UI.Button({
                        text: "重启",
                        enabled: !busy && on,
                        onClick: () => act(svc, "restart"),
                        modifier: { weight: 1 }
                    }),
                    ctx.UI.Button({
                        text: "打开",
                        enabled: !!svc.url,
                        onClick: () => openUrl(svc),
                        modifier: { weight: 1 }
                    }),
                    ctx.UI.Button({
                        text: "日志",
                        onClick: () => viewLog(svc),
                        modifier: { weight: 1 }
                    }),
                    ctx.UI.IconButton({
                        icon: "Delete",
                        onClick: () => removeSvc(svc)
                    })
                ]),

                svc.autostart ? ctx.UI.Text({
                    text: "随 Operit2 自启",
                    fontSize: 10,
                    color: DIM,
                    padding: { top: 6 }
                }) : ctx.UI.Spacer({ height: 0 })
            ])
        ]);
    }

    const runningCount = services.filter(s => s.status === "running").length;

    const formBlock = showForm ? ctx.UI.Card({}, [
        ctx.UI.Column({ padding: 12 }, [
            ctx.UI.Text({ text: "注册新服务", fontSize: 14, fontWeight: "bold" }),
            ctx.UI.Spacer({ height: 8 }),
            ctx.UI.TextField({ value: fId, onValueChange: setFId, label: "ID", placeholder: "myapi" }),
            ctx.UI.TextField({ value: fName, onValueChange: setFName, label: "名称", placeholder: "我的服务" }),
            ctx.UI.TextField({ value: fPort, onValueChange: setFPort, label: "端口（0 = 无端口）", placeholder: "8080" }),
            ctx.UI.TextField({ value: fDir, onValueChange: setFDir, label: "工作目录", placeholder: "/root/dev/xxx" }),
            ctx.UI.TextField({ value: fCmd, onValueChange: setFCmd, label: "启动命令", placeholder: "./run.sh" }),
            ctx.UI.TextField({ value: fStop, onValueChange: setFStop, label: "停止命令（可空）", placeholder: "./stop.sh" }),
            ctx.UI.TextField({ value: fDesc, onValueChange: setFDesc, label: "描述", placeholder: "一句话说明" }),
            ctx.UI.Row({ verticalAlignment: "center", padding: { top: 8 } }, [
                ctx.UI.Switch({ checked: fAuto, onCheckedChange: setFAuto }),
                ctx.UI.Text({ text: "  随 Operit2 自启", fontSize: 12 })
            ]),
            ctx.UI.Row({ padding: { top: 10 } }, [
                ctx.UI.Button({
                    text: busyId === "__form__" ? "提交中…" : "注册",
                    enabled: busyId !== "__form__",
                    onClick: submitRegister,
                    modifier: { weight: 1 }
                }),
                ctx.UI.Button({
                    text: "取消",
                    onClick: () => setShowForm(false),
                    modifier: { weight: 1 }
                })
            ])
        ])
    ]) : ctx.UI.Spacer({ height: 0 });

    const body = services.length > 0
        ? services.map(svc => ctx.UI.Column({ padding: { bottom: 10 } }, [card(svc)]))
        : [ctx.UI.Card({}, [
            ctx.UI.Column({ padding: 16 }, [
                ctx.UI.Text({
                    text: loaded ? "注册表是空的。点下面「＋ 注册服务」加第一个。" : "正在读取…",
                    fontSize: 12,
                    color: DIM
                })
            ])
        ])];

    return ctx.UI.LazyColumn({}, [
        // 顶栏
        ctx.UI.Row({ padding: 12, verticalAlignment: "center" }, [
            ctx.UI.Column({}, [
                ctx.UI.Text({ text: "服务中枢", fontSize: 18, fontWeight: "bold" }),
                ctx.UI.Text({
                    text: runningCount + " / " + services.length + " 运行中",
                    fontSize: 11,
                    color: DIM
                })
            ]),
            ctx.UI.Spacer({}),
            ctx.UI.IconButton({ icon: "Refresh", onClick: refresh }),
            ctx.UI.IconButton({
                icon: showForm ? "Close" : "Add",
                onClick: () => setShowForm(!showForm)
            })
        ]),

        msg ? ctx.UI.Card({ background: "#1f2937" }, [
            ctx.UI.Text({ text: msg, fontSize: 11, padding: 8 })
        ]) : ctx.UI.Spacer({ height: 0 }),

        ctx.UI.Spacer({ height: 8 }),

        ...body,

        formBlock,

        ctx.UI.Text({
            text: "注册表 " + HUB_PATH_HINT,
            fontSize: 9,
            color: DIM,
            padding: { left: 12, top: 8, bottom: 20 }
        })
    ]);
}

const HUB_PATH_HINT = "artex_hub/services.json";

exports.default = Screen;
