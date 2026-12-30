# 更新记录

## v3.4（2026-12-31）— 界面重制与体验升级

- **界面重制**：由代码拼控件改为 XML 布局。深蓝渐变背景、卡片式状态区（Shizuku / 临时 root / 管理器状态灯）、蓝紫渐变主按钮、胶囊功能键、圆角渐变进度条、独立日志卡片、等宽字体时钟；按钮带按下与禁用态。
- **去掉开局 5 秒公告**：`NoticeActivity`（WebView 加载 `notice.html` 的 5 秒倒计时）不再作为启动入口，默认入口直接是 `MainActivity`，打开即用。
- **实时进度条 + 当前任务**：新增进度引擎（阶段区间 + 按预计耗时平滑推进）；`ksu_boot.sh` 新增 11 个 `step` 标记，App 解析 `##STEP|标签` 实时刷新「当前任务」：
  ① 上传工具资产 → ② 检查临时 root → ③ 等待系统稳定 → ④ GhostLock exploit → ⑤ 验证临时 root → ⑥ 加载 KSU（内部 11 个 step）→ ⑦ 收尾。
- **日志自动落盘**：每次「一键提权 / 只取 root / 换管理器」自动把完整日志保存到
  `Download/iQOO neo3一键提权/<任务>_yyyyMMdd_HHmmss.txt`（MediaStore Downloads；失败回退应用专属目录）；
  「分享日志」另存到同目录并在剪贴板给出路径。
- **改名**：应用标签、标题栏、关于弹窗、日志头统一为 **iQOO neo3一键提权**。
- **修复**：`onResume` 自动把日志滚动到底部。

## v3.3-r2 — 一键流程补齐与修复

- `ksu_boot.sh` 收尾新增 `start_ksud()`：检测 `/data/adb/ksud` 可执行 → `setsid ksud temporary-root watch`（已运行则跳过）→ `timeout 60 ksud services` → 可选 `KSU_POSTFS=1` 时 `post-fs-data` → 打印 ksud 进程。
- 修复 `fix_profiles.sh` 在 `ksu_boot.sh` 中被调用时 `PKG` 未导出导致 `set -u` 报 `PKG: parameter not set` 提前退出：改为 `PKG="$PKG" sh "$DIR/fix_profiles.sh"`。

## v3.3-r1 — 模块 WebUI 修复（Device Faker `ERR_INVALID_RESPONSE`）

- `ksu_boot.sh` 新增幂等的 `install_sufix()`（在重启管理器前执行）：把 `/data/local/tmp/su2` 备份为 `su2.real`，写入 shell 兼容包装，过滤 libsu 协议合并流中重复的 UUID 哨兵行。
- 详见 [WEBUI_FIX.md](WEBUI_FIX.md)。
