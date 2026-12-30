#!/system/bin/sh
# v15 分步版：每次点一下只干一件事，按顺序推进
#   ① 抽 root（不装 KSU）
#   ② 加载 KSU 模块（koreloc + insmod）
#   ③ 管理器对齐（SELinux permissive + profile + ksud）
#   ④ 软重启 zygote，让 Zygisk Next / LSPosed 注入
# 判断依据全部是“现场实测”，不靠记录文件猜：
#   root  -> su2 -c 'id -u' == 0
#   KSU   -> /proc/modules 里有 kernelsu
#   对齐  -> /data/local/tmp/.stage_aligned 里记的 boot_id 与本次相同
D=${GHOSTLOCK_KSU_DIR:-/data/local/tmp}
EXP=$D/ghostlock_pd1981_real
LOG=$D/neo3_try.log
MARK=$D/.stage_aligned
notify(){ /system/bin/cmd notification post -S bigtext -t '临时Root' 'pd1981root' "$1" >/dev/null 2>&1; }
isroot(){ [ -x "$D/su2" ] && timeout 6 "$D/su2" -c 'id -u' 2>/dev/null | grep -qx 0; }
ksulive(){ grep -qa '^kernelsu ' /proc/modules 2>/dev/null; }
bid(){ cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -d '\r\n'; }
aligned(){ [ -f "$MARK" ] && [ "$(cat "$MARK" 2>/dev/null | tr -d '\r\n')" = "$(bid)" ]; }

# ═══════════════════════════════════════════════════════════════
# 守护：只负责抽 root，抽到就通知并退出（不碰 KSU，尽量缩短危险期）
# ═══════════════════════════════════════════════════════════════
if [ "$1" = "--oc-guard" ]; then
  exec </dev/null >>"$D/oc_guard.log" 2>&1
  trap '' PIPE
  echo "=== guard start $(date) ==="
  rm -f "$D/syms.txt" 2>/dev/null
  u=""; i=0
  while [ $i -lt 200 ]; do
    if grep -q ghostlock_su /proc/net/unix 2>/dev/null; then
      u=$(timeout 6 "$D/su2" -c 'id -u' 2>/dev/null | tr -d '\r\n')
      [ "$u" = "0" ] && break
    fi
    sleep 1; i=$((i+1))
  done
  if [ "$u" != "0" ]; then
    echo "[guard] no root after ${i}s"
    notify '① 没抽到 root，重启手机后再按'
    exit 1
  fi
  echo "[guard] root uid=0 at ${i}s"
  notify '① root 到手。再按一次「一键」进入第②步：加载 KSU'
  echo "=== guard end $(date) ==="
  exit 0
fi

# ═══════════════════════════════════════════════════════════════
# 分步调度
# ═══════════════════════════════════════════════════════════════
echo "[stage] $(date) root=$(isroot && echo yes || echo no) ksu=$(ksulive && echo yes || echo no) aligned=$(aligned && echo yes || echo no)"

# ── 已有 root：往后推进 ───────────────────────────────────────
if isroot; then
  if ! ksulive; then
    # ② 加载模块
    notify '② 正在加载 KSU 模块…'
    KB=$(cat "$D/Kaslr.txt" 2>/dev/null | tr -d '\r\n')
    case "$KB" in
      ''|0000000000000000)
        KB=$(grep -a 'slide-perf-ok' "$LOG" 2>/dev/null | tail -1 | sed -n 's/.*base=\([0-9a-f]\{16\}\).*/\1/p')
        [ -n "$KB" ] && printf '%s\n' "$KB" > "$D/Kaslr.txt"
        ;;
    esac
    echo "[stage] kaslr=$KB"
    timeout 120 "$D/su2" -c 'sh /data/local/tmp/ksu_min.sh' >>"$D/stage_ksu.log" 2>&1
    echo "[stage] ksu_min rc=$? modules=$(grep -E '^kernelsu ' /proc/modules 2>/dev/null || echo none)"
    if ksulive; then
      notify '② KSU 模块已加载。再按一次「一键」进入第③步：管理器对齐'
    else
      notify '② KSU 没加载上，看 stage_ksu.log；重启后从第①步再来'
    fi
    exit 0
  fi

  if ! aligned; then
    # ③ 管理器对齐
    notify '③ 正在对齐管理器（SELinux permissive / profile / ksud）…'
    printf '%s 11928\n' "$(bid)" > "$D/.ksu_mgr_uid"
    timeout 240 "$D/su2" -c 'KSU_DIR=/data/local/tmp KSU_MANAGER_PKG=com.sukisu.ultra KSU_MANAGER_UID=11928 KSU_KEEP_PERMISSIVE=1 KSU_LAUNCH_MANAGER=0 sh /data/local/tmp/ksu_boot.sh' >>"$D/stage_boot.log" 2>&1
    rc=$?
    echo "[stage] ksu_boot rc=$rc enforce=$(cat /sys/fs/selinux/enforce 2>/dev/null)"
    printf '%s\n' "$(bid)" > "$MARK"
    am force-stop com.sukisu.ultra >/dev/null 2>&1
    sleep 1
    monkey -p com.sukisu.ultra -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
    notify '③ 管理器对齐完成。再按一次「一键」进入第④步：软重启 zygote 让 Zygisk 生效'
    exit 0
  fi

  # ④ 软重启 zygote
  notify '④ 正在软重启 zygote，屏幕会黑一下、App 全部重启，属正常…'
  rm -f "$MARK" 2>/dev/null
  timeout 600 "$D/su2" -c 'sh /data/local/tmp/zygote_restart.sh' >>"$D/zygote_restart.log" 2>&1
  echo "[stage] zygote_restart rc=$?"
  sleep 8
  echo "[stage] zygote=$(pidof zygote64) zn=$(pidof zn-daemon) lspd=$(pidof lspd) boot=$(getprop sys.boot_completed)"
  am force-stop com.sukisu.ultra >/dev/null 2>&1
  sleep 1
  monkey -p com.sukisu.ultra -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  notify '④ 完成：Zygisk Next / LSPosed 已注入 zygote。软重启会带走临时 root，要 root 就从第①步再来一轮'
  exit 0
fi

# ── 没有 root：只抽 root（第①步） ───────────────────────────
for _p in $(ps -A -o pid=,uid=,name= 2>/dev/null | awk '$2==2000 && $3 ~ /ghostlock_pd1981_real/ {print $1}'); do
  kill -9 "$_p" 2>/dev/null
done
rm -f "$D"/.perfleak* 2>/dev/null
rm -f "$D/oc_guard.log" 2>/dev/null
setsid sh "$0" --oc-guard </dev/null >/dev/null 2>&1 &
echo "[stage] guard pid=$!"
timeout 240 env GHOSTLOCK_ROOT5=1 GHOSTLOCK_KSU=1 \
    GHOSTLOCK_FILE_HIJACK=1 GHOSTLOCK_FOPS_HIJACK=1 "$EXP" >>"$LOG" 2>&1
echo "[stage] exploit rc=$?"
if isroot; then
  notify '① root 到手。再按一次「一键」进入第②步：加载 KSU'
  echo ROOT5_OK
  exit 0
fi
notify '① 没抽到 root，重启手机后再按'
exit 1
