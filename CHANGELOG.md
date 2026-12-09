# 更新日志

面向使用者的变更记录。内部实现细节看 README 的「从旧版迁移」一节。

## v2.0.0

把「MCP 服务栈」升级成「所有终端服务的中枢」。旧脚本命令行完全兼容。

### 新增

- **`hub/hubctl.sh`** —— 注册表驱动的生命周期引擎
  - `scan` 输出带实时状态的 JSON
  - `do <id> start|stop|restart|toggle`
  - `add <json>` / `remove <id>` 管理注册表
  - `do-all-start` / `do-all-stop` 批量操作
- **侧边栏插件 `com.square.service_hub`** —— 服务面板
  - 每个服务一张卡片：状态灯、端口、PID、开关
  - 重启 / 打开 / 看日志 / 删除
  - 内置注册表单，加服务不用改代码
  - 随 Operit 启动自动拉起 `autostart` 服务
- **`scripts/start_all.sh`** 增加 `stop` 子命令，`status` 改成人读表格
- **`toolpkg/build.sh`** —— 从源码可重现地打出 `.toolpkg`，同一份源码体积和 sha256 不变

### 修复

- **端口探活全部失真。** 旧版在 proot 内读 `/proc/net/tcp` 会被拒，`curl` 又分不清「没开」和「开了但不收空包」。统一改成 socket `connect_ex`。
- **`pkill -f` 误杀调用者。** 旧版用 `pkill -f "sleep 3600"` 和 `pkill -f "xxx.sh"` 收尾，全命令行匹配会连带杀掉执行它的 shell。改成按端口反查 PID，只杀真正在听的那个进程。
- **停止命令打不中就停不掉。** 有些服务是 setsid 脱离的技术孤儿，pidfile 里没记账，只发信号打不到。加了端口反查兜底，日志会记 `port still up after stop_cmd`。
- **自愈钩子的 `/dev/tcp` 在非 bash 下不存在。** 旧版 `(echo > /dev/tcp/...)` 在 dash/busybox 里永久失败，导致每次开 shell 都白拉一遍。改成走 `hubctl probe`。

### 变更

- 端口清单从三处（`SERVICES` 表、`~/.bashrc` 硬编码、README 表格）收敛到 `services.json` 一处。
- 服务范围从「stdio MCP」扩到「任意端口服务」。
- `scripts/start_mcp.sh` 退化为兼容层：保留原命令行，内部把老服务表翻译成注册表记录。

### 已知边界

- 无端口的服务靠 pidfile 判活，自己 daemon 化脱离父进程的会误判。
- 多 Operit 身份共用一个 `hubctl.sh` 时要分别设 `HUB_ROOT`。

## v1.0.0

初始版本：supergateway 桥接 + 统一启动脚本 + shell 自愈钩子。只覆盖 stdio MCP 服务。
