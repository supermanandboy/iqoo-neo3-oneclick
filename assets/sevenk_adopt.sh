#!/system/bin/sh
# 适配 7kimisu / sevenk 分支面具（com.sevenk.core）
#   1) 它认 /data/adb/sevenk/bin/ksud（分支自己的 ksud，uapi 5），装上；
#   2) 内核认主只看 manager_uid，所以加载 ko 时把它的 uid 传进去就能认主；
#      这个脚本只负责摆文件 + 报告，不碰模块参数。
set -u
D=${AMM_DIR:-/data/local/tmp}
PKG=com.sevenk.core
log() { printf '[sevenk] %s\n' "$*"; }

pm list packages </dev/null 2>/dev/null | grep -qx "package:$PKG" || { log "未安装 $PKG，跳过"; exit 0; }

UID_=$(dumpsys package "$PKG" </dev/null 2>/dev/null | sed -n 's/.*userId=\([0-9][0-9]*\).*/\1/p' | head -1)
[ -n "$UID_" ] || UID_=$(pm list packages -U </dev/null 2>/dev/null | sed -n "s/.*package:$PKG uid:\([0-9][0-9]*\).*/\1/p" | head -1)
log "包=$PKG uid=${UID_:-?}"

APK=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -1)
SRC=$D/sevenk_ksud
[ -s "$SRC" ] || { [ -n "$APK" ] && unzip -p "$APK" assets/sevenk_ksud > "$SRC" 2>/dev/null; }
if [ -s "$SRC" ]; then
    mkdir -p /data/adb/sevenk/bin /data/adb/sevenk/log 2>/dev/null
    # 分支安装默认把 sevenk/bin/ksud 做成指向 /data/adb/ksud 的软链；
    # 直接 cp 会顺着软链把官方 ksud 覆盖掉（上一版就这么踩的）。
    # 这里先拆软链，再放成本体文件，两边各用各的。
    TGT=/data/adb/sevenk/bin/ksud
    if [ -L "$TGT" ]; then rm -f "$TGT" 2>/dev/null; fi
    cp -f "$SRC" "$TGT" 2>/dev/null
    chmod 0755 "$TGT" 2>/dev/null
    chown 0:0 "$TGT" 2>/dev/null
    chcon u:object_r:ksu_file:s0 /data/adb/sevenk /data/adb/sevenk/bin "$TGT" 2>/dev/null
    log "分支 ksud -> $TGT ($("$TGT" --version 2>&1 | head -1)) 官方 /data/adb/ksud 不动"
else
    log "WARN 取不到 sevenk_ksud 资产（APK 里少了）"
fi

KM=$(/data/adb/ksud debug package 2>/dev/null || /data/adb/sevenk/bin/ksud debug package 2>/dev/null || true)
log "内核算的管理器=${KM:-取不到}"
if [ -n "$KM" ] && [ "$KM" = "$PKG" ]; then
    log "认主 OK：内核认的就是 $PKG"
elif [ -n "$KM" ]; then
    log "还没认主：内核记的是 $KM，要按 $PKG(uid=${UID_:-?}) 重载模块（重启后第一次一键/换管理器）"
fi
exit 0
