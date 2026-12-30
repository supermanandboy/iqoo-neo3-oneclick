#!/system/bin/sh
devline() {
    echo "[dev] $(getprop ro.product.brand) $(getprop ro.product.model) · $(getprop ro.product.device) · Android $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk)) · $(uname -r)"
}

devline
# status.sh — 融合版深度状态（只读，不改任何东西）
#   用法：sh status.sh [--short]
D=/data/local/tmp
[ -f "$D/amm_lib.sh" ] && . "$D/amm_lib.sh" || { echo "缺 amm_lib.sh"; exit 1; }
# 没有临时 root 就先走 fastroot（绕过 Java 里 load1<5 的门槛，Z8 常年 15+ 会卡死）
if ! { [ -x /data/local/tmp/su2 ] && [ "$(/data/local/tmp/su2 -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ]; }; then
    _apkf=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
    if [ -n "$_apkf" ]; then
        unzip -p "$_apkf" assets/fastroot.sh > /data/local/tmp/fastroot.sh 2>/dev/null
        chmod 0755 /data/local/tmp/fastroot.sh 2>/dev/null
        [ -s /data/local/tmp/fastroot.sh ] && sh /data/local/tmp/fastroot.sh 2>&1
    fi
fi

amm_need_root
SHORT=0
[ "$1" = "--short" ] && SHORT=1

MGR=$(manager_pkg)
MU=$(uid_of "$MGR")
SELFU=$(uid_of com.pdroot.app)
ALN=$(al_count)
f() { printf '  %-18s %s\n' "$1" "$2"; }
hdr() { [ "$SHORT" = 1 ] && return 0; echo; echo "── $* ──"; }

if [ "$SHORT" = 0 ]; then
    echo "════════ 身份 ════════"
    f "uid / 域" "$(id -u) / $(cat /proc/self/attr/current 2>/dev/null)"
    f "管理器" "${MGR:-未找到} (uid=${MU:-?})"
    f "本工具" "com.pdroot.app (uid=${SELFU:-?})"
    f "ksud" "$($KSUD --version 2>&1 | head -1)"
    echo
    echo "════════ 内核 ════════"
    f "版本" "$(grep -m1 . /proc/version | cut -c1-90)"
    _info=$($KSUD debug info 2>&1 | tr '\n' ' ')
    f "debug info" "$_info"
    _feat=$($KSUD feature list 2>&1 | grep -E '^\[' | sed 's/\[ENABLED (1)\] //; s/\[DISABLED\] //' | awk '{print $1}' | tr '\n' ' ')
    f "feature 开" "$($KSUD feature list 2>&1 | grep -E '^\[ENABLED' | sed 's/.*\] \([a-z_]*\).*/\1/' | tr '\n' ' ')"
    f "feature 关" "$($KSUD feature list 2>&1 | grep -E '^\[DISABLED' | sed 's/.*\] \([a-z_]*\).*/\1/' | tr '\n' ' ')"
fi

hdr "授权（内核 allowlist）"
if [ -f "$AL" ]; then
    f "文件" "$AL $(wc -c < "$AL" 2>/dev/null) B / ${ALN} 条"
    if [ "$SHORT" = 0 ]; then
        i=0
        al_keys | while IFS= read -r k; do
            [ -n "$k" ] || continue
            i=$((i + 1))
            u=$(uid_of "$k")
            printf '    %02d  %-34s uid=%-6s su=%s\n' "$i" "$k" "${u:-?}" "$(su_test "${u:-0}")"
        done | head -24
    fi
else
    f "文件" "（不存在，从来没授权过）"
fi
f "shell(uid2000) su" "$(su_test 2000)   ← 开 = Shizuku/MT 的 shell 模式能直接拿 root"
f "本工具(uid ${SELFU:-?}) su" "$(su_test "${SELFU:-0}")"

if [ "$SHORT" = 0 ]; then
    echo
    echo "════════ su 入口 ════════"
    for p in /system/bin/su /system/xbin/su /data/adb/ksu/bin/su /debug_ramdisk/su; do
        [ -e "$p" ] && f "$p" "$(ls -l "$p" 2>/dev/null | awk '{print $1, $3, $5"B"}') -> $(readlink -f "$p" 2>/dev/null)"
    done
    f "su 自测" "$(/system/bin/su -c 'id' 2>&1 | head -1)"
fi

hdr "模块"
ML=$($KSUD module list 2>/dev/null)
if [ -n "$ML" ]; then
    _n=$(echo "$ML" | grep -c '"id"')
    _mounted=$(echo "$ML" | grep -c '"mount": "true"')
    f "共 / 已挂载" "$_n 个 / $_mounted 个"
    [ "$SHORT" = 0 ] && echo "$ML" | grep -E '"(id|version|mount|remove)"' | paste - - - - 2>/dev/null | sed 's/[",]//g; s/  */ /g' | head -12 | sed 's/^/    /'
else
    f "ksud module list" "无输出"
fi
f "overlay /system" "$(grep -c 'overlay /system' /proc/1/mounts 2>/dev/null)"
f "系统证书" "$(ls /system/etc/security/cacerts 2>/dev/null | wc -l) 个"

if [ "$SHORT" = 0 ]; then
    echo
    echo "════════ SELinux ════════"
    f "状态" "$(selinux_repr)"
    echo
    echo "════════ 运行时 ════════"
    Z=$(pidof zygote64 2>/dev/null | awk '{print $1}'); [ -z "$Z" ] && Z=$(pidof zygote 2>/dev/null | awk '{print $1}')
    S=$(pidof system_server 2>/dev/null | awk '{print $1}')
    f "zygote($Z)" "anon:zn=$(grep -c 'anon:zn' /proc/$Z/maps 2>/dev/null)"
    f "system_server($S)" "anon:zn=$(grep -c 'anon:zn' /proc/$S/maps 2>/dev/null)"
    f "zn-daemon" "$(pidof zn-daemon 2>/dev/null || echo 无)"
    f "lspd" "$(pidof lspd 2>/dev/null || echo 无)"
    f "sulogd" "$(pidof sulogd 2>/dev/null || echo 无)"
    f "kernelsu refcnt" "$(awk '/^kernelsu /{print $3}' /proc/modules 2>/dev/null)"
fi
echo
echo "── 融合链（iqooksu 7.1 / 通用 late-load）──"
IR=$D/iqoo_root.sh
f "iqoo_root.sh" "$([ -s "$IR" ] && echo "已落盘 $(stat -c %s "$IR" 2>/dev/null)B" || echo 未解包)"
f "exploit 资产" "$(ls "$D/t98260" "$D/su_bin" "$D/preload.so" "$D/libdroid.so" "$D/escalate_233.so" 2>/dev/null | wc -l)/5 个"
f "苏客户端 su2" "$([ -x "$D/su2" ] && echo "$D/su2 -> $("$D/su2" -c 'id -u' 2>/dev/null | tr -d '\r')" || echo 无)"
f "临时 su" "$([ -x "$D/su" ] && echo "$("$D/su" -c 'id -u' 2>/dev/null | tr -d '\r') (uid)" || echo 无)"
f "本开机标记" "$(cat "$D/.iqoo_root_done" 2>/dev/null || echo 无) / $(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
f "exploit 日志" "$(stat -c %s "$D/eq233.log" 2>/dev/null || echo 0)B"
_KMI="$(uname -r | grep -o 'android[0-9]*' | head -1)-$(uname -r | cut -d. -f1-2)"
if uname -r | grep -q '^4\.19\.'; then _LL="不适用：4.19 走 ghostlock+insmod 链"; else _LL="late-load 适用 KMI ${_KMI}；t98260 只认 5.10.233/5.10.246"; fi
f "内核 late-load" "$_LL"

echo
echo "── 管理器对齐（App Profile 开关报「更新失败」的根因）──"
_KMP=$(manager_pkg)
_KUID=$(uid_of "$_KMP")
f "内核认的管理器" "${_KMP:-未取到} uid=${_KUID:-?}"
for _mp in com.sevenk.core com.rifsxd.ksunext com.sukisu.nova com.sukisu.ultra me.weishu.kernelsu com.laity.iqooksu; do
    _mu=$(uid_of "$_mp")
    [ -n "$_mu" ] || continue
    if [ "$_mu" = "$_KUID" ]; then _mk="← 内核认的这个（能改 App Profile）"; else _mk="（不是内核认的：点开关会弹「更新失败」）"; fi
    f "  $_mp" "uid=$_mu su=$(su_test "$_mu") $_mk"
done
f "结论" "只有内核认的那个 uid 能直接写 App Profile；要换就点「换管理器」按目标包名重载模块"

[ "$SHORT" = 0 ] && echo && echo "（只读完成：没有写 allowlist、没动模块、没改 SELinux）"
exit 0

echo "---- 面具选择 ----"
_PIN=$(head -n 1 /sdcard/amm_mgr.txt 2>/dev/null | tr -d '\r')
[ -n "$_PIN" ] || _PIN=$(head -n 1 /data/local/tmp/.ksu_mgr_pkg 2>/dev/null | tr -d '\r')
if [ -n "$_PIN" ]; then
    echo "手动指定: $_PIN（写完点「一键」/「换管理器」生效；LKM 不能热换，重启后首次加载才按它）"
else
    echo "手动指定: 无（自动挑：内核现在认的 → 分支列表 → 名字带 ksu/suki/misu/magisk）"
fi
echo "改法: echo 包名 > /sdcard/amm_mgr.txt  或  sh manager_scan.sh --pin 编号"
