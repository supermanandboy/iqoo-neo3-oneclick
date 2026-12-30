#!/system/bin/sh
devline() {
    echo "[dev] $(getprop ro.product.brand) $(getprop ro.product.model) · $(getprop ro.product.device) · Android $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk)) · $(uname -r)"
}

devline

# 联网闸门：远端 stop 就整体退出（exit 9）
_GD=${D:-${AMM_DIR:-/data/local/tmp}}
_apk=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$_apk" ] && { [ ! -s "$_GD/amm_gate.sh" ] || [ "$_apk" -nt "$_GD/amm_gate.sh" ]; }; then
    unzip -p "$_apk" assets/amm_gate.sh > "$_GD/amm_gate.sh.tmp" 2>/dev/null && mv -f "$_GD/amm_gate.sh.tmp" "$_GD/amm_gate.sh"
    chmod 755 "$_GD/amm_gate.sh" 2>/dev/null
fi
sh "$_GD/amm_gate.sh" || exit 9
# 融合自 iqooksu 7.1：通用临时 root -> KernelSU late-load 一条链。
# 和 PD1981 专用链（koreloc 重定位 + insmod）不同，这里不碰 KASLR/符号表：
#   t98260（配合 preload.so/libdroid.so）拿内核 root -> 装 /data/local/tmp/su
#   -> 用管理器自带的 ksud 做 late-load，KMI 由 uname 推导，换机型不用改脚本。
set -u

D=${AMM_DIR:-/data/local/tmp}
APK=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
BOOTID=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)
MARK=$D/.iqoo_root_done
LOG=$D/iqoo_root.log
BB=/data/adb/ksu/bin/busybox
[ -x "$BB" ] || BB=$(command -v busybox 2>/dev/null || true)
ASSETS="t98260 su_bin preload.so libdroid.so escalate_233.so ksu_stage.sh zayu_stage.sh payload.enc payload.sha sevenk_adopt.sh"

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*" >>"$LOG" 2>/dev/null; printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }

module_resident() {
    grep -q '^kernelsu ' /proc/modules 2>/dev/null || \
    [ -d /sys/module/kernelsu ] || [ -d /sys/module/ksu ]
}

su_works() {
    [ -x "$D/su" ] || return 1
    [ "$("$D/su" -c 'id -u' 2>/dev/null | tr -d ' \r\n')" = 0 ]
}

killer() {
    if [ -n "$BB" ] && [ -x "$BB" ]; then "$BB" pkill "$@" 2>/dev/null
    else pkill "$@" 2>/dev/null; fi
}

fetch_exploit() {
    [ -n "$APK" ] || { log "取不到 com.pdroot.app 的 APK 路径，没法从 assets 解包"; return 1; }
    for a in $ASSETS; do
        if [ ! -s "$D/$a" ] || [ "$APK" -nt "$D/$a" ]; then
            if unzip -p "$APK" "assets/$a" > "$D/$a.tmp" 2>/dev/null && [ -s "$D/$a.tmp" ]; then
                mv -f "$D/$a.tmp" "$D/$a"
            else
                rm -f "$D/$a.tmp"
                log "解包失败: $a"
                return 1
            fi
        fi
        chmod 0755 "$D/$a" 2>/dev/null
    done
    log "资产就绪：$(cd "$D" && ls -l t98260 su_bin preload.so libdroid.so escalate_233.so 2>/dev/null | awk '{printf "%s=%s ", $NF, $5}')"
}

detect_manager() {
    # 手动优先：/data/local/tmp/.ksu_mgr_pkg → /sdcard/amm_mgr.txt（一行包名）
    for _f in "$D/.ksu_mgr_pkg" /storage/emulated/0/amm_mgr.txt /sdcard/amm_mgr.txt; do
        [ -s "$_f" ] || continue
        _v=$(head -n 1 "$_f" 2>/dev/null | tr -d '\r' | tr -d ' \t')
        case "$_v" in ''|'#'*) continue ;; esac
        if pm list packages </dev/null 2>/dev/null | grep -qx "package:$_v"; then
            echo "$_v"; return 0
        fi
    done
    # 自动：内核现在认的还在就沿用它，其次按分支列表，最后名字启发
    _km=$(/data/adb/ksud debug package 2>/dev/null || true)
    for p in ${_km:-} com.sevenk.core me.weishu.kernelsu com.sukisu.nova com.rifsxd.ksunext com.sukisu.ultra com.laity.iqooksu; do
        if pm list packages </dev/null 2>/dev/null | grep -qx "package:$p"; then
            echo "$p"; return 0
        fi
    done
    for p in $(pm list packages </dev/null 2>/dev/null | sed -n 's/^package://p' | grep -Ei 'ksu|suki|misu|magisk' | head -n 20); do
        if pm list packages </dev/null 2>/dev/null | grep -qx "package:$p"; then
            echo "$p"; return 0
        fi
    done
    echo ""
}

