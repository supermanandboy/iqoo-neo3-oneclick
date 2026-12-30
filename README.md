# iQOO neo3 一键提权

面向 **iQOO Neo3（V1981A / PD1981 · Android 12 / SDK 31 · 内核 4.19.125-perf+）** 的手机端临时 Root 工具（`com.pdroot.app`，versionName 3.4 / versionCode 60）。

一键完成：**GhostLock 临时 root → 加载 KernelSU 内核模块 → 安装 ksud 与目录布局 → 写入 App Profile → 安装 su2 兼容包装 → 重启管理器 → 启动 ksud 守护进程**，全程带实时进度条、当前任务提示与自动落盘日志。

> **免责声明**：本项目仅用于自有设备的内核安全研究与可审计复现。所有提权效果均为内存态，**重启即失效**；不修改 `/boot`、不解锁 Bootloader、不刷写分区。请在理解风险后自行使用。

---

## 本次更新（v3.4，2026-12-31）

| 更新项 | 说明 |
| --- | --- |
| **界面重制** | 由原版的代码拼控件改为 XML 布局：深蓝渐变背景、卡片式状态区、蓝紫渐变主按钮、胶囊功能键、圆角渐变进度条、独立日志卡片，按钮带按下/禁用态 |
| **去掉开局强制 5 秒公告** | `NoticeActivity`（WebView 加载 `notice.html` 的 5 秒倒计时）不再作为启动入口，启动入口直接是 `MainActivity`，打开即用 |
| **实时进度条 + 当前任务** | 新增进度引擎（阶段区间 + 平滑推进）；`ksu_boot.sh` 新增 11 个 `step` 标记，App 实时解析 `##STEP|标签`，显示「⑥ 加载 KSU · 当前任务：安装 ksud 与目录布局」级别的提示 |
| **日志自动落盘** | 每次「一键提权 / 只取 root / 换管理器」自动把完整日志保存到 `Download/iQOO neo3一键提权/<任务>_yyyyMMdd_HHmmss.txt`（MediaStore Downloads，失败回退应用专属目录）；「分享日志」也另存同目录 |
| **改名** | 桌面应用名、标题栏、关于弹窗、日志头统一改为 **iQOO neo3一键提权** |
| **一键流程补上 ksud** | `ksu_boot.sh` 收尾新增 `start_ksud()`：`setsid ksud temporary-root watch` + `ksud services`（可选 `KSU_POSTFS=1` 执行 `post-fs-data`） |
| **App Profile 修复** | `PKG="$PKG" sh fix_profiles.sh`，修复原来 `set -u` 下 `PKG: parameter not set` 导致自检整段被跳过的问题 |
| **模块 WebUI 修复（Device Faker `ERR_INVALID_RESPONSE`）** | 新增 `install_sufix()`：把 ghostlock `su2` 换成兼容包装，过滤 libsu 协议里的重复 UUID 哨兵行（详见 [docs/WEBUI_FIX.md](docs/WEBUI_FIX.md)） |

### 更早的改动（v3.3 补丁版）

- `amm` 原版一键流程只做提权与模块对齐，**不启动 ksud**，且 `fix_profiles.sh` 因 `PKG` 未导出而中途异常退出 —— 已在 `ksu_boot.sh` 修复。
- 新增 `install_sufix()` 解决 SukiSU 管理器 `SuFile` 读取模块 `webroot` 失败（`FileNotFoundException` → WebView `ERR_INVALID_RESPONSE`）的问题。

---

## 工作流程

```
点击「一键：取 root + 加载 KSU」
        │
        ▼
① 上传工具资产（Shizuku shell → /data/local/tmp）
② 检查临时 root（已有 su2 则跳过 exploit）
③ 等待系统稳定（uptime ≥ 90s 且负载回落）
④ 运行 GhostLock exploit（最长约 200 秒）→ ROOT5_OK
⑤ 验证临时 root（su2 -c id == uid=0）
⑥ 加载 KernelSU（ksu_boot.sh，11 个 step 实时回传进度）
     准备环境 → 卸载旧模块 → insmod ksu_tpl.ko → koreloc 重定位
     → insmod → 安装 ksud/目录布局 → 写 App Profile 与 su 兼容
     → 安装 su2 兼容包装（sufix）→ 重启管理器 → 自检 → 启动 ksud
⑦ 完成 100%，打开 SukiSU 即可看到内核模块与模块 WebUI
```

- **Shizuku**：App 通过 `Shizuku.newProcess` 在 `uid=2000(shell)` 下执行脚本、逐行读取输出（`rikka.shizuku` 为同源 Shizuku-API 源码）。
- **进度**：`ksu_boot.sh` 的 `step "标签"` 输出 `##STEP|标签`，`MainActivity` 的 `onKsuStep()` 解析后刷新「当前任务」并推进进度条。
- **日志**：界面实时显示；每次任务结束自动写入 `Download/iQOO neo3一键提权/`，可随时「分享日志」。

