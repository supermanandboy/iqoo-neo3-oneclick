#!/system/bin/sh
# check_app_root.sh — 判定某个 App「现在到底有没有 root」，并给证据
#   用法：sh check_app_root.sh <包名|uid>
D=/data/local/tmp
[ -f "$D/amm_lib.sh" ] && . "$D/amm_lib.sh" || { echo "缺 amm_lib.sh"; exit 1; }
amm_need_root

T="$1"
[ -z "$T" ] && { echo "用法: sh check_app_root.sh <包名|uid>"; exit 2; }
U=$(uid_of "$T")
[ -z "$U" ] && { echo "✗ 找不到 $T 的 uid（没装？包名错？）"; exit 1; }

echo "════ 目标：$T（uid=$U）════"
if al_keys | grep -qxF "$T" 2>/dev/null; then echo "  在 allowlist 里：是"; else echo "  在 allowlist 里：否"; fi

r1=$(as_uid "$U" /system/bin/su -c 'id -u' | tail -1)
case "$r1" in 0|*"uid=0"*) v1="YES";; *) v1="no";; esac
echo "① su -c id       : $v1   （$r1）"

r2=$(as_uid "$U" /system/bin/ls /data/adb 2>&1 | head -1)
case "$r2" in *ermission*|*enied*|*"No such"*) v2="no";; *) v2="YES";; esac
echo "② 读 /data/adb    : $v2   （$r2）"

r3=$(as_uid "$U" /system/bin/ls /data/data 2>&1 | head -1)
case "$r3" in *ermission*|*enied*) v3="no";; *) v3="YES";; esac
echo "③ 读 /data/data   : $v3   （$r3）"

r4=$(as_uid "$U" /system/bin/head -c 20 /data/system/packages.xml 2>&1 | head -1)
case "$r4" in *ermission*|*enied*|*"No such"*) v4="no";; *) v4="YES";; esac
echo "④ 读 packages.xml : $v4  （$r4）"

echo "──────── 结论 ────────"
if [ "$v1" = YES ]; then
    echo "  这个 App 有 root：su 放行，随时能 su -c 读任何东西"
elif [ "$v2" = YES ] || [ "$v3" = YES ] || [ "$v4" = YES ]; then
    echo "  这个 App 有 root（旁证）：su 被拒，但敏感目录能读 —— 不走 su 的提权通道"
else
    echo "  这个 App 没有 root：su 被内核拒，敏感目录也读不到"
fi
echo "提示：① 是决定性的；能列 / 不算证据（/ 是 0755）。"
