#!/system/bin/sh
# 复刻管理器保存 App Profile 时执行的那条命令，把 ksud 的原始报错打出来。
K=/data/adb/ksud
MU=$(pm list packages -U 2>/dev/null | grep -E 'sukisu|kernelsu' | sed -n 's/.*uid:\([0-9]*\).*/\1/p' | head -1)
OU=$(pm list packages -U 2>/dev/null | sed -n 's/.*package:com.pdroot.app uid:\([0-9]*\).*/\1/p' | head -1)
echo "manager uid=$MU  self uid=$OU"

CLI=""
for c in /data/app/*/me.weishu.kernelsu*/lib/arm64/libksud.so \
         /data/app/*/com.sukisu*/lib/arm64/libksud.so \
         /data/app/*/com.rifsxd.ksunext*/lib/arm64/libksud.so ; do
    [ -f "$c" ] && CLI="$c" && break
done
echo "manager libksud: $CLI"
if [ -n "$CLI" ]; then
    cp -f "$CLI" /data/local/tmp/libksud_test 2>/dev/null && \
        chmod 0755 /data/local/tmp/libksud_test && \
        echo "libksud 版本: $(/data/local/tmp/libksud_test --version 2>&1 | head -1)"
fi

echo "state dir: $(ls -la /data/adb/ksu/temporary-root 2>&1 | tr '\n' ' ')"
echo "status: $(/data/adb/ksud temporary-root status "$OU" 2>&1)"

if [ -z "$MU" ] || [ -z "$OU" ]; then
    echo "manager/self uid 取不到，跳过 apply 测试"
    exit 0
fi
J='{"name":"ammtest","currentUid":'"$OU"',"allowSu":false,"rootUseDefault":true,"uid":0,"gid":0,"groups":[],"capabilities":[],"context":"u:r:su:s0","namespace":0,"nonRootUseDefault":true,"umountModules":true,"flags":1}'
O=$(/data/adb/ksud temporary-root apply "$MU" permanent false "$J" 2>&1)
echo "apply(ksud) rc=$? out=$O"

if [ -x /data/local/tmp/libksud_test ]; then
    O2=$(/data/local/tmp/libksud_test temporary-root apply "$MU" permanent false "$J" 2>&1)
    echo "apply(libksud) rc=$? out=$O2"
fi
