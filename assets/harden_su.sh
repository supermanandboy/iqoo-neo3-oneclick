#!/system/bin/sh
# harden_su.sh — 收紧 su 的"免授权放行面"（不改内核，纯运行时）
#   融合自 iQOO 项目 harden_su.sh，改成本机 KSU 的 feature 接口。
#   用法：sh harden_su.sh            # 只检查
#         sh harden_su.sh --on       # 打开 shell_su_adb_only（uid2000 免授权消失）
#         sh harden_su.sh --off      # 关掉（恢复 Shizuku/shell 模式能拿 root）
#   ⚠ 打开后，通过 Shizuku 跑的纯手机流程（包括本工具的「一键」）会被拒 —— 只有 adb/本工具已 root 后启动的进程能拿 root。
D=/data/local/tmp
[ -f "$D/amm_lib.sh" ] && . "$D/amm_lib.sh" || { echo "缺 amm_lib.sh"; exit 1; }
amm_need_root
F=shell_su_adb_only
get() { $KSUD feature get "$F" 2>&1 | tr '\n' ' '; }
check() {
    echo "feature $F = $(get)"
    echo "uid2000 su  = $(su_test 2000)"
}
case "$1" in
"") check ;;
--on)
    $KSUD feature set "$F" 1 2>&1 | head -3
    check
    echo "注意：Shizuku 路径的脚本现在拿不到 root，需要 root 的操作请先由已授权 App（本工具）执行。"
    ;;
--off)
    $KSUD feature set "$F" 0 2>&1 | head -3
    check
    ;;
*) echo "用法: sh $0 [--on|--off]"; exit 2 ;;
esac
