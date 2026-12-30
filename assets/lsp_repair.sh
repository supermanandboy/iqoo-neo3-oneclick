#!/system/bin/sh
# 一键修复 LSPosed（amm 集成版）：从 APK 刷出加固 zygote_restart.sh 并强制软重启
set -u
D=/data/local/tmp
APK=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$APK" ]; then
    unzip -p "$APK" assets/zygote_restart.sh > "$D/zygote_restart.sh" 2>/dev/null && chmod 755 "$D/zygote_restart.sh"
fi
[ -s "$D/zygote_restart.sh" ] || { echo "没解出 zygote_restart.sh"; exit 1; }
exec sh "$D/zygote_restart.sh" --force "$@"