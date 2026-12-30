# 模块 WebUI 打不开（`ERR_INVALID_RESPONSE`）的根因与修复

> 设备：iQOO Neo3（V1981A / PD1981）· Android 12 / SDK 31 · 内核 4.19.125-perf+
> 管理器：SukiSU Ultra v4.3.0-r2（`com.sukisu.ultra`）· KernelSU-lkm 21000 / uapi 6

## 现象

在 SukiSU 管理器里进入 模块 → Device Faker → 「打开」，WebUI 显示：

```
https://mui.kernelsu.org/index.html
net::ERR_INVALID_RESPONSE
```

所有模块的 WebUI 都一样打不开。

## 排查

1. 以 root 检查：`/data/adb/modules/device_faker/webroot/index.html` **确实存在**（2935 B），`assets/` 也在。
2. 抓 logcat（管理器进程，SukiSU 的 `SuFilePathHandler`）：

   ```
   E SuFilePathHandler: Error opening the requested path: index.html
   E SuFilePathHandler: java.io.FileNotFoundException: No such file or directory:
       /data/adb/modules/device_faker/webroot/index.html
   ```

3. SukiSU 的 `SuFilePathHandler.handle()` 用 **libsu** 的 `SuFile` / `SuFileInputStream` 经 root shell 读文件；读失败 → WebView 收到空响应 → `ERR_INVALID_RESPONSE`。
4. 抓 `/data/local/tmp/su_io.log`（ghostlock `su2` 的 I/O 日志）对照：
   - 管理器（uid 11928）经 `Runtime.exec("su")` → 内核 sucompat 钩子把 `/system/bin/su` 指到 `/data/local/tmp/su2` → ghostlock `su2` P 模式 → `@ghostlock_su` 守护进程 fork 出 root `sh`；
   - 这条通道的 root `sh` 把 **0/1/2 全部接到同一个 socket**（stderr 并入 stdout），客户端也只把 socket 数据写回 fd1；
   - libsu 每条命令的协议是 `echo <UUID>; echo <UUID> >&2; echo $__RET`，正常应只有一行 UUID 后跟退出码；
   - 合并流里出现 **两行连续 UUID**（stdout 一行 + stderr 一行），`JobTask` 解析退出码时把第二行 UUID 当整数 → `NumberFormatException` → 恒返回 `code=1`；
   - 于是 `SuFile.canRead()`（执行 `[ -r 文件 ]`）恒为 false，真实可读的文件全被报成 `FileNotFoundException`。
   - 同一原因也导致超级用户列表空白、保存 App Profile 失败。

## 修复：`install_sufix()`

`assets/ksu_boot.sh` 在「重启管理器」之前调用（幂等，每次一键都会重装）：

1. 把原 `/data/local/tmp/su2`（ELF）备份为 `/data/local/tmp/su2.real`；
2. 把 `/data/local/tmp/su2` 换成 shell 包装：
   - 带 `-c` / `--daemon` / `--daemonize` 时原样 `exec su2.real "$@"`（amm 自己的提权、自检、exploit 流程不受影响）；
   - P 模式（管理器起 root shell）下把 `su2.real` 输出中**连续重复的 UUID 哨兵行**丢弃一行，其余内容原样输出。

```sh
"$REAL" "$@" | (
    last=""
    while IFS= read -r line || [ -n "$line" ]; do
        if [ "$line" = "$last" ]; then
            case "$line" in
                ????????-????-????-????-????????????) continue ;;
            esac
        fi
        printf '%s\n' "$line"
        last="$line"
    done
)
```

## 验证结果

- 一键完成后 `SUCOMPAT=ok`、`sufix 已安装`（`su2` 664 B 包装脚本、`su2.real` 1,229,032 B）、`ksud services rc=0`。
- SukiSU → 模块 → Device Faker → 打开：
  - 首页正常渲染（伪装应用 25、机型模板 3、模块版本 v1.7.0）；
  - 模板页列表正常；`su_io.log` 可见 `cat '/data/adb/modules/device_faker/webroot/assets/...'` 正常执行；
  - logcat 仅剩 `favicon.ico` 404（该文件本就不存在），无其它 `SuFile` 读取错误。
