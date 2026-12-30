#!/system/bin/sh
# grant.sh — 授权 / 清记录 / 验证（融合版：保留 temporary-root 通道，并补上实测验证）
#   用法：
#     sh grant.sh --list                     # 看内核 allowlist + 每个 uid 实测有没有 root
#     sh grant.sh <包名|uid> verify          # 只验证，不动任何东西
#     sh grant.sh <包名|uid> grant           # 写内核 App Profile（需要 ksud 有 temporary-root）
#     sh grant.sh <包名|uid> clear           # 清过期临时授权
D=/data/local/tmp
[ -f "$D/amm_lib.sh" ] && . "$D/amm_lib.sh" || { echo "缺 amm_lib.sh"; exit 1; }
amm_need_root

# ksud 候选：/data/adb/ksud，其次管理器 APK 自带的那个（版本可能更新、带 temporary-root）
CLIS="$KSUD"
for f in /data/app/*/*/lib/arm64/libksud.so; do
    [ -f "$f" ] || continue
    case "$($f --version 2>&1 | head -1)" in ksud*) CLIS="$CLIS $f" ;; esac
done
has_tr() { for c in $CLIS; do [ "$($c temporary-root 2>&1 | head -1 | grep -c Usage)" -gt 0 ] 2>/dev/null && { echo "$c"; return 0; }; done; return 1; }

list() {
    echo "── allowlist（$(al_count) 条）──"
    i=0
    for k in $(al_keys); do
        [ -n "$k" ] || continue
        i=$((i + 1))
        u=$(uid_of "$k")
        printf '  %02d %-32s uid=%-6s %s\n' "$i" "$k" "${u:-?}" "$([ -n "$u" ] && { [ "$(su_test "$u")" = YES ] && echo '有 root' || echo '失效'; } || echo '未安装')"
    done
}

MODE=verify
PKG=""
case "$1" in
--list) list; exit 0 ;;
"") echo "用法: sh $0 [--list|<包名|uid> [grant|clear|verify]]"; exit 2 ;;
*) PKG=$1; [ -n "$2" ] && MODE=$2 ;;
esac

OU=$(uid_of "$PKG")
[ -z "$OU" ] && { echo "FAIL: 取不到 $PKG 的 uid"; exit 1; }
echo "目标: $PKG uid=$OU 模式=$MODE"

if [ "$MODE" = verify ]; then
    echo "在 allowlist: $(al_keys | grep -qxF "$PKG" 2>/dev/null && echo 是 || echo 否)"
    echo "实测 su: $(su_test "$OU")"
    /system/bin/sh "$D/check_app_root.sh" "$PKG" 2>/dev/null | tail -12
    exit 0
fi

TR=$(has_tr)
if [ -z "$TR" ]; then
    echo "✘ 这套 ksud 没有 temporary-root 子命令（当前 $($KSUD --version 2>&1 | head -1)）"
    echo "  说明：这个通道在 KernelSU 官方 3.3.x 里被移除了。"
    echo "  现在的授权只能由管理器写内核；本脚本的 verify 可以随时确认到底有没有 root。"
    echo "  allowlist 现有 $(al_count) 条，实测结果："
    list
    exit 3
fi
echo "用: $TR"

MU=$(uid_of "$(manager_pkg)")
if [ "$MODE" = clear ] || [ "$MODE" = both ]; then
    O=$($TR temporary-root clear "$OU" 2>&1); echo "clear rc=$? out=$O"
fi
if [ "$MODE" = clear ]; then
    echo "status: $($TR temporary-root status "$OU" 2>&1 | tr '\n' ' ')"
    exit 0
fi

J='{"name":"'"$PKG"'","currentUid":'"$OU"',"allowSu":true,"rootUseDefault":true,"rootTemplate":null,"uid":0,"gid":0,"groups":[],"capabilities":[],"context":"u:r:ksu:s0","namespace":0,"nonRootUseDefault":true,"umountModules":true,"rules":"","flags":1}'
O=$($TR temporary-root apply "${MU:-0}" permanent false "$J" 2>&1)
echo "apply rc=$? out=$O"
echo "内核侧 status: $($TR temporary-root status "$OU" 2>&1 | tr '\n' ' ')"
echo "实测 su: $(su_test "$OU")"
