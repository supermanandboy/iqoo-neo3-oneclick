#!/system/bin/sh
# SukiSU Nova（com.sukisu.nova）专用 late-load 脚本。
# 和 ksu_stage.sh 同一条 KernelSU 内核线，差异只有两处：
#   1) 管理器包名是 com.sukisu.nova
#   2) 打包进 APK 的 ksud 守护进程是混淆名 .so（各版本不同，脚本按 lib 目录里最大的 .so 认)
# 执行结果标记（KSU_LOADED / __INIT_DONE__ 等）与 ksu_stage.sh 保持一致，
# 上层日志解析只认这些标记，不改。
exec 2>&1
echo '[zayu] flow=ghostlock-init'
print_state() {
  echo "[zayu] $1 uid=$(id -u) seccomp=$(awk '/^Seccomp:/{print $2}' /proc/self/status) selinux=$(getenforce)"
}
print_state before-ksud
grep -E '^Cap' /proc/self/status
# 防重启核心：重复 late-load 是 panic 主因。本开机只要有任何 KSU 存活证据
#（内核模块常驻 / boot 标记），立刻按成功返回，一个系统状态都不碰。
module_resident() {
  grep -q '^kernelsu ' /proc/modules 2>/dev/null || [ -d /sys/module/kernelsu ] || [ -d /sys/module/ksu ]
}
ZAYU_MARK=/data/local/tmp/.zayu_done
ZAYU_BOOT=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if module_resident || { [ -f "$ZAYU_MARK" ] && [ "$(cat "$ZAYU_MARK" 2>/dev/null)" = "$ZAYU_BOOT" ] && [ -n "$ZAYU_BOOT" ]; }; then
  echo '[zayu] already active this boot; no late-load, no init, no state change'
  echo KSU_LOADED
  echo __INIT_DONE__
  echo '[zayu] stage complete'
  exit 0
