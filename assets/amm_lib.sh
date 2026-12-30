#!/system/bin/sh
# amm_lib.sh — 融合自检脚本的公共函数（被 status/audit/check/enforce/harden/modules 引用）
D=/data/local/tmp
AMM_APK=$(pm path com.pdroot.app 2>/dev/null | sed -n 's/^package://p' | head -1)
BB=/data/adb/ksu/bin/busybox
[ -x "$BB" ] || BB=/data/adb/ksu/bin/busybox.nosuid
KSUD=/data/adb/ksud
# 联网闸门：远端 stop 就整体退出（exit 9）
_GD=${D:-${AMM_DIR:-/data/local/tmp}}
_apk=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$_apk" ] && { [ ! -s "$_GD/amm_gate.sh" ] || [ "$_apk" -nt "$_GD/amm_gate.sh" ]; }; then
    unzip -p "$_apk" assets/amm_gate.sh > "$_GD/amm_gate.sh.tmp" 2>/dev/null && mv -f "$_GD/amm_gate.sh.tmp" "$_GD/amm_gate.sh"
    chmod 755 "$_GD/amm_gate.sh" 2>/dev/null
fi
sh "$_GD/amm_gate.sh" || exit 9
AL=/data/adb/ksu/.allowlist

# 从 APK 里取脚本（新版本覆盖旧的；同大小不重复解）
amm_get() {
    _n=$1
    [ -n "$AMM_APK" ] && [ -f "$AMM_APK" ] || return 1
    if [ -s "$D/$_n" ] && [ ! "$AMM_APK" -nt "$D/$_n" ]; then
        chmod 755 "$D/$_n" 2>/dev/null; return 0
    fi
    unzip -p "$AMM_APK" "assets/$_n" > "$D/.$_n.tmp" 2>/dev/null || { rm -f "$D/.$_n.tmp"; return 1; }
    [ -s "$D/.$_n.tmp" ] || { rm -f "$D/.$_n.tmp"; return 1; }
    mv -f "$D/.$_n.tmp" "$D/$_n" && chmod 755 "$D/$_n"; return $?
}

# 自己是 root 就继续，不是就用内核 su 重跑自己
amm_need_root() {
    [ "$(id -u)" = 0 ] && return 0
    if /system/bin/su -c 'id -u' >/dev/null 2>&1; then
        exec /system/bin/su -c "sh $0 $*"
    fi
    echo "没有 root：先点应用里的「一键」"
    exit 1
}

uid_of() {
    _p=$1
    case "$_p" in
        *[!0-9]*) ;;
        *) echo "$_p"; return 0 ;;
    esac
    _u=$(pm list packages -U </dev/null 2>/dev/null | sed -n "s/.*package:$_p uid:\([0-9][0-9]*\).*/\1/p" | head -1)
    [ -n "$_u" ] || _u=$(dumpsys package "$_p" </dev/null 2>/dev/null | sed -n 's/.*userId=\([0-9][0-9]*\).*/\1/p' | head -1)
    echo "$_u"
}

# 以某个 uid 执行命令（toybox 没 setuidgid，用 KSU 的 busybox）
as_uid() {
    _u=$1; shift
    if [ -x "$BB" ]; then
        timeout 15 "$BB" setuidgid "$_u" "$@" 2>&1
    elif command -v setuidgid >/dev/null 2>&1; then
        timeout 15 setuidgid "$_u" "$@" 2>&1
    else
        echo "没有 setuidgid（$BB 不存在）"
    fi
}

# 判断某个 uid 现在能不能 su 拿 root：成功打印 YES，否则 no
su_test() {
    _u=$1
    _o=$(as_uid "$_u" /system/bin/su -c 'id -u' | tail -1)
    case "$_o" in
        0|*"uid=0"*) echo "YES" ;;
        *) echo "no" ;;
    esac
}

# allowlist 解析：文件 = 8 字节头 + n*784 字节记录，名字在 +4 起 40 字节
al_count() {
    [ -f "$AL" ] || { echo 0; return; }
    _s=$(wc -c < "$AL" 2>/dev/null)
    echo $(( (_s - 8) / 784 ))
}

al_keys() {
    _n=$(al_count)
    _i=0
    while [ "$_i" -lt "$_n" ]; do
        dd if="$AL" bs=1 skip=$((8 + _i * 784 + 4)) count=40 2>/dev/null | tr -d '\000' | sed 's/ *$//'
        echo
        _i=$((_i + 1))
    done
}

manager_pkg() {
    _m=$($KSUD debug package 2>/dev/null | head -1)
    [ -n "$_m" ] || _m=$(pm list packages </dev/null 2>/dev/null | sed -n 's/package://p' | grep -E '^(me\.weishu\.kernelsu|com\.rifsxd\.ksunext|com\.sukisu\.|com\.laity\.iqooksu)' | head -1)
    echo "$_m"
}

selinux_repr() {
    _d=$(getenforce 2>/dev/null)
    _e=$(cat /sys/fs/selinux/enforce 2>/dev/null)
    _f=$(grep -c '^[^ ]* /sys/fs/selinux/enforce ' /proc/self/mounts 2>/dev/null)
    echo "显示=$_d enforce=$_e 伪装=$([ "${_f:-0}" -gt 0 ] && echo 是 || echo 否)"
}
