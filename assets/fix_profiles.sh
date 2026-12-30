#!/system/bin/sh
#FIXPROF4
# fix_profiles.sh —— 把能想到的入口一次性全写上：
#   1) 打开内核 su 兼容特性（内核 execve("/system/bin/su") 直接接管提权）
#   2) 以内核认的管理器身份写 App Profile(allow_su)，让超级用户列表有内容
#   3) 用管理器 uid 实测内核 su 兼容，成功就留标记 .sucompat 给 libksud.so 探针用
#   4) 把「列表为什么空 / escape 有没有失败」的证据一次性落盘
set -u
K=/data/adb/ksud
DIR=/data/local/tmp
MGR_PKG=${KSU_MANAGER_PKG:-com.sukisu.nova}
SELF_PKG=com.pdroot.app
LOG=$DIR/fix_profiles.log

: > "$LOG" 2>/dev/null
chmod 666 "$LOG" 2>/dev/null

say() {
    echo "$*"
    echo "$*" >> "$LOG" 2>/dev/null
}
sect() {
    say ""
    say "=== $* ==="
}

uid_of() {
    _p=$1
    # 注意：pm/dumpsys 在 while read 循环里会抢 stdin，必须 </dev/null
    _u=$(pm list packages -U </dev/null 2>/dev/null | sed -n "s/.*package:${_p} uid:\([0-9][0-9]*\).*/\1/p" | head -n 1)
    [ -n "$_u" ] || _u=$(dumpsys package "$_p" </dev/null 2>/dev/null | sed -n 's/.*userId=\([0-9][0-9]*\).*/\1/p' | head -n 1)
    echo "$_u"
}

MU=$(uid_of "$MGR_PKG")
SELF=$(uid_of "$SELF_PKG")

# 降权执行：这台机器的 toybox 没编 setuidgid，得用 KSU 自带的 busybox applet，
# 否则每次 A/B 测试都只剩一句 "setuidgid: No such file or directory"。
_asuid() {  # _asuid <uid> <cmd...>
    _u=$1; shift
    if command -v setuidgid >/dev/null 2>&1; then
        timeout 20 setuidgid "$_u" "$@"
    elif [ -x /data/adb/ksu/bin/busybox ]; then
        timeout 20 /data/adb/ksu/bin/busybox setuidgid "$_u" "$@"
    elif [ -x /data/adb/ksu/bin/busybox.nosuid ]; then
        timeout 20 /data/adb/ksu/bin/busybox.nosuid setuidgid "$_u" "$@"
    else
        echo "no setuidgid applet on this device" >&2
        return 127
    fi
}

sect "身份"
say "manager($MGR_PKG)=$MU  self($SELF_PKG)=$SELF"
say "id: $(id 2>&1)"
say "manager_uid 参数: $(cat /sys/module/kernelsu/parameters/manager_uid 2>/dev/null || echo '(节点不存在)')"
say "debug info: $($K debug info 2>&1 | tr '\n' ' ')"

sect "内核特性（入口开关）"
say "get su_compat: $($K feature get su_compat 2>&1 | tr '\n' ' ')"
say "set su_compat 1: $($K feature set su_compat 1 2>&1 | tr '\n' ' ')"
say "get su_compat(回读): $($K feature get su_compat 2>&1 | tr '\n' ' ')"
for f in kernel_umount sulog adb_root selinux_hide avc_spoof shell_su_adb_only mount_hide; do
    say "get $f: $($K feature get "$f" 2>&1 | tr '\n' ' ')"
done

sect "写 App Profile（allow_su）"
grant() {
    _u=$1
    _n=$2
    case "$_u" in
        ''|*[!0-9]*) say "skip $_n: 取不到 uid"; return 1 ;;
    esac
    _j='{"name":"'"$_n"'","currentUid":'"$_u"',"allowSu":true,"rootUseDefault":true,"rootTemplate":null,"uid":0,"gid":0,"groups":[],"capabilities":[],"context":"u:r:ksu:s0","namespace":0,"nonRootUseDefault":true,"umountModules":true,"rules":"","flags":1}'
    _o=$($K temporary-root apply "$MU" permanent false "$_j" 2>&1)
    _r=$?
    say "grant $_n($_u) rc=$_r out=$_o"
    say "  status: $($K temporary-root status "$_u" 2>&1 | tr '\n' ' ')"
    return $_r
}
if [ -n "$MU" ]; then
    grant "$SELF" "$SELF_PKG"
else
    say "没有管理器 uid，跳过授权"
fi
# 额外名单：一行一个包名，自己往里加，例如 com.termux
if [ -f "$DIR/grant_pkgs.txt" ]; then
    while read -r _p; do
        [ -n "$_p" ] || continue
        grant "$(uid_of "$_p")" "$_p"
    done < "$DIR/grant_pkgs.txt"
