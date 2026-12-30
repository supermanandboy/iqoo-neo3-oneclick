#!/system/bin/sh
# manager_scan.sh — 扫已装面具 + 选出该用哪个做 manager_uid
#   sh manager_scan.sh            只列表 + 给推荐（不改任何东西）
#   sh manager_scan.sh --apply    把推荐写进 /data/local/tmp/.ksu_mgr_pkg（下次加载用）
#   sh manager_scan.sh --pkg NAME 强制指定
# 识别方式：
#   1) 已知包名（官方 KSU / SukiSU / KSUNext / 7kimisu / 各种分支）
#   2) 名字里带 ksu/kernel/suki/mis/magisk/alpha 且 nativeLibraryDir 里最大 .so 是 ksud
set -u
D=${AMM_DIR:-/data/local/tmp}
APPLY=0
FORCE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --apply) APPLY=1 ;;
        --pkg|--pin) shift; FORCE=${1:-} ;;
    esac
    shift
done
PIN=$D/.ksu_mgr_pkg

log() { printf '%s\n' "$*"; }
pkg_installed() { pm list packages </dev/null 2>/dev/null | grep -qx "package:$1"; }
pkg_uid() {
    _u=$(pm list packages -U </dev/null 2>/dev/null | sed -n "s/.*package:$1 uid:\([0-9][0-9]*\).*/\1/p" | head -n 1)
    [ -n "$_u" ] || _u=$(dumpsys package "$1" </dev/null 2>/dev/null | sed -n 's/.*userId=\([0-9][0-9]*\).*/\1/p' | head -n 1)
    echo "$_u"
}
apk_of() { pm path "$1" </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1; }
# libnativeLibraryDir 里最大的 .so 就是各分支的 ksud 本体
ksud_of() {
    _apk=$(apk_of "$1")
    [ -n "$_apk" ] || return 1
    _l=$(dirname "$_apk")/lib/arm64
    [ -d "$_l" ] || return 1
    _b=$(ls -S "$_l"/*.so 2>/dev/null | head -n 1)
    [ -n "$_b" ] || return 1
    echo "$_b"
}
kver_uapi() {
    # 内核侧 uapi：先用现成 ksud 问，问不到就按 5 处理
    for _k in /data/adb/ksud /data/adb/sevenk/bin/ksud; do
        [ -x "$_k" ] || continue
        _v=$("$_k" debug info 2>/dev/null | sed -n 's/^uapi_version: *//p' | head -n 1)
        [ -n "$_v" ] && { echo "$_v"; return; }
    done
    echo 5
}

KMGR=$(/data/adb/ksud debug package 2>/dev/null || /data/adb/sevenk/bin/ksud debug package 2>/dev/null || true)
KUAPI=$(kver_uapi)

KNOWN="com.sevenk.core com.sukisu.ultra com.sukisu.nova com.rifsxd.ksunext me.weishu.kernelsu com.laity.iqooksu io.github.vvb2060.kernelsu com.kernelsu.alpha"
# 补一层名字启发：各种分支爱把包名起成 xxx.ksu / xxx.suki / xxx.mis / xxx.magisk
CAND=""
for p in $KNOWN; do pkg_installed "$p" && CAND="$CAND $p"; done
for p in $(pm list packages </dev/null 2>/dev/null | sed -n 's/^package://p' | grep -Ei 'ksu|suki|misu|magisk' | head -n 40); do
    case " $CAND " in *" $p "*) continue ;; esac
    CAND="$CAND $p"
done

log "内核管理器=${KMGR:-取不到}   内核 uapi=${KUAPI}"
[ -n "$FORCE" ] && log "指定包=$FORCE"
log ""

BEST=""; BEST_SCORE=0; _ORDER=""
for p in $CAND; do
    mu=$(pkg_uid "$p")
    [ -n "$mu" ] || continue
    K=$(ksud_of "$p" 2>/dev/null || true)
    KV=""; KU=""
    if [ -n "$K" ] && [ -f "$K" ]; then
        KV=$("$K" --version 2>/dev/null | head -n 1)
        KU=$(printf '%s' "$KV" | sed -n 's/.*uapi: *\([0-9]*\).*/\1/p')
    fi
    SU_=no
    if [ "$(id -u)" = 0 ]; then
        [ -x /data/adb/ksu/bin/busybox ] && SU_=$(timeout 8 /data/adb/ksu/bin/busybox setuidgid "$mu" /system/bin/su -c 'id -u' 2>/dev/null | head -1)
        [ "$SU_" = 0 ] && SU_=YES
        [ -z "$SU_" ] && SU_=no
    else
        SU_="?非root"
    fi
    RM=""
    [ -n "$KMGR" ] && [ "$p" = "$KMGR" ] && RM="← 内核现在认它"
    [ -n "$FORCE" ] && [ "$p" = "$FORCE" ] && RM="$RM ★指定"
    _i=$((_i + 1))
    _ORDER="$_ORDER $p"
    printf '  %2d) %-28s uid=%-6s ksud=%-28s su=%-4s %s\n' "$_i" "$p" "$mu" "${KV:-无}" "$SU_" "$RM"

    # 打分：内核已认 > uapi 与内核一致 > 有 ksud > 名字在已知列表
    S=0
    [ -n "$KMGR" ] && [ "$p" = "$KMGR" ] && S=$((S + 100))
    [ -n "$KU" ] && [ "$KU" = "$KUAPI" ] && S=$((S + 40))
    [ -n "$K" ] && [ -f "$K" ] && S=$((S + 10))
    [ -n "$FORCE" ] && [ "$p" = "$FORCE" ] && S=$((S + 1000))
    if [ "$S" -gt "$BEST_SCORE" ]; then BEST_SCORE=$S; BEST=$p; fi
done

# --pin 允许写编号（上表第几行）
case "${FORCE:-}" in
    ''|*[!0-9]*) ;;
    *)
        _n=$FORCE; _i=0; _pick=""
        for _p in $_ORDER; do _i=$((_i + 1)); [ "$_i" = "$_n" ] && _pick=$_p; done
        if [ -n "${_pick:-}" ]; then BEST=$_pick; BEST_SCORE=1000; FORCE=$_pick
            log "编号 $_n -> $_pick"
        else
            log "编号 $_n 超出范围（表里只有 $_i 个）"; exit 1
        fi
        ;;
esac

if [ -z "$BEST" ]; then
    log ""
    log "结论：没扫到任何面具（装了再试）"
    exit 1
fi

log ""
[ "$(id -u)" != 0 ] && log "（当前 uid=$(id -u)，su 列没测；看完整结果就在 App 里点一次「授权」/ root 后再跑）"
log "推荐管理器：$BEST（uid=$(pkg_uid "$BEST")，分数=$BEST_SCORE）"
if [ "$APPLY" = 1 ]; then
    mkdir -p "$D" 2>/dev/null
    printf '%s\n' "$BEST" > "$PIN" 2>/dev/null && chmod 644 "$PIN" 2>/dev/null
    log "已写入 $PIN：下次「一键」按它加载 manager_uid（LKM 不能热换，重启后首次生效）"
    # 内核若开了 CONFIG_KSU_DEBUG 可以直接换，不必重启
    if /data/adb/ksud debug set-manager "$BEST" 2>/dev/null; then
        log "内核已直接切换：$(/data/adb/ksud debug package 2>/dev/null)"
    else
        log "内核不支持热切换（CONFIG_KSU_DEBUG 没开），重启后生效"
    fi
fi
exit 0
