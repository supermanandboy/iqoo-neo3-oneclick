#!/system/bin/sh
# modules.sh — 模块状态 + 挂载/应用（融合 iQOO 项目的 apply_modules 思路，改用 ksud 官方接口）
#   用法：sh modules.sh              # 只列状态
#         sh modules.sh --mount      # 让 ksud 跑一次 post-fs-data/services（挂载模块）
#         sh modules.sh --zygote     # 挂载后软重启 zygote（Zygisk 类模块需要）
#         sh modules.sh --enable <id> / --disable <id>
D=/data/local/tmp
[ -f "$D/amm_lib.sh" ] && . "$D/amm_lib.sh" || { echo "缺 amm_lib.sh"; exit 1; }
amm_need_root

list() {
    ML=$($KSUD module list 2>/dev/null)
    [ -n "$ML" ] || { echo "ksud module list 无输出"; return 1; }
    echo "$ML" | awk '
        /"id"/       { id=$0 }
        /"name"/     { name=$0 }
        /"version"/  { ver=$0 }
        /"mount"/    { mt=$0 }
        /"remove"/   { rm=$0 }
        /}/ {
            gsub(/.*"id": "|".*/, "", id); gsub(/.*"name": "|".*/, "", name)
            gsub(/.*"version": "|".*/, "", ver); gsub(/.*"mount": "|".*/, "", mt); gsub(/.*"remove": "|".*/, "", rm)
            st = (rm=="true") ? "待卸载" : ((mt=="true") ? "已挂载" : "未挂载")
            printf "  %-20s %-10s %-22s %s\n", id, st, ver, name
            id=""; name=""; ver=""; mt=""; rm=""
        }'
}
status() {
    echo "── 模块 ──"
    list
    echo "  overlay /system : $(grep -c 'overlay /system' /proc/1/mounts 2>/dev/null)"
    echo "  系统证书        : $(ls /system/etc/security/cacerts 2>/dev/null | wc -l) 个"
    Z=$(pidof zygote64 2>/dev/null | awk '{print $1}'); [ -z "$Z" ] && Z=$(pidof zygote 2>/dev/null | awk '{print $1}')
    echo "  zygote($Z) anon:zn = $(grep -c 'anon:zn' /proc/$Z/maps 2>/dev/null)"
    echo "  zn-daemon       : $(pidof zn-daemon 2>/dev/null || echo 无)"
}

case "$1" in
"") status ;;
--mount)
    echo ">> ksud post-fs-data"; $KSUD post-fs-data 2>&1 | tail -5
    echo ">> ksud services";     $KSUD services 2>&1 | tail -5
    status ;;
--zygote)
    $KSUD post-fs-data 2>&1 | tail -3
    $KSUD services 2>&1 | tail -3
    amm_get zygote_restart.sh && sh "$D/zygote_restart.sh" 2>&1 | tail -8
    status ;;
--enable)
    [ -n "$2" ] || { echo "用法: sh $0 --enable <模块id>"; exit 2; }
    $KSUD module enable "$2" 2>&1 | tail -2; status ;;
--disable)
    [ -n "$2" ] || { echo "用法: sh $0 --disable <模块id>"; exit 2; }
    $KSUD module disable "$2" 2>&1 | tail -2; status ;;
*) echo "用法: sh $0 [--mount|--zygote|--enable <id>|--disable <id>]"; exit 2 ;;
esac