fi

sect "内核 su 兼容自测（不需要真实 /system/bin/su）"
rm -f "$DIR/.sucompat" 2>/dev/null
say "/system/bin/su 真实文件: $([ -e /system/bin/su ] && echo 存在 || echo 不存在（正常，靠内核 hook）)"
say "faccessat hook 探测 [ -x ] : $([ -x /system/bin/su ] && echo yes || echo no)"
if [ -n "$MU" ]; then
    _o=$(_asuid "$MU" /system/bin/su -c 'id' </dev/null 2>&1)
    _r=$?
    say "setuidgid $MU su -c id -> rc=$_r out=$_o"
    case "$_o" in
        *"uid=0"*)
            : > "$DIR/.sucompat" 2>/dev/null
            chmod 644 "$DIR/.sucompat" 2>/dev/null
            say "SUCOMPAT=ok"
            ;;
        *)
            say "SUCOMPAT=fail"
            ;;
    esac
else
    say "SUCOMPAT=skip（没有管理器 uid）"
fi

sect "allowlist 文件"
AL=/data/adb/ksu/.allowlist
if [ -f "$AL" ]; then
    _sz=$(stat -c %s "$AL" 2>/dev/null || echo 0)
    say "size=$_sz  magic/version: $(od -An -tu4 -N8 "$AL" 2>/dev/null | tr -s ' ')"
    say "按 784B/条 估算条目数: $(( (${_sz:-8} - 8) / 784 ))"
else
    say "没有 $AL（正常：内核会按需生成）"
fi

sect "内核日志：allowlist / escape / sucompat"
if [ -f "$DIR/dmesg_load.txt" ]; then
    say "--- 模块加载期 ---"
    cat "$DIR/dmesg_load.txt" 2>/dev/null
fi
timeout 8 dmesg 2>/dev/null > "$DIR/dmesg.txt" || true
say "dmesg 行数: $(wc -l < "$DIR/dmesg.txt" 2>/dev/null || echo 0)"
# dmesg 被内核限制成 0 行时，logd 的 kernel buffer 是同样的内容，换条路拿。
timeout 20 logcat -b kernel -d -v time 2>/dev/null > "$DIR/kmsg.txt" || true
_kc=$(wc -l < "$DIR/kmsg.txt" 2>/dev/null || echo 0)
say "logcat -b kernel 行数: $_kc"
# logd 的 kernel buffer 在这台机器上也是空的（logcat: Unexpected EOF），
# 那就直读 /dev/kmsg 和 /proc/kmsg —— 这是最后一条能拿到 printk 的路。
timeout 8 dd if=/dev/kmsg of="$DIR/kmsg2.txt" bs=8192 count=400 2>/dev/null || true
timeout 8 dd if=/proc/kmsg of="$DIR/kmsg3.txt" bs=8192 count=400 2>/dev/null || true
say "/dev/kmsg 行数: $(wc -l < "$DIR/kmsg2.txt" 2>/dev/null || echo 0)  /proc/kmsg 行数: $(wc -l < "$DIR/kmsg3.txt" 2>/dev/null || echo 0)"
for _f in "$DIR/kmsg.txt" "$DIR/kmsg2.txt" "$DIR/kmsg3.txt"; do
    if [ -s "$_f" ]; then
        cp "$_f" "$DIR/dmesg.txt"
        say "（已用 $(basename "$_f") 替代 dmesg）"
        break
    fi
done
# 这个 .ko 是改过的分支，报错全是它自己的 pr_info/pr_err：profile 被拒、
# install magic 被忽略、GRANT_ROOT 的 mode/ret 都只在 dmesg 里，之前过滤词漏了。
# prepare_manager_seccomp 每次 execve 都打一行，几千行噪音会把真正的原因挤掉。
grep -aiE 'profile|GRANT_ROOT|allowlist|allow_uid|escape|sucompat|install magic|truncated|Unsupported|deferred|tif_ksu' "$DIR/dmesg.txt" 2>/dev/null | \
    grep -av 'prepare_manager_seccomp' | tail -n 150 > "$DIR/dmesg_sel.txt" || true
say "--- 筛选后（$(wc -l < "$DIR/dmesg_sel.txt" 2>/dev/null || echo 0) 行）---"
cat "$DIR/dmesg_sel.txt" 2>/dev/null

sect "模拟 libsu 握手（管理器真正做的那一步）"
_apk=$(pm path "$MGR_PKG" 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -z "$_apk" ]; then
    say "取不到管理器 APK 路径"
