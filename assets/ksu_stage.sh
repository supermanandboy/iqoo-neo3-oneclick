#!/system/bin/sh
exec 2>&1
echo '[ksu] flow=ghostlock-init'
print_state() {
  echo "[ksu] $1 uid=$(id -u) seccomp=$(awk '/^Seccomp:/{print $2}' /proc/self/status) selinux=$(getenforce)"
}
print_state before-ksud
grep -E '^Cap' /proc/self/status
PKG=${KSU_MANAGER_PKG:-me.weishu.kernelsu}
APK=$(pm path "$PKG" 2>/dev/null | head -1 | cut -d: -f2)
KSUD=''
if [ -n "$APK" ]; then KSUD="$(dirname "$APK")/lib/arm64/libksud.so"; fi
[ -x "$KSUD" ] || KSUD=$(find /data/app -path '*/me.weishu.kernelsu*/lib/arm64/libksud.so' 2>/dev/null | head -1)
[ -x "$KSUD" ] || KSUD=/data/adb/ksu/bin/ksud
if [ ! -f "$KSUD" ] && [ ! -x "$KSUD" ]; then echo '[ksu] ksud missing'; exit 1; fi
# Copy ksud to /data/local/tmp so it is always executable
# (/data/app may be mounted noexec on some devices).
KSUD_TMP=/data/local/tmp/ksud_run
cp -f "$KSUD" "$KSUD_TMP" 2>/dev/null
chmod 755 "$KSUD_TMP" 2>/dev/null
if [ -x "$KSUD_TMP" ]; then KSUD="$KSUD_TMP"; fi
echo "[ksu] ksud=$KSUD version=$($KSUD --version 2>&1 | head -1)"
# KernelSU may already be resident from an earlier chain in this boot.
# late-load would then fail on the duplicate module, and that failure
# says nothing about this exploit -- skip straight to the state print.
if grep -q '^kernelsu ' /proc/modules 2>/dev/null; then
  echo '[ksu] kernelsu already resident; skipping late-load'
  KSU_RC=0
else
# Derive the KMI from the running kernel instead of hardcoding it:
#   uname -r -> <major>.<minor>.<rest>-android<N>-...  =>  android<N>-<major>.<minor>
# late-load's --kmi names the module ABI, and a wrong one loads a ko
# that refuses to resolve symbols against this image.
KMI="$(uname -r | grep -o 'android[0-9]*' | head -1)-$(uname -r | cut -d. -f1-2)"
# Pre-clean bin assets while SELinux is still Permissive.
# The daemon will re-extract them; leftover files with wrong
# labels cause EACCES after Enforcing is restored.
rm -f /data/adb/ksu/bin/busybox /data/adb/ksu/bin/bootctl 2>/dev/null
rm -f /data/adb/ksu/bin/resetprop 2>/dev/null
mkdir -p /data/adb/ksu/bin
echo "[ksu] late-load kmi=$KMI"
"$KSUD" late-load --kmi "$KMI" --allow-shell --package-name "$PKG"
KSU_RC=$?
fi
echo "[ksu] late-load rc=$KSU_RC"
print_state after-ksud
i=0
while [ $i -lt 50 ]; do
  grep -q '^kernelsu ' /proc/modules && break
  i=$((i+1)); sleep 0.1
done
if grep -q '^kernelsu ' /proc/modules; then echo KSU_LOADED; else echo KSU_MISSING; fi
print_state after-module
echo '[ksu] ---- debug info begin ----'
"$KSUD" debug info 2>&1
echo "[ksu] debug info rc=$?"
echo 0 > /proc/sys/kernel/dmesg_restrict 2>/dev/null
echo 0 > /proc/sys/kernel/kptr_restrict 2>/dev/null
echo 0 > /sys/fs/selinux/enforce 2>/dev/null
KSU_INIT_RC=0
# ksud late-load daemonises; its background process may have
# already called setenforce(true) from init.c.  Force permissive
# before any -x test so /data/adb/ksud is accessible.
echo 0 > /sys/fs/selinux/enforce 2>/dev/null
# Wait up to 3s for the daemon to finish install() -> /data/adb/ksud.
i=0; while [ $i -lt 30 ] && [ ! -f /data/adb/ksud ]; do i=$((i+1)); sleep 0.1; done
chmod 755 /data/adb/ksud 2>/dev/null
if [ -x /data/adb/ksud ]; then
  KSUD=/data/adb/ksud
elif [ -x "$KSUD_TMP" ]; then
  KSUD="$KSUD_TMP"
fi
echo "[ksu] init ksud resolved to $KSUD"
echo '[ksu] init setup begin'
{
  echo __INIT_BEGIN__
  mkdir -p /data/adb/ksu/bin
  # Wait for ksud daemon to finish (restorecon, ensure_binaries, etc.)
  # so the init stages see correctly-labelled files and skip re-extraction.
  i=0; while [ $i -lt 300 ] && pgrep -f ksud_run >/dev/null 2>&1; do i=$((i+1)); sleep 0.1; done
  echo "[ksu] daemon wait: ${i}x0.1s"
  echo 0 > /sys/fs/selinux/enforce 2>/dev/null
  echo "[ksu] init ksud=$KSUD"
  # In late-load mode the kernel skips post-fs-data / boot-completed
  # events (dispatch.c: ksu_late_loaded), and the daemon already ran
  # ensure_binaries, restorecon, sepolicy, and module scripts.
  # Just verify the daemon left a working ksud and the module is live.
  if grep -q '^kernelsu ' /proc/modules 2>/dev/null; then
    echo '[ksu] late-load daemon completed; skipping redundant init stages'
  else
    echo "[ksu] ksud not executable or module not loaded; ksud=$KSUD"
    KSU_INIT_RC=1
  fi
  if [ $KSU_INIT_RC -eq 0 ]; then
    echo '[ksu] init stages complete'
    echo __INIT_DONE__
  else
    echo __INIT_FAILED__
  fi
}
# The parent watches this file to decide whether the handoff is
# complete.  __INIT_DONE__ is only written when every stage returned 0.
# 644, not 666: the root worker's umask may leave it 0600, and the
# parent (uid 2000) has to read it -- but there is no reason to make a
# root-written log world-writable.
# ---- NO manager launch here -----------------------------------------
# Do not `am start` the manager from this script.  This runs before the
# parent has confirmed that the driver is up and configured; a manager
# started now caches a dead driver fd (libksud opens it once and keeps
# it), which is exactly the 'manager opens, shows jailbreak mode, then
# closes itself' symptom.  The parent owns the manager lifecycle: it
# waits for `kernelsu` to become resident and only then does one
# force-stop + start.  Leave the app alone here.
KSU_FINAL_ENFORCE=$(getenforce)
echo "[ksu] enforce=$KSU_FINAL_ENFORCE after init stages"
# Success is the module being resident and the init stages returning 0.
# SELinux state is NOT part of it: ksud restores Enforcing on its own
# once the driver is up (and that is the healthy end state -- the
# framework only works with policy enforced).  Requiring Permissive
# here flagged a perfectly good handoff as incomplete.
if [ $KSU_INIT_RC -eq 0 ]; then
  echo '[ksu] stage complete'
else
  echo '[ksu] stage incomplete: init stage failed'
fi