fi
PKG=${KSU_MANAGER_PKG:-com.sukisu.nova}
APK=$(pm path "$PKG" 2>/dev/null | head -1 | cut -d: -f2)
LIBDIR=''
if [ -n "$APK" ]; then LIBDIR="$(dirname "$APK")/lib/arm64"; fi
KSUD=''
# 主探测：ksud 守护进程就是 manager APK lib/arm64 里最大的 .so
#（各版本混淆名不同，如最新版 libxxcngbxtxy.so 约 6.65M），直接按最大文件认，
# Nova 以后换什么名都不用改脚本
if [ -n "$LIBDIR" ]; then
  KSUD=$(ls -S "$LIBDIR"/*.so 2>/dev/null | head -1)
fi
# 极少情况：lib 目录里没有 .so 才按旧特征兜底（内容含 'ksud' 字符串的 ELF）
if [ ! -f "$KSUD" ] && [ -n "$LIBDIR" ]; then
  for f in "$LIBDIR"/*.so; do
    [ -f "$f" ] || continue
    if grep -aq 'ksud' "$f" 2>/dev/null; then KSUD="$f"; break; fi
  done
fi
# APK 目录拿不到（比如没 pm 权限）再搜 /data/app，同样按最大文件认
[ -f "$KSUD" ] || KSUD=$(find /data/app -path '*/com.sukisu.nova*/lib/arm64/*.so' 2>/dev/null | while IFS= read -r f; do
  sz=$(wc -c < "$f" 2>/dev/null || echo 0)
  echo "$sz $f"
done | sort -rn | head -1 | cut -d' ' -f2-)
[ -f "$KSUD" ] || KSUD=/data/adb/ksu/bin/ksud
if [ ! -f "$KSUD" ] && [ ! -x "$KSUD" ]; then echo '[zayu] ksud missing'; exit 1; fi
# Copy ksud to /data/local/tmp so it is always executable
# (/data/app may be mounted noexec on some devices).
KSUD_TMP=/data/local/tmp/ksud_run
cp -f "$KSUD" "$KSUD_TMP" 2>/dev/null
chmod 755 "$KSUD_TMP" 2>/dev/null
if [ -x "$KSUD_TMP" ]; then KSUD="$KSUD_TMP"; fi
echo "[zayu] ksud=$KSUD version=$($KSUD --version 2>&1 | head -1)"
# SukiSU 的内核模块同样叫 kernelsu；本开机如果已经常驻，late-load 会因重复
# 加载失败，但那不是这次链路的问题，直接跳到状态打印。
if module_resident; then
  echo '[zayu] kernelsu already resident; skipping late-load'
  KSU_RC=0
else
  # 重跑场景：上一轮 late-load 可能还在路上，最多等 5s 让它暴露；
  # 期间模块出现就不再发起第二次加载
  i=0
  while [ $i -lt 50 ] && ! module_resident && pgrep -f ksud >/dev/null 2>&1; do
    i=$((i+1)); sleep 0.1
  done
  if module_resident; then
    echo '[zayu] kernelsu showed up while waiting; skipping late-load'
    KSU_RC=0
  else
# KMI 从运行内核推导，不写死：
#   uname -r -> <major>.<minor>.<rest>-android<N>-...  =>  android<N>-<major>.<minor>
KMI="$(uname -r | grep -o 'android[0-9]*' | head -1)-$(uname -r | cut -d. -f1-2)"
# 还是 Permissive 时先清 bin assets，守护进程会重新解出正确标签的文件
rm -f /data/adb/ksu/bin/busybox /data/adb/ksu/bin/bootctl 2>/dev/null
rm -f /data/adb/ksu/bin/resetprop 2>/dev/null
mkdir -p /data/adb/ksu/bin
echo "[zayu] late-load kmi=$KMI"
"$KSUD" late-load --kmi "$KMI" --allow-shell --package-name "$PKG"
KSU_RC=$?
  fi
fi
echo "[zayu] late-load rc=$KSU_RC"
print_state after-ksud
i=0
while [ $i -lt 150 ]; do
  grep -q '^kernelsu ' /proc/modules && break
  i=$((i+1)); sleep 0.1
done
if module_resident; then
  echo KSU_LOADED
  # 落本开机标记：之后无论谁再跑这个脚本都走「已激活」闸门，绝不二次 late-load
  echo "$ZAYU_BOOT" > "$ZAYU_MARK" 2>/dev/null
  chmod 644 "$ZAYU_MARK" 2>/dev/null
else
  echo KSU_MISSING
fi
print_state after-module
echo '[zayu] ---- debug info begin ----'
"$KSUD" debug info 2>&1
echo "[zayu] debug info rc=$?"
echo 0 > /proc/sys/kernel/dmesg_restrict 2>/dev/null
echo 0 > /proc/sys/kernel/kptr_restrict 2>/dev/null
echo 0 > /sys/fs/selinux/enforce 2>/dev/null
KSU_INIT_RC=0
# ksud late-load 会 daemon 化，后台进程可能已经 setenforce(true)。
# 在任何 -x 测试前先强制 Permissive，保证 /data/adb/ksud 可访问。
echo 0 > /sys/fs/selinux/enforce 2>/dev/null
# 最多等 3s 让守护进程完成 install() -> /data/adb/ksud
i=0; while [ $i -lt 30 ] && [ ! -f /data/adb/ksud ]; do i=$((i+1)); sleep 0.1; done
chmod 755 /data/adb/ksud 2>/dev/null
if [ -x /data/adb/ksud ]; then
  KSUD=/data/adb/ksud
elif [ -x "$KSUD_TMP" ]; then
  KSUD="$KSUD_TMP"
fi
echo "[zayu] init ksud resolved to $KSUD"
echo '[zayu] init setup begin'
{
  echo __INIT_BEGIN__
  mkdir -p /data/adb/ksu/bin
  i=0; while [ $i -lt 300 ] && pgrep -f ksud_run >/dev/null 2>&1; do i=$((i+1)); sleep 0.1; done
  echo "[zayu] daemon wait: ${i}x0.1s"
  echo 0 > /sys/fs/selinux/enforce 2>/dev/null
  echo "[zayu] init ksud=$KSUD"
  if grep -q '^kernelsu ' /proc/modules 2>/dev/null; then
    echo '[zayu] late-load daemon completed; skipping redundant init stages'
  else
    echo "[zayu] ksud not executable or module not loaded; ksud=$KSUD"
    KSU_INIT_RC=1
  fi
  if [ $KSU_INIT_RC -eq 0 ]; then
    echo '[zayu] init stages complete'
    echo __INIT_DONE__
  else
    echo __INIT_FAILED__
  fi
}
# 这里不启动管理器：父进程等 kernelsu 常驻后自己做 force-stop + start，
# 现在启动会缓存死驱动 fd，出现「打开显示越狱模式然后自己退出」。
KSU_FINAL_ENFORCE=$(getenforce)
echo "[zayu] enforce=$KSU_FINAL_ENFORCE after init stages"
if [ $KSU_INIT_RC -eq 0 ]; then
  echo '[zayu] stage complete'
else
  echo '[zayu] stage incomplete: init stage failed'
fi
