#!/system/bin/sh
# 软重启 zygote：让 Zygisk Next / LSPosed 在 zygote 启动时完成注入。
# 本机是「开机后才有 root」，zygote 早已起来，所以必须让 init 重拉一次。
# v19 加固（并入 amm）：
#   1) logd 假活检测：进程在但 logcat 读不出东西时，强杀 logd 让 init 重拉（不行再 ctl.stop/start）
#   2) logd 好了 lspd 还卡着 → 强杀 lspd 重拉（清掉 Logd maybe crashed 死循环），直到 bridge 监听
#   3) 软重启后若 LSPosed 仍未注入 system_server 自动修复重试（最多 3 次）+ zygote 安全网
#   4) 软重启后清掉 uperf 的 flag/need_recuser，并在其未运行时拉起
# 用法：sh zygote_restart.sh [--force] [--no-scripts] [--prep]
#   --prep  只做 logd/lspd 预检修复，不重启 zygote（ksu_boot.sh 收尾会调）
set -u
LOG=/data/local/tmp/zygote_restart.log
MARK=/data/adb/.zyg_attempt
DEGRADED=/data/adb/.zyg_degraded
LMOD=/data/adb/modules/zygisk_lsposed
FORCE=0
NOZ=0
PREP=0
for a in "$@"; do
    case "$a" in
        --force)      FORCE=1 ;;
        --no-scripts) NOZ=1 ;;
        --prep)       PREP=1 ;;
    esac
done

say() { echo "[$(date +%H:%M:%S)] $*"; echo "[$(date +%H:%M:%S)] $*" >>"$LOG"; }

[ "$(id -u)" = 0 ] || { echo "需要 root"; exit 1; }

# ---- logd 健康检查：进程在 ≠ 能用。假活时 logcat 读 0 行，lspd 会卡在 "Logd maybe crashed" ----
logd_ok() {
    pidof logd >/dev/null 2>&1 || return 1
    _n=$(timeout 6 logcat -d -t 3 2>/dev/null | wc -l)
    [ "${_n:-0}" -gt 0 ]
}
ensure_logd() {
    if logd_ok; then say "logd 正常 pid=$(pidof logd)"; return 0; fi
    say "logd 异常/假活 (pid=[$(pidof logd)] logcat=$(timeout 6 logcat -d -t 3 2>/dev/null | wc -l) 行) → 强杀重拉"
    for p in $(pidof logd); do kill -9 "$p" 2>/dev/null; done
    j=0; while [ "$j" -lt 10 ]; do sleep 1; logd_ok && break; j=$((j+1)); done
    if ! logd_ok; then
        say "logd 还没好 → ctl.stop/start logd"
        setprop ctl.stop logd 2>/dev/null; sleep 1; setprop ctl.start logd 2>/dev/null
        j=0; while [ "$j" -lt 10 ]; do sleep 1; logd_ok && break; j=$((j+1)); done
    fi
    if logd_ok; then say "logd 已恢复 pid=$(pidof logd)"; return 0; fi
    say "WARN logd 仍无输出 pid=[$(pidof logd)]（继续）"
    return 1
}

# lspd 启动好后会把 bridge 名写进 /data/adb/lspd/monitor，并对同名 abstract socket 监听
lsp_ready() {
    [ -n "$(pidof lspd)" ] || return 1
    bn=$(cat /data/adb/lspd/monitor 2>/dev/null | tr -d '\r\n')
    [ -n "$bn" ] || return 1
    grep -q "@$bn" /proc/net/unix 2>/dev/null
}
restart_lspd() {
    for p in $(pidof lspd); do kill -9 "$p" 2>/dev/null; done
    sleep 2
    rm -f /data/local/tmp/daemon.apk 2>/dev/null
    setsid sh "$LMOD/service.sh" >/dev/null 2>&1 < /dev/null &
    j=0
    while [ "$j" -lt 60 ]; do
        sleep 1
        lsp_ready && break
        j=$((j+1))
    done
}
ensure_lspd() {
    [ -x "$LMOD/daemon" ] || { say "未装 LSPosed 模块，跳过 lspd 保障"; return 0; }
    ensure_logd
    nl=$(pidof lspd | wc -w)
    if [ "$nl" = "1" ] && lsp_ready; then
        say "lspd 就绪 pid=$(pidof lspd) bridge=$(cat /data/adb/lspd/monitor 2>/dev/null | tr -d '\r\n')"
        return 0
    fi
    say "lspd 未就绪 (实例=$nl) → 强制重建"
    k=1
    while [ "$k" -le 3 ]; do
        ensure_logd
        restart_lspd
        if [ "$(pidof lspd | wc -w)" = "1" ] && lsp_ready; then
            say "lspd 就绪 pid=$(pidof lspd) bridge=$(cat /data/adb/lspd/monitor 2>/dev/null | tr -d '\r\n')"
            return 0
        fi
        say "第 $k 次重建 lspd 仍未就绪 (lspd=[$(pidof lspd)] logd=[$(pidof logd)])"
        k=$((k+1))
    done
    say "WARN lspd 仍未就绪 (lspd=[$(pidof lspd)] logd=[$(pidof logd)])，仍继续"
    return 1
}
lsp_fail_count() {
    lf=$(ls -t /data/adb/lspd/log/verbose_*.log 2>/dev/null | head -1)
    if [ -z "$lf" ]; then echo 0; return 0; fi
    c=$(grep -a -c "failed to prepare for SystemServer" "$lf" 2>/dev/null)
    echo "${c:-0}"
}