else
    _nl=$(dirname "$_apk")/lib/arm64
    if [ ! -e "$_nl/libksud.so" ]; then
        say "没有 $_nl/libksud.so（探针没装上）"
    else
        printf 'echo SHELL_TEST\nid -u\nexit\n' > "$DIR/.hs.in"
        _o=$(_asuid "$MU" "$_nl/libksud.so" debug su < "$DIR/.hs.in" 2>&1)
        _r=$?
        say "shim 直跑: rc=$_r out=$(printf '%s' "$_o" | tr '\n' ';' | head -c 400)"
        _o=$(_asuid "$MU" sh "$_nl/libksud.so" debug su < "$DIR/.hs.in" 2>&1)
        _r=$?
        say "shim 经 sh: rc=$_r out=$(printf '%s' "$_o" | tr '\n' ';' | head -c 400)"
        rm -f "$DIR/.hs.in"
    fi
fi

sect "以管理器 uid（$MU）直接试内核接口"
if [ -n "$MU" ] && [ -x /data/adb/ksud ]; then
    # /data/adb 是 0700 root，降权到 10015 后连目录都进不去（Permission denied），
    # 所以要用管理器 APK 自己 lib 目录里的那份 ksud。
    _ks=$(ls -S "$_nl"/*.so 2>/dev/null | head -n 1)
    _o=$(_asuid "$MU" "$_ks" debug info 2>&1 | head -n 3 | tr '\n' ' ')
    say "  debug info: rc=$? out=[$_o]"
    printf 'id -u\n' > "$DIR/.d1.in" 2>/dev/null
    _o=$(_asuid "$MU" "${_ks:-/data/adb/ksud}" debug su < "$DIR/.d1.in" 2>&1 | head -n 3 | tr '\n' ' ')
    say "  debug su:   out=[$_o]"
    rm -f "$DIR/.d1.in"
    say "  feature su_compat: $(timeout 10 /data/adb/ksud feature get su_compat 2>&1 | tr '\n' ' ')"
fi

sect "ksud 子命令（找直接写 profile 的口子）"
say "  $(/data/adb/ksud --help 2>&1 | tr '\n' ' ' | cut -c1-600)"
say "  $(/data/adb/ksud debug --help 2>&1 | tr '\n' ' ' | cut -c1-400)"

sect "模块参数（.ko 里的隐藏开关）"
if [ -d /sys/module/kernelsu/parameters ]; then
    for _pn in ioctl_mask hook_mask install_enable install_allow_app ioctl_allow_extended ksu_root_mode ksu_skip_seccomp ksu_skip_groups ksu_skip_domain manager_uid; do
        _f=/sys/module/kernelsu/parameters/$_pn
        [ -f "$_f" ] && say "  $_pn=$(cat "$_f" 2>&1)"
    done
    say "  （共 $(ls /sys/module/kernelsu/parameters 2>/dev/null | wc -l) 个可读参数）"
else
    say "  模块没建 sysfs 参数节点（perm=0，正常），跳过"
fi

sect "管理器有没有拿到驱动 fd"
if [ "${KSU_LAUNCH_MANAGER:-1}" = 1 ]; then sleep 2; fi
_mpid=$(pidof com.sukisu.ultra 2>/dev/null | awk '{print $1}')
say "  管理器 pid=$_mpid"
if [ -n "$_mpid" ]; then
    _n=$(ls -l "/proc/$_mpid/fd" 2>/dev/null | grep -icE 'ksu|anon_inode')
    say "  fd 里 anon_inode/ksu 共 $_n 条"
    ls -l "/proc/$_mpid/fd" 2>/dev/null | grep -iE 'ksu' | head -n 5 | while IFS= read -r _l; do say "    $_l"; done
    say "  $(grep -m1 -E 'Seccomp|NoNewPrivs' "/proc/$_mpid/status" 2>/dev/null)"
else
    say "  管理器进程没在跑"
fi

sect "管理器调 ksud 的原始报错（libksud_err.log）"
if [ -f /data/local/tmp/libksud_err.log ]; then
    tail -n 12 /data/local/tmp/libksud_err.log 2>/dev/null | while IFS= read -r _l; do say "  $_l"; done
else
    say "  (没有这个文件)"
fi
say "  最近调用:"
tail -n 6 /data/local/tmp/libksud_calls.log 2>/dev/null | while IFS= read -r _l; do say "  $_l"; done

sect "结论"
if [ -e "$DIR/.sucompat" ]; then
    say "SUCOMPAT=ok —— 管理器用 su 起 shell 会拿到真 root"
else
    say "SUCOMPAT=fail —— escape 或 hook 没生效，证据在上面的 dmesg"
fi
exit 0