log "=== 融合链启动 uid=$(id -u) 内核 $(uname -r) ==="

# 5.10 这条链出问题基本都要看环境；直接落一份到 /sdcard，方便整份发出来
ENVF=/storage/emulated/0/amm_root_log.txt
{
    echo "=== amm 5.10 诊断 $(date '+%Y-%m-%d %H:%M:%S') ==="
    uname -a
    echo "display.id=$(getprop ro.build.display.id)"
    echo "ota=$(getprop ro.build.version.ota)"
    echo "vivo.os=$(getprop ro.vivo.os.version) sdk=$(getprop ro.build.version.sdk)"
    echo "fingerprint=$(getprop ro.build.fingerprint)"
    echo "perf_event_paranoid=$(cat /proc/sys/kernel/perf_event_paranoid 2>/dev/null)"
    echo "kptr_restrict=$(cat /proc/sys/kernel/kptr_restrict 2>/dev/null)"
    echo "page_size=$(getconf PAGE_SIZE 2>/dev/null)"
    ls -lZ /dev/ashmem /dev/ashmem-ksu 2>/dev/null
    ls -l /proc/kallsyms 2>/dev/null
    echo "selinux=$(getenforce 2>/dev/null)"
} > "$ENVF" 2>&1


SU=""
ROOT_READY=0
if [ "$(id -u)" = 0 ]; then
    log "已经在内核 root 里（attr=$(cat /proc/self/attr/current 2>/dev/null)），跳过提权"
    SU=/system/bin/su
    [ -x "$SU" ] || SU=""
    ROOT_READY=1
elif [ "$(/system/bin/su -c 'id -u' 2>/dev/null | tr -d ' \r\n')" = 0 ]; then
    # 现在的启动方式（Shizuku -> uid 2000）本来就落在内核 su 兼容的允许名单里，
    # 这种情况下再跑一遍内核 exploit 纯属多余，还有把内核搞崩的风险。
    log "内核 su 兼容已放行当前 uid（$(id -u)），不跑 exploit，直接用 /system/bin/su"
    SU=/system/bin/su
    ROOT_READY=1
fi

# t98260/escalate_233.so 是按具体内核编的（内嵌串 5.10.233-android12-9-g44ec642832da），
# 只认 iQOO Z 那两版 5.10.233 / 5.10.246。内核不对还硬跑 = 直接 panic 重启。
KVER=$(uname -r)
if [ "$ROOT_READY" = 0 ]; then
    case "$KVER" in
        5.10.233*|5.10.246*) KSUPPORTED=1 ;;
        *) KSUPPORTED=0 ;;
    esac
    if [ "${AMM_FORCE_EXPLOIT:-0}" = 1 ]; then
        log "AMM_FORCE_EXPLOIT=1：强制在 $KVER 上跑 t98260（可能重启）"
        KSUPPORTED=1
    fi
    if [ "$KSUPPORTED" != 1 ]; then
        log "内核 $KVER 不在 t98260 支持范围（5.10.233 / 5.10.246），不跑内核 exploit"
        log "确认要试就加：AMM_FORCE_EXPLOIT=1 sh $D/iqoo_root.sh"
        exit 4
    fi
fi

fetch_exploit || exit 1

if [ "$ROOT_READY" = 0 ]; then
    if su_works; then
        log "复用已有 su：$D/su -> uid $("$D/su" -c 'id -u' 2>/dev/null)"
        SU="$D/su"
        ROOT_READY=1
    elif module_resident && [ "$(cat "$MARK" 2>/dev/null)" = "$BOOTID" ]; then
        log "本开机已提权过且 KSU 常驻，不再重复跑（重复跑是重启主因）"
        ROOT_READY=1
    else
        killer -f preload.so 2>/dev/null
        log "启动提权：LD_PRELOAD=$D/preload.so:$D/libdroid.so $D/t98260 fake"
        ( cd "$D" && setsid env LD_PRELOAD="$D/preload.so:$D/libdroid.so" ./t98260 fake >"$D/eq233.log" 2>&1 </dev/null & ) 2>/dev/null
        i=0
        while [ $i -lt 600 ]; do
            su_works && break
            i=$((i+1)); sleep 0.1
        done
        [ $i -ge 600 ] && log "t98260 60s 内没拿到 root（eq233.log $(stat -c %s "$D/eq233.log" 2>/dev/null || echo 0) 字节）"
        CAL_FAIL=0
        grep -q 'base calibration failed' "$D/eq233.log" 2>/dev/null && CAL_FAIL=1
        if [ "$CAL_FAIL" = 1 ]; then
            log "eq233 判定：内核基址校准失败 —— 这台内核的指纹和二进制里写死的不是一版，不再塞第二发（会二次崩内核）"
        elif ! su_works; then
            log "改试 escalate_233.so --daemon"
            killer -f preload.so 2>/dev/null
            ( cd "$D" && setsid ./escalate_233.so --daemon >"$D/eq233_b.log" 2>&1 </dev/null & ) 2>/dev/null
            i=0
            while [ $i -lt 300 ]; do
                su_works && break
                i=$((i+1)); sleep 0.1
            done
        fi
        if su_works; then SU="$D/su"; ROOT_READY=1; fi
    fi