---

## 目录结构

```
app/src/main/java/com/pdroot/app/    MainActivity（界面/进度/日志/Shizuku 调度）、LogProvider
app/src/main/res/                    XML 布局、渐变背景、按钮/卡片/进度条 drawable、配色
app/src/main/AndroidManifest.xml     清单（versionCode 60 / versionName 3.4）
app/src/main/java/rikka/…            Shizuku-API 同源源码（Apache-2.0，见 NOTICE）
app/framework-aidl/                  AIDL 依赖的 framework stub
assets/*.sh                          设备端运行脚本（ksu_boot.sh 为本项目修改版）
docs/CHANGELOG.md                    版本更新记录
docs/WEBUI_FIX.md                    模块 WebUI 打不开的根因与修复原理
build.ps1                            本地构建脚本（无需 Gradle）
```

> 仓库**不包含**二进制资产（`ksud`、`ksu_tpl.ko`、`ksu_uapi_patched.ko`、`ksushim2_patched.ko`、`koreloc`、`su_bin`、`ghostlock_pd1981`、`curl_static`、`t98260` 等第三方/预编译文件），也不包含签名私钥与 APK 产物。构建前请把完整 `assets/` 解包进 `./assets`（或设置 `IQOO_ASSETS`）。

---

## 构建

仅需 Windows + PowerShell 5.1，无需 Android Studio / Gradle。

### 工具链布局（默认 `./toolchain`，可用环境变量覆盖）

```
toolchain/
├── jdk/jdk-17.0.21.1+2/            # Microsoft JDK 17
├── buildtools/android-15/          # aapt2, aapt, aidl, d8, zipalign, apksigner
└── platform/android-35/android.jar
```

| 环境变量 | 作用 |
| --- | --- |
| `IQOO_TOOLCHAIN` | 工具链根目录（默认 `.\toolchain`） |
| `IQOO_JDK` / `IQOO_BUILDTOOLS` / `IQOO_ANDROID_JAR` | 单独覆盖 JDK / build-tools / android.jar |
| `IQOO_ASSETS` | 完整资产目录（默认 `.\assets`，仅含脚本时也可编过，但缺失二进制无法正常使用） |
| `IQOO_KEYSTORE` / `IQOO_KEYSTORE_PASS` / `IQOO_KEY_ALIAS` | 正式签名；未设置时在 `build\debug.jks` 自动生成调试签名（已 gitignore） |

### 构建命令

```powershell
$env:IQOO_ASSETS = 'D:\full-assets'        # 可选：指向完整 assets
.\build.ps1
```

流程：`aapt2 compile → aapt2 link → aidl → javac → d8 → jar uf → zipalign → apksigner`，产物为 `iQOO-neo3-oneclick.apk`（`com.pdroot.app`，minSdk 24 / targetSdk 28）。

---

## 使用

1. 安装并启动 **Shizuku**（本机 13.x，可用 `libshizuku.so` 原生启动，免无线调试）。
2. 打开 App → 点「Shizuku 授权」，弹窗选「始终允许」。
3. 点「一键：取 root + 加载 KSU」，等待进度到 100%（期间不要操作手机，尤其 exploit 阶段）。
4. 打开 **SukiSU Ultra**（v4.3.0-r2）→ 模块 → 任一模块「打开」，WebUI 应正常加载。
5. 日志在 `Download/iQOO neo3一键提权/`；每次重启后需重新点一次「一键」。

> 本工具与 `debug.jks` 之外的签名不兼容：若安装过其它签名的 `com.pdroot.app`，需先卸载再装（会清掉 Shizuku 授权）。

---

## 已知限制

- 仅针对 iQOO Neo3（V1981A / PD1981）验证；其它机型脚本可能不适用。
- 临时 root 为内存态，重启失效；`KSU_POSTFS` 默认关闭（`post-fs-data` 有框架重启、掉临时 root 的风险）。
- SukiSU 首页「SuperUser 0」为空列表显示问题为管理器自身 UI 现象，不影响 App Profile 授权与模块功能。
- 仓库不含预编译二进制与 APK，仅供审计、复现与二次开发。

---

## 致谢与第三方来源

见 [NOTICE.md](NOTICE.md)。核心依赖：**RikkaApps/Shizuku-API**（Apache-2.0）、**KernelSU / SukiSU Ultra**（GPL-3.0）、以及原 `amm` 工具自带的设备端运行脚本与二进制。

## License

本项目自研代码采用 **Apache-2.0**；第三方文件遵循各自许可证（见 NOTICE.md）。
