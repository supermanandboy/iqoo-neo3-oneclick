#!/system/bin/sh
devline() {
    echo "[dev] $(getprop ro.product.brand) $(getprop ro.product.model) · $(getprop ro.product.device) · Android $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk)) · $(uname -r)"
}

devline

# ---- 先保证有临时 root：一键卡在「等系统稳定」的机器靠这里绕过去 ----
_apkf=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$_apkf" ] && ! { [ -x /data/local/tmp/su2 ] && [ "$(/data/local/tmp/su2 -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ]; }; then
    unzip -p "$_apkf" assets/fastroot.sh > /data/local/tmp/fastroot.sh 2>/dev/null
    chmod 0755 /data/local/tmp/fastroot.sh 2>/dev/null
    [ -s /data/local/tmp/fastroot.sh ] && sh /data/local/tmp/fastroot.sh 2>&1
fi
MGR=$(pm list packages -U 2>/dev/null | grep -E 'sukisu|kernelsu' | sed -n 's/.*uid:\([0-9]*\).*/\1/p' | head -1)
PKG=bin.mt.plus
OU=$(pm list packages -U 2>/dev/null | grep -F "package:$PKG " | sed -n 's/.*uid:\([0-9]*\).*/\1/p' | head -1)
NL=$(ls -d /data/app/*/com.sukisu*/lib/arm64 2>/dev/null | head -1)
echo "shell uid=$(id -u) ctx=$(cat /proc/self/attr/current 2>/dev/null)"
echo "mgr=$MGR target=$OU nl=$NL"
# 管理器自带的那几个 .so 里，ksud 那个约 6MB，用 --version 认出来
PKCLI=""
for f in "$NL"/*.so; do
    v=$("$f" --version 2>&1 | head -1)
    case "$v" in
        ksud*) PKCLI="$f"; echo "找到管理器 ksud: $f -> $v";;
    esac
done
echo "PATH=$PATH"
echo "which su: $(which su 2>&1)"
echo "常见 su 位置: $(ls -l /system/bin/su /system/xbin/su /sbin/su /debug_ramdisk/su /data/adb/ksu/bin/su 2>&1 | tr '\n' ' ')"
echo "ksu bin: $(ls -l /data/adb/ksu/bin 2>&1 | tr '\n' ' ')"
J='{"name":"'"$PKG"'","currentUid":'"$OU"',"allowSu":false,"rootUseDefault":true,"rootTemplate":null,"uid":0,"gid":0,"groups":[],"capabilities":[],"context":"u:r:ksu:s0","namespace":0,"nonRootUseDefault":true,"umountModules":true,"rules":"","flags":1}'
echo "caps: $(grep -m1 CapEff /proc/self/status) seccomp: $(grep -m1 Seccomp: /proc/self/status)"
echo "写 /system/bin: $( (touch /system/bin/.wt 2>&1 && rm -f /system/bin/.wt && echo 可写) || echo 只读)"
echo "写 /system_ext/bin: $( (touch /system_ext/bin/.wt 2>&1 && rm -f /system_ext/bin/.wt && echo 可写) || echo 只读)"
mkdir -p /data/local/tmp/mnttest 2>/dev/null
echo "tmpfs 试探: $(mount -t tmpfs tmpfs /data/local/tmp/mnttest 2>&1 && echo OK && umount /data/local/tmp/mnttest 2>/dev/null)"
echo "---- 用 /data/adb/ksud 跑 ----"
O=$(/data/adb/ksud temporary-root apply "$MGR" keep false "$J" 2>&1); echo "rc=$? out=$O"
if [ -n "$PKCLI" ]; then
    echo "---- 用管理器自带的那个跑（root 身份）----"
    O=$("$PKCLI" temporary-root apply "$MGR" keep false "$J" 2>&1); echo "rc=$? out=$O"
fi
if [ -n "$PKCLI" ]; then
    echo "---- 管理器 ksud 自己起 su ----"
    O=$("$PKCLI" debug su -c 'id -u' 2>&1 | head -3); echo "rc=$? out=$O"
fi
echo "uid 记档: $(cat /data/local/tmp/.ksu_mgr_uid 2>/dev/null || echo 无)"
echo "kernelsu refcnt: $(awk '/^kernelsu /{print $3}' /proc/modules 2>/dev/null)"
if [ -n "$PKCLI" ]; then
    echo "---- 模拟管理器进程（uid $MGR）执行自带 ksud ----"
    echo "  A: $(/data/adb/ksud su "$MGR" sh -c "id -u" 2>&1 | head -2 | tr '\n' ' ')"
    echo "  B: $(/data/adb/ksud su "$MGR" sh -c "$PKCLI temporary-root status" 2>&1 | head -3 | tr '\n' ' ')"
    echo "  C: $(/data/local/tmp/su2 "$MGR" sh -c "id -u" 2>&1 | head -2 | tr '\n' ' ')"
fi
if [ -n "$PKCLI" ]; then
    echo "---- debug su 用法 ----"
    "$PKCLI" debug su --help 2>&1 | head -14
    echo "  试跑1: $("$PKCLI" debug su id -u 2>&1 | head -2 | tr '\n' ' ')"
    echo "  试跑2: $("$PKCLI" debug su 0 id -u 2>&1 | head -2 | tr '\n' ' ')"
fi
BB=/data/adb/ksu/bin/busybox
[ -x "$BB" ] || BB=$(command -v busybox)
echo "---- 管理器 nativeLibraryDir ----"
ls -la "$NL" 2>&1 | head -12
if [ -n "$PKCLI" ]; then
    if [ -e "$NL/libksud.so" ]; then
        echo "  libksud.so 存在: $(ls -l "$NL/libksud.so" 2>&1)"
    else
        echo "  libksud.so 不存在 -> 建立链接"
        ln -sf "$PKCLI" "$NL/libksud.so" 2>&1 && echo "  ln ok: $(ls -l "$NL/libksud.so" 2>&1)"
        if [ ! -e "$NL/libksud.so" ]; then
            cp -f "$PKCLI" "$NL/libksud.so" 2>&1 && echo "  cp ok: $(ls -l "$NL/libksud.so" 2>&1)"
        fi
    fi
    if [ -e "$NL/libksud.so" ]; then
        echo "  直接跑 libksud: $("$NL/libksud.so" --version 2>&1 | head -2 | tr '\n' ' ')"
        echo "  libksud status: $("$NL/libksud.so" temporary-root status 10015 2>&1 | head -3 | tr '\n' ' ')"
    fi
fi
install_wrapper() {
    [ -n "$PKCLI" ] || return 0
    TGT=$(readlink -f "$PKCLI" 2>/dev/null)
    [ -f "$TGT" ] || return 0
    touch /data/local/tmp/libksud_calls.log /data/local/tmp/libksud_err.log 2>/dev/null
    chmod 666 /data/local/tmp/libksud_calls.log /data/local/tmp/libksud_err.log 2>/dev/null
    W=$NL/libksud.so
    grep -qE '^#PROBE[34]' "$W" 2>/dev/null && { echo "  探针已是新版（保留，不覆盖）"; return 0; }
    rm -f "$W" 2>/dev/null
    cat > "$W" <<WRAP
#!/system/bin/sh
#PROBE3
REAL="$TGT"
L=/data/local/tmp/libksud_calls.log
E=/data/local/tmp/libksud_err.log
echo "\$(date +%H:%M:%S) uid=\$(id -u) \$*" >> "\$L" 2>/dev/null
case "\$1 \$2" in
    "debug su")
        if [ ! -e /data/local/tmp/.no_shim ]; then
            echo "\$(date +%H:%M:%S) shim -> /system/bin/sh" >> "\$L" 2>/dev/null
            exec /system/bin/sh
        fi
        ;;
esac
[ -w "\$E" ] && exec 2>> "\$E"
exec "\$REAL" "\$@"
WRAP
    chmod 0755 "$W" 2>/dev/null
    chmod 666 /data/local/tmp/libksud_calls.log /data/local/tmp/libksud_err.log 2>/dev/null
    echo "  探针: $(ls -l "$W" 2>&1)"
    echo "  探针内容: $(head -4 "$W" 2>&1 | tr '\n' '|')"
}
install_wrapper
echo "---- 内核是否认这个 uid 为管理器 ----"
echo "  root debug info: $("$PKCLI" debug info 2>&1 | head -6 | tr '\n' ' ')"
if [ -n "$BB" ]; then
    echo "  uid $MGR debug info: $("$BB" setuidgid "$MGR" "$PKCLI" debug info 2>&1 | head -6 | tr '\n' ' ')"
    echo "  uid $MGR debug su:   $("$BB" setuidgid "$MGR" "$PKCLI" debug su 2>&1 | head -3 | tr '\n' ' ')"
fi
echo "  set-manager 试: $("$PKCLI" debug set-manager com.sukisu.ultra 2>&1 | head -3 | tr '\n' ' ')"
if [ -n "$BB" ]; then
    echo "  set 后 uid $MGR info: $("$BB" setuidgid "$MGR" "$PKCLI" debug info 2>&1 | head -6 | tr '\n' ' ')"
fi
chmod 666 /data/local/tmp/libksud_calls.log /data/local/tmp/libksud_err.log 2>/dev/null
echo "--- 复现管理器调用（debug su，抓 stderr）---"
if [ -n "$PKCLI" ]; then
    printf 'id -u\n' > /data/local/tmp/.dsu.in
    if [ -n "$BB" ]; then
        "$BB" setuidgid "$MGR" "$PKCLI" debug su < /data/local/tmp/.dsu.in > /data/local/tmp/.dsu.out 2> /data/local/tmp/.dsu.err
        echo "  uid $MGR: rc=$? out=$(head -c 200 /data/local/tmp/.dsu.out 2>/dev/null | tr '\n' ' ') err=$(head -c 500 /data/local/tmp/.dsu.err 2>/dev/null | tr '\n' ' ')"
    else
        echo "  busybox 缺失，跳过"
    fi
    "$PKCLI" debug su < /data/local/tmp/.dsu.in > /data/local/tmp/.dsu.out 2> /data/local/tmp/.dsu.err
    echo "  root:     rc=$? out=$(head -c 200 /data/local/tmp/.dsu.out 2>/dev/null | tr '\n' ' ') err=$(head -c 500 /data/local/tmp/.dsu.err 2>/dev/null | tr '\n' ' ')"
    rm -f /data/local/tmp/.dsu.in /data/local/tmp/.dsu.out /data/local/tmp/.dsu.err
fi
echo "  selinux: $(getenforce 2>&1) ctx=$(cat /proc/self/attr/current 2>/dev/null)"
echo "  dmesg ksu: $(timeout 3 dmesg 2>/dev/null | grep -iE 'ksu|grant|escape|allow root' | tail -10 | tr '\n' '|')"
echo "--- libsu 握手测试（管理器真正做的那步）---"
if [ -n "$PKCLI" ] && [ -n "$BB" ]; then
    printf 'echo SHELL_TEST\nid\n' > /data/local/tmp/.hs.in
    "$BB" setuidgid "$MGR" "$NL/libksud.so" debug su < /data/local/tmp/.hs.in > /data/local/tmp/.hs.out 2> /data/local/tmp/.hs.err
    echo "  shim: rc=$? out=[$(head -c 300 /data/local/tmp/.hs.out 2>/dev/null | tr '\n' ';')] err=[$(head -c 200 /data/local/tmp/.hs.err 2>/dev/null | tr '\n' ';')]"
    printf 'echo SHELL_TEST\nid\n' > /data/local/tmp/.hs.in
    "$BB" setuidgid "$MGR" "$PKCLI" debug su < /data/local/tmp/.hs.in > /data/local/tmp/.hs2.out 2> /data/local/tmp/.hs2.err
    echo "  原版: rc=$? out=[$(head -c 300 /data/local/tmp/.hs2.out 2>/dev/null | tr '\n' ';')] err=[$(head -c 200 /data/local/tmp/.hs2.err 2>/dev/null | tr '\n' ';')]"
    rm -f /data/local/tmp/.hs.in /data/local/tmp/.hs.out /data/local/tmp/.hs.err /data/local/tmp/.hs2.out /data/local/tmp/.hs2.err
fi
echo "  kernel log: $(logcat -b kernel -d -t 300 2>/dev/null | grep -iE 'ksu|allow root|escape' | tail -10 | tr '\n' '|')"
echo "  kmsg: $(timeout 2 cat /dev/kmsg 2>/dev/null | grep -aiE 'ksu|allow root|escape' | tail -10 | tr '\n' '|')"
echo "--- 内核 su 兼容（sucompat，内核 execve hook 接管 /system/bin/su）---"
echo "  feature get: $($PKCLI feature get su_compat 2>&1 | tr '\n' ' ')"
echo "  feature set 1: $($PKCLI feature set su_compat 1 2>&1 | tr '\n' ' ')"
echo "  /system/bin/su: 文件=$([ -e /system/bin/su ] && echo 有 || echo 无) 可执行=$([ -x /system/bin/su ] && echo 是 || echo 否)"
if [ -n "$MGR" ]; then
    "$BB" setuidgid "$MGR" /system/bin/su -c 'id' > /data/local/tmp/.sc.out 2> /data/local/tmp/.sc.err
    echo "  以 $MGR 跑 su -c id: rc=$? out=[$(head -c 200 /data/local/tmp/.sc.out 2>/dev/null | tr '\n' ';')] err=[$(head -c 200 /data/local/tmp/.sc.err 2>/dev/null | tr '\n' ';')]"
    rm -f /data/local/tmp/.sc.out /data/local/tmp/.sc.err
fi
echo "--- libksud 调用记录 ---"
tail -20 /data/local/tmp/libksud_calls.log 2>/dev/null
echo "--- libksud 错误输出 ---"
tail -20 /data/local/tmp/libksud_err.log 2>/dev/null
echo "--- sulog（内核授权记录）---"
ls -la /data/adb/ksu/log 2>&1 | head -8
LOGF=$(ls -t /data/adb/ksu/log/sulog-*.log 2>/dev/null | head -1)
[ -n "$LOGF" ] || LOGF=$(ls -t /data/adb/ksu/log/*.log 2>/dev/null | head -1)
if [ -n "$LOGF" ]; then
    echo "  newest: $LOGF"
    tail -n 40 "$LOGF"
else
    echo "  没有 sulog 文件"
fi
echo "--- 保存 profile 相关 logcat（整段缓冲）---"
logcat -d -t 6000 2>/dev/null | grep -iE 'AppProfile|allowSu|temporary-root|TemporaryRoot|KsuCli|ksud::cli|NotManager|root required' | tail -50
echo "--- 管理器相关 logcat ---"
logcat -d -t 800 2>/dev/null | grep -iE 'sukisu|SuperUser|KsuCli|TemporaryRoot|libsu|kernelsu' | grep -viE 'BufferQueue|OpenGL' | tail -n 50
echo "--- 模块参数（.ko 里发现的隐藏开关）---"
ls /sys/module/kernelsu/parameters/ 2>/dev/null | while IFS= read -r pn; do
    echo "  $pn = $(cat "/sys/module/kernelsu/parameters/$pn" 2>&1)"
done
for pn in ioctl_mask hook_mask install_enable install_allow_app ioctl_allow_extended ksu_root_mode ksu_skip_seccomp ksu_skip_groups ksu_skip_domain manager_uid; do
    f=/sys/module/kernelsu/parameters/$pn
    [ -f "$f" ] || { echo "  $pn: 无此参数"; continue; }
    v=$(cat "$f" 2>&1)
    echo "$v" > "$f" 2>/dev/null && echo "  $pn=$v 可写" || echo "  $pn=$v 只读"
done
echo "--- 管理器进程有没有拿到驱动 fd ---"
MPID=$(pidof com.sukisu.ultra 2>/dev/null | tr ' ' '\n' | head -1)
echo "  pid=$MPID"
[ -n "$MPID" ] && ls -l "/proc/$MPID/fd" 2>/dev/null | grep -iE 'ksu|anon_inode' | head -8
[ -n "$MPID" ] && grep -m1 -E 'Seccomp|NoNewPrivs' "/proc/$MPID/status" 2>/dev/null
echo "  dmesg 参数: $(timeout 3 dmesg 2>/dev/null | grep -aiE 'ioctl_mask|hook_mask|install_enable|skip_seccomp|root_mode' | tail -6 | tr '\n' '|')"

echo
echo "════════ 融合自检（status / audit / check_app_root）════════"
D=/data/local/tmp
_APK=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
echo "APK: ${_APK:-未找到}"
for _n in amm_lib.sh status.sh audit_root.sh check_app_root.sh iqoo_root.sh; do
    if [ -n "$_APK" ] && unzip -p "$_APK" "assets/$_n" > "$D/.$_n" 2>/dev/null && [ -s "$D/.$_n" ]; then
        mv -f "$D/.$_n" "$D/$_n"; chmod 755 "$D/$_n"; echo "  got $_n ($(wc -c < "$D/$_n") B)"
    else
        echo "  !! 取不到 $_n"
    fi
done
{
  echo "===== status.sh ====="; sh "$D/status.sh" 2>&1
  echo "===== audit_root.sh ====="; sh "$D/audit_root.sh" 2>&1
  echo "===== check_app_root.sh 管理器 ====="; sh "$D/check_app_root.sh" "$(manager_pkg 2>/dev/null || echo me.weishu.kernelsu)" 2>&1
  echo "===== check_app_root.sh 本工具 ====="; sh "$D/check_app_root.sh" com.pdroot.app 2>&1
} | tee "$D/amm_status.log"
echo "融合自检日志: $D/amm_status.log $(wc -c < "$D/amm_status.log" 2>/dev/null) B"
echo "--- 融合提权链（iqooksu 7.1）---"
for _a in t98260 su_bin preload.so libdroid.so escalate_233.so; do
    printf '  %s=%s' "$_a" "$(unzip -l "$_APK" 2>/dev/null | awk -v n="assets/$_a" '$NF==n{print $1}')"
done; echo
echo "  本机内核 $(uname -r) -> KMI $(uname -r | grep -o 'android[0-9]*' | head -1)-$(uname -r | cut -d. -f1-2)"
echo "  su2 客户端: $([ -x /data/local/tmp/su2 ] && echo "/data/local/tmp/su2 -> $(/data/local/tmp/su2 -c 'id -u' 2>/dev/null)" || echo 无)"
echo "  执行入口: sh /data/local/tmp/iqoo_root.sh（或点「一键」，ksu_boot.sh 会自动转过去）"

# ---- 面具扫描 + 手动切换说明 ----
_apkm=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$_apkm" ]; then
    for _a in manager_scan.sh sevenk_adopt.sh; do
        unzip -p "$_apkm" "assets/$_a" > "/data/local/tmp/$_a" 2>/dev/null
        chmod 0755 "/data/local/tmp/$_a" 2>/dev/null
    done
fi
echo ""
echo "======== 面具扫描 ========"
if [ -s /data/local/tmp/manager_scan.sh ]; then
    sh /data/local/tmp/manager_scan.sh 2>&1
else
    echo "取不到 manager_scan.sh"
fi
echo ""
echo "手动切换：把包名写进 /sdcard/amm_mgr.txt（一行，或用 manager_scan.sh --pin 编号），"
echo "          再点「一键」或「换管理器」即按它加载 manager_uid。"
echo "当前钉子：$(cat /sdcard/amm_mgr.txt /data/local/tmp/.ksu_mgr_pkg 2>/dev/null | tr '\n' ' ')"