fi

[ -n "$SU" ] || SU=/system/bin/su

if [ "$ROOT_READY" != 1 ]; then
    log "FAIL 提权没成功，最后几行日志："
    tail -n 25 "$D/eq233.log" 2>/dev/null
    tail -n 8 "$D/eq233_b.log" 2>/dev/null
    tail -n 8 "$D/su_daemon.log" 2>/dev/null
    if [ "${CAL_FAIL:-0}" = 1 ]; then
        log "VERDICT 内核指纹不匹配：这套 5.10.233 exploit 不支持本机内核（$(uname -r)）"
        log "再点只会再崩一次内核；要修得拿本机 boot.img / vmlinux 重算偏移后出新版"
        { echo; echo "--- eq233.log"; cat "$D/eq233.log" 2>/dev/null; echo "--- iqoo_root.log 尾"; tail -n 60 "$LOG" 2>/dev/null; } >> "$ENVF" 2>/dev/null
        log "环境+日志已写入 $ENVF"
        exit 5
    fi
    log "提示：内核容易崩的机型不要连点；重启后再点一次即可"
    exit 2
fi

# 工具里其它按钮（Java 的 suClient 只认 su2 / su_mnt/su）也要能复用这条 su
if [ "$SU" = /system/bin/su ]; then
    printf '#!/system/bin/sh\nexec /system/bin/su "$@"\n' > "$D/su2" 2>/dev/null
    chmod 0755 "$D/su2" 2>/dev/null
    mkdir -p "$D/su_mnt" 2>/dev/null
    cp -f "$D/su2" "$D/su_mnt/su" 2>/dev/null
    chmod 0755 "$D/su_mnt/su" 2>/dev/null
else
    ln -sf "$D/su" "$D/su2" 2>/dev/null
    mkdir -p "$D/su_mnt" 2>/dev/null
    [ -e "$D/su_mnt/su" ] || ln -sf "$D/su" "$D/su_mnt/su" 2>/dev/null
fi
echo "$BOOTID" > "$MARK" 2>/dev/null
chmod 644 "$MARK" 2>/dev/null
log "root 身份：$("$SU" -c 'id' 2>/dev/null | tr -d '\r')"
log "su 客户端：$D/su2（uid $("$D/su2" -c 'id -u' 2>/dev/null | tr -d '\r')，后端 $SU）"

# 7kimisu / sevenk 分支面具：摆它的 ksud、报认主状态（只读 + 摆文件，不改内核参数）
if [ -s "$D/sevenk_adopt.sh" ] && pm list packages </dev/null 2>/dev/null | grep -qx package:com.sevenk.core; then
    "$SU" -c "sh $D/sevenk_adopt.sh" 2>&1 | tee -a "$LOG"
fi

# ---- late-load KernelSU ----
if module_resident; then
    log "KernelSU 模块已常驻，跳过 late-load"
else
    MPKG=$(detect_manager)
    case "$MPKG" in
        com.sukisu.nova) STAGE=zayu_stage.sh ;;
        "") log "WARN 没装管理器，默认按 me.weishu.kernelsu 走"; MPKG=me.weishu.kernelsu; STAGE=ksu_stage.sh ;;
        *) STAGE=ksu_stage.sh ;;
    esac
    log "本体管理器=$MPKG 阶段脚本=$STAGE KMI=$(uname -r | grep -o 'android[0-9]*' | head -1)-$(uname -r | cut -d. -f1-2)"
    "$SU" -c "KSU_MANAGER_PKG=$MPKG sh $D/$STAGE" 2>&1 | tee -a "$LOG" | tail -n 30
fi

if module_resident; then
    log "RESULT kernelsu 已常驻：$(grep '^kernelsu ' /proc/modules 2>/dev/null | awk '{print $1, $3}')"
    "$SU" -c 'cat /proc/self/attr/current' 2>/dev/null | tr -d '\r' | sed 's/^/attr=/'
    if [ -x /data/adb/ksud ]; then
        log "ksud: $(/data/adb/ksud --version 2>&1 | head -n 1)"
        /data/adb/ksud debug info 2>&1 | grep -E 'version:|uapi|lkm' | head -n 5
    fi
    log "=== 融合链完成 ==="
    exit 0
fi

log "RESULT kernelsu 仍没常驻，late-load 失败；把 $LOG 和 /data/local/tmp/eq233.log 发我"
exit 3
