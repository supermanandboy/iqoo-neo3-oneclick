#!/system/bin/sh
devline() {
    echo "[dev] $(getprop ro.product.brand) $(getprop ro.product.model) · $(getprop ro.product.device) · Android $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk)) · $(uname -r)"
}

devline

# 联网闸门：远端 stop 就整体退出（exit 9）
_GD=${D:-${AMM_DIR:-/data/local/tmp}}
_apk=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$_apk" ] && { [ ! -s "$_GD/amm_gate.sh" ] || [ "$_apk" -nt "$_GD/amm_gate.sh" ]; }; then
    unzip -p "$_apk" assets/amm_gate.sh > "$_GD/amm_gate.sh.tmp" 2>/dev/null && mv -f "$_GD/amm_gate.sh.tmp" "$_GD/amm_gate.sh"
    chmod 755 "$_GD/amm_gate.sh" 2>/dev/null
fi
sh "$_GD/amm_gate.sh" || exit 9
# fastroot.sh — 不等 load1 的取 root 快通道
# 给「一键」卡在「等系统稳定（load1 达标）」的机器用：load1 是 Java 写死阈值 5.0，
# Neo3 上常年 15+，等 10 分钟也过不去。这里跳过等待，先清残留再直接跑 exploit。
set -u
D=${AMM_DIR:-/data/local/tmp}
log() { echo "[fastroot] $*"; }

if [ -x "$D/su2" ] && [ "$("$D/su2" -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ]; then
    log "已有临时 root，不用再跑"; exit 0
fi

l1() { cut -d' ' -f1 /proc/loadavg 2>/dev/null; }
up() { cut -d. -f1 /proc/uptime 2>/dev/null; }
log "跑之前 uptime=$(up)s load1=$(l1)"

# 只清 uid 2000 自己的残留（Shizuku 壳里起的），root 属主的别碰
for p in $(ps -A -o pid=,uid=,name= 2>/dev/null | awk '$2==2000 && $3 ~ /ghostlock|t98260|escalate_233|preload/ {print $1}'); do
    [ "$p" = "$$" ] && continue
    kill -9 "$p" 2>/dev/null && log "清残留 pid=$p"
done
sleep 2
log "清理后 load1=$(l1)"

[ -x "$D/ghostlock_pd1981" ] || { log "没有 $D/ghostlock_pd1981，先在 App 里点一次「一键」把资产传上来"; exit 2; }

log "直接跑提权链（不等 load）"
cd "$D" || exit 2
timeout 300 sh ./ghostlock_pd1981 > "$D/fastroot.log" 2>&1
rc=$?
tail -n 15 "$D/fastroot.log" 2>/dev/null
log "退出码 $rc；找 ROOT5_OK：$(grep -c 'ROOT5_OK' "$D/fastroot.log" 2>/dev/null | head -n 1)"

if [ -x "$D/su2" ] && [ "$("$D/su2" -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ]; then
    log "OK 临时 root 已就绪：$D/su2 -> uid 0，现在点「一键」会直接加载 KSU"
else
    log "还没成：看 $D/fastroot.log 尾部；exploit 一次开机只跑一次的机器要重启再来"
fi
exit 0