# ---- --prep：只做 logd/lspd 预检修复，不重启 zygote ----
if [ "$PREP" = 1 ]; then
    say "==== LSPosed 预检 (--prep) ===="
    ensure_logd
    ensure_lspd
    say "预检完成: logd=[$(pidof logd)] lspd=[$(pidof lspd)] ready=$(lsp_ready && echo yes || echo no)"
    exit 0
fi

if [ -f "$DEGRADED" ] && [ "$FORCE" != 1 ]; then
    echo "上次软重启出过问题："
    cat "$DEGRADED"
    echo ""
    echo "确实要再试：加 --force"
    exit 6
fi

say "==== zygote 软重启 ===="
say "overlay /system: $(grep -c 'overlay /system' /proc/1/mounts 2>/dev/null)"

n_ok=0
for d in /data/adb/modules/*; do
    [ -d "$d/system" ] || continue
    [ -e "$d/disable" ] && continue
    [ -e "$d/remove" ] && continue
    chcon -R u:object_r:system_file:s0 "$d/system" 2>/dev/null && n_ok=$((n_ok+1))
done
say "chcon 模块 system 目录: $n_ok"

if [ "$NOZ" = 0 ]; then
    for d in /data/adb/modules/*; do
        [ -d "$d" ] || continue
        [ -e "$d/disable" ] && continue
        [ -e "$d/remove" ] && continue
        s="$d/post-fs-data.sh"
        [ -f "$s" ] || continue
        say "→ $(basename "$d") post-fs-data"
        ( cd "$d" && timeout 60 sh "$s" ) >>"$LOG" 2>&1 || \
            say "  $(basename "$d") 返回非 0（继续）"
    done
else
    say "跳过模块脚本"
fi

printf 'boot_id=%s\ntime=%s\n' \
    "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)" "$(date '+%F %T')" > "$MARK"
say "已写尝试标记"

# ── 软重启前：先把 LSPosed 这边摆平（logd 真活 + lspd 单实例且 bridge 在监听）──
ensure_lspd

wait_ss() {
    i=0
    ss=""
    while [ "$i" -lt 45 ]; do
        sleep 2
        i=$((i+1))
        ss=$(pidof system_server)
        [ -n "$ss" ] && break
    done
    [ -n "$ss" ] && sleep 8
}

attempt=1
ss=""
while [ "$attempt" -le 3 ]; do
    lf_before=$(ls -t /data/adb/lspd/log/verbose_*.log 2>/dev/null | head -1)
    bad_before=$(lsp_fail_count)

    say "ctl.stop zygote (第 ${attempt} 次)"
    setprop ctl.stop zygote
    sleep 2

    left="$(pidof zygote) $(pidof zygote64)"
    if [ -n "$(echo "$left" | tr -d ' ')" ]; then
        say "残留 zygote: $left → kill -9"
        for p in $left; do kill -9 "$p" 2>/dev/null; done
        sleep 1
    fi

    say "ctl.start zygote"
    setprop ctl.start zygote

    say "等待 system_server 回来…"
    wait_ss
    if [ -z "$ss" ]; then
        say "WARN zygote 安全网：system_server 没回来，再拉一次"
        setprop ctl.start zygote
        wait_ss
    fi
    [ -n "$ss" ] || break

    lf_after=$(ls -t /data/adb/lspd/log/verbose_*.log 2>/dev/null | head -1)
    bad_after=$(lsp_fail_count)
    if [ "$lf_after" != "$lf_before" ]; then bad_before=0; fi
    if [ -x "$LMOD/daemon" ]; then
        if [ "$bad_after" -gt "$bad_before" ] || ! lsp_ready; then
            if [ "$attempt" -lt 3 ]; then
                say "LSPosed 未注入 system_server (failed $bad_before→$bad_after, ready=$(lsp_ready && echo yes || echo no))，修 logd/lspd 后再来一次"
                ensure_logd
                restart_lspd
                attempt=$((attempt+1))
                continue
            fi
            say "WARN LSPosed 仍未注入 system_server（已试 3 次）"
        else
            say "LSPosed 注入正常 (failed $bad_before→$bad_after, bridge 在)"
        fi
    fi
    break
done

echo "zygote      : $(pidof zygote64)"
echo "zygiskd     : $(pidof zn-daemon)"
echo "lspd        : $(pidof lspd)"
echo "system      : $ss"
echo "boot_done   : $(getprop sys.boot_completed)"
echo "overlay     : $(grep -c 'overlay /system' /proc/1/mounts 2>/dev/null)"
echo "lsp_ready   : $(lsp_ready && echo yes || echo no)"

if [ -n "$ss" ]; then
    rm -f "$MARK" "$DEGRADED"
    say "OK 软重启完成：root / 挂载保留，App 已全部重启"
    UM=/data/adb/modules/uperf
    if [ -d "$UM" ]; then
        rm -f "$UM/flag/need_recuser" "$UM/disable"
        if ! pidof uperf >/dev/null 2>&1 && [ -f "$UM/service.sh" ]; then
            setsid sh "$UM/service.sh" >>/data/local/tmp/uperf_start.log 2>&1 < /dev/null &
            say "uperf 未运行 → 已拉起"
        fi
    fi
    exit 0
fi

echo "zygote 重建后 system_server 没回来（$(date '+%F %T')）" > "$DEGRADED"
say "FAIL system_server 未回来，已写降级标记"
exit 4