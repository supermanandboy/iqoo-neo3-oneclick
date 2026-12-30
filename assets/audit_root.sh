#!/system/bin/sh
# audit_root.sh — 审计"谁能拿到 root"（只读，不改状态）
#   融合自 iQOO-Neo3-temp-root 的 audit_root.sh，改成通用 KernelSU 判据。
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

MGR=$(manager_pkg); MU=$(uid_of "$MGR")
ALN=$(al_count)
f() { printf '  %-20s %s\n' "$1" "$2"; }

echo "════════ 身份 ════════"
f "当前" "uid=$(id -u) 域=$(cat /proc/self/attr/current 2>/dev/null)"
f "管理器" "${MGR:-未找到} uid=${MU:-?}"
f "设备" "$(getprop ro.product.brand) $(getprop ro.product.model) / Android $(getprop ro.build.version.release) / kernel $(uname -r)"

echo
echo "════════ ① 内核 allowlist（真授权表）════════"
if [ -f "$AL" ]; then
    f "文件" "$AL $(wc -c < "$AL" 2>/dev/null) B，${ALN} 条"
    ok=0; no=0; i=0
    for k in $(al_keys); do
        [ -n "$k" ] || continue
        i=$((i + 1))
        u=$(uid_of "$k")
        [ -z "$u" ] && { printf '    %02d %-32s 未安装\n' "$i" "$k"; continue; }
        r=$(su_test "$u")
        case "$r" in YES) ok=$((ok+1));; *) no=$((no+1));; esac
        printf '    %02d %-32s uid=%-6s %s\n' "$i" "$k" "$u" "$([ "$r" = YES ] && echo '← 有 root' || echo '（已失效）')"
    done
    echo "    小计：有 root $ok 个，失效 $no 个"
else
    f "文件" "不存在：没有任何授权"
fi

echo
echo "════════ ② shell(uid 2000) 免授权？════════"
FEAT=$($KSUD feature get shell_su_adb_only 2>&1 | tr '\n' ' ')
f "feature" "$FEAT"
r=$(su_test 2000)
if [ "$r" = YES ]; then
    echo "  ❌ uid 2000 能直接 su 到 root：Shizuku / MT 管理器 的 shell 模式都借这条路"
else
    echo "  ✅ uid 2000 拿不到 root"
fi

echo
echo "════════ ③ 管理器身份是否对得上 ════════"
f "ksud 认的管理器" "$($KSUD debug package 2>&1 | head -1)"
f "已装管理器" "$(pm list packages </dev/null 2>/dev/null | sed -n 's/package://p' | grep -E '^(me\.weishu\.kernelsu|com\.rifsxd\.ksunext|com\.sukisu\.|com\.laity\.iqooksu)' | tr '\n' ' ')"
if [ -n "$MU" ] && [ "$($KSUD debug package 2>&1 | head -1)" != "$MGR" ]; then
    echo "  ⚠ 内核认的管理器和实际在用的不是同一个 —— 管理器写 profile 会被拒（列表空/更新失败的真因之一）"
fi

echo
echo "════════ ④ su 入口与常驻进程 ════════"
f "/system/bin/su" "$(ls -l /system/bin/su 2>/dev/null | awk '{print $1,$3,$5"B"}')"
f "su 自测" "$(/system/bin/su -c 'id' 2>&1 | head -1)"
f "sud / sulogd" "sud=$(pidof sud 2>/dev/null || echo 无) sulogd=$(pidof sulogd 2>/dev/null || echo 无)"

echo
echo "════════ 结论 ════════"
if [ "$ALN" -gt 0 ] && [ "$ok" -gt 0 ]; then
    echo "  root 是真实有效的：allowlist 里 $ok 个 uid 实测 su 能到 uid=0"
    echo "  管理器列表空/更新 App Profile 失败 = 管理器写 profile 的通道问题，不是没 root"
else
    echo "  没检测到有效授权：如果应用里显示有 root，说明走的是别的通道，需要看 doDiag 日志"
fi
echo "（本脚本只读：没有写 allowlist、没有改 feature）"
