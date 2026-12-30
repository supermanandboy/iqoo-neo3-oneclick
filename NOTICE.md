# NOTICE / 第三方来源与许可证

本仓库中 **本项目自研** 的代码位于：

- `app/src/main/java/com/pdroot/app/MainActivity.java`（基于原 `amm` 工具反编译逻辑重写：界面布局、进度引擎、日志落盘、Shizuku 调度）
- `app/src/main/res/`（XML 布局与 drawable：渐变背景、按钮、卡片、进度条、配色）
- `app/src/main/AndroidManifest.xml`
- `app/src/main/java/com/pdroot/app/LogProvider.java`
- `build.ps1`、`docs/`
- `assets/ksu_boot.sh`（在原工具脚本基础上修改：`PKG="$PKG"` 修复、`start_ksud()`、`install_sufix()`、`step` 进度标记）

以上采用 **Apache-2.0** 许可证。

## 上游 / 第三方内容

| 路径 | 来源 | 许可证 | 说明 |
| --- | --- | --- | --- |
| `app/src/main/java/rikka/shizuku/` | [RikkaApps/Shizuku-API](https://github.com/RikkaApps/Shizuku-API) | Apache-2.0 | 同源编译源码；`Shizuku.newProcess` 由 `private` 改为 `public` 以便主界面直接调用 |
| `app/src/main/java/rikka/sui/` | [RikkaApps/Shizuku-API](https://github.com/RikkaApps/Shizuku-API) | Apache-2.0 | 同上 |
| `app/src/main/java/moe/shizuku/api/` | [RikkaApps/Shizuku-API](https://github.com/RikkaApps/Shizuku-API) | Apache-2.0 | 同上 |
| `app/src/main/aidl/moe/shizuku/server/` | [RikkaApps/Shizuku-API](https://github.com/RikkaApps/Shizuku-API) | Apache-2.0 | 同上 |
| `app/src/main/java/androidx/annotation/` | 本地编译期 stub（`@NonNull` / `@Nullable` / `@RestrictTo`） | Apache-2.0 | 仅注解声明 |
| `app/framework-aidl/` | Android framework parcelable AIDL stub | Apache-2.0 | 编译期依赖 |
| `assets/*.sh`（除 `ksu_boot.sh` 外） | 原 `amm` 工具（`com.pdroot.app` v3.3）自带设备端脚本 | 归原作者所有 | 仅作互操作与审计保留，本项目未主张版权 |

## 运行时不包含在本仓库中的组件

以下为设备端运行时依赖或第三方二进制，**本仓库不包含**：

- **Shizuku**（`moe.shizuku.privileged.api`，13.x）— Apache-2.0
- **SukiSU Ultra / KernelSU**（`com.sukisu.ultra`，v4.3.0-r2，KernelSU-lkm UAPI 6）— GPL-3.0
- **GhostLock / `su2` / `t98260` / `ghostlock_pd1981`** — 由原 `amm` 工具打包的第三方临时 root 载荷，归原作者所有
- **内核模块** `ksu_tpl.ko`、`ksu_uapi_patched.ko`、`ksushim2_patched.ko`、`koreloc`、`su_bin`、`curl_static`、`sevenk_ksud` 等预编译二进制 — 由原 `amm` 工具打包，归各自作者所有

本仓库不包含任何第三方 APK、内核模块 `.ko`、预编译二进制、Android NDK、platform-tools 或签名私钥。
