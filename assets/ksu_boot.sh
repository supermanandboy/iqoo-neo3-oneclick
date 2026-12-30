#!/system/bin/sh
devline() {
    echo "[dev] $(getprop ro.product.brand) $(getprop ro.product.model) · $(getprop ro.product.device) · Android $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk)) · $(uname -r)"
}

devline
# PD1981 非 GKI KSU：每次临时 root 后重定位、加载并补齐用户态阶段。
set -u
# ksud 不再走 Java 上传（6MB 走 Shizuku 管道会 EPIPE）；这里按需从 APK 补回真的
_GD=${KSU_DIR:-/data/local/tmp}
_apk=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$_apk" ]; then
    _sz=$(stat -c %s "$_GD/ksud" 2>/dev/null || echo 0)
    if [ "${_sz:-0}" -lt 1000000 ] 2>/dev/null; then
        rm -f "$_GD/ksud" 2>/dev/null
        unzip -p "$_apk" assets/ksud > "$_GD/ksud" 2>/dev/null && chmod 755 "$_GD/ksud" 2>/dev/null
        echo "[fuse] ksud 补回 $(stat -c %s "$_GD/ksud" 2>/dev/null || echo 0) B"
    fi
fi

DIR=${KSU_DIR:-/data/local/tmp}
LOG=$DIR/ksu_boot.log
LOCK=$DIR/.ksu_boot.lock
ORIG_ENFORCE=
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

# ---- 管理器选择：手动优先，其次自动扫 ----
pkg_installed() { pm list packages </dev/null 2>/dev/null | grep -qx "package:$1"; }

# 手动：环境变量 KSU_MANAGER_PKG → $DIR/.ksu_mgr_pkg → /sdcard/amm_mgr.txt
# 只写一行包名（也可写编号，manager_scan.sh --pin 会帮你转成包名）。
manual_mgr_pkg() {
    for _f in "$DIR/.ksu_mgr_pkg" /storage/emulated/0/amm_mgr.txt /sdcard/amm_mgr.txt; do
        [ -s "$_f" ] || continue
        _v=$(head -n 1 "$_f" 2>/dev/null | tr -d '\r' | tr -d ' \t')
        case "$_v" in ''|'#'*) continue ;; esac
        echo "$_v"
        return 0
    done
    return 1
}

# 自动：内核现在认的（还装着）→ 已知分支列表 → 名字启发（ksu/suki/misu/magisk）
auto_mgr_pkg() {
    _km=$(/data/adb/ksud debug package 2>/dev/null || true)
    if [ -n "$_km" ] && pkg_installed "$_km"; then echo "$_km"; return 0; fi
    for _c in com.sevenk.core me.weishu.kernelsu com.sukisu.nova com.rifsxd.ksunext com.sukisu.ultra com.laity.iqooksu; do
        if pkg_installed "$_c"; then echo "$_c"; return 0; fi
    done
    for _c in $(pm list packages </dev/null 2>/dev/null | sed -n 's/^package://p' | grep -Ei 'ksu|suki|misu|magisk' | head -n 20); do
        if pkg_installed "$_c"; then echo "$_c"; return 0; fi
    done
    return 1
}

PKG=${KSU_MANAGER_PKG:-com.sukisu.nova}
MGR_SRC=env
_MAN=$(manual_mgr_pkg || true)
if [ -n "${_MAN:-}" ]; then
    if pkg_installed "$_MAN"; then
        PKG=$_MAN; MGR_SRC=manual
    else
        log "手动指定的管理器 $_MAN 没装，改自动扫"
        _MAN=""
    fi
fi
if [ -z "${_MAN:-}" ] || [ "$MGR_SRC" != manual ]; then
    if pkg_installed "$PKG"; then MGR_SRC=env; else
        _AUTO=$(auto_mgr_pkg || true)
        if [ -n "${_AUTO:-}" ]; then PKG=$_AUTO; MGR_SRC=auto; else MGR_SRC=none; fi
    fi
fi
if [ "${AMM_RESOLVE_ONLY:-0}" = 1 ]; then
    echo "RESOLVE $MGR_SRC $PKG"
    exit 0
fi
log "管理器：$PKG（来源 $MGR_SRC）"

fix_manager_libksud() {
    _apk=$(pm path "$PKG" </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
    [ -n "$_apk" ] || return 0
    _nl=$(dirname "$_apk")/lib/arm64
    [ -d "$_nl" ] || return 0
    # 以前这里把 nativeLibraryDir 里每个 .so 都当可执行程序跑一遍 --version。
    # 那些是共享库，不是可执行文件，跑起来会 SIGILL，而且这个 SIGILL 会把整个
    # 脚本带走（上一版就死在这一步）。ksud 本体是这里最大的那个 .so（约 6 MB）。
    _src=$(ls -S "$_nl"/*.so 2>/dev/null | head -n 1)
    if [ -z "$_src" ] || [ "$(stat -c %s "$_src" 2>/dev/null || echo 0)" -lt 4000000 ]; then
        log "WARN: 找不到管理器里的 ksud 本体（最大的 .so 小于 4MB）"
        return 0
    fi
    case $("$_src" --version 2>/dev/null) in
        ksud*) ;;
        *) log "WARN: 最大的 .so 不是 ksud（$("$_src" --version 2>&1 | head -n 1)）" ;;
    esac
    # 管理器写死了 <nativeLibraryDir>/libksud.so，加固后这个文件不存在，
    # 于是它每次保存都是 exit 127。这里放一个脚本顶上：记录调用，再转给本体。
    _w=$_nl/libksud.so
    touch /data/local/tmp/libksud_calls.log /data/local/tmp/libksud_err.log 2>/dev/null
    chmod 666 /data/local/tmp/libksud_calls.log /data/local/tmp/libksud_err.log 2>/dev/null
    if [ -f "$_w" ] && grep -q '^#PROBE4' "$_w" 2>/dev/null; then
        log "libksud.so 探针已存在"
        return 0
    fi
    rm -f "$_w" 2>/dev/null
    cat > "$_w" <<WRAP
#!/system/bin/sh
#PROBE4
REAL="$_src"
D=/data/local/tmp

L=\$D/libksud_calls.log
E=\$D/libksud_err.log
echo "\$(date +%H:%M:%S) uid=\$(id -u) \$*" >> "\$L" 2>/dev/null
case "\$1 \$2" in
    "debug su")
        if [ ! -e "\$D/.no_shim" ]; then
            # 内核 su 兼容：execve("/system/bin/su") 会被内核 hook 接管，
            # 直接给我们一个按 default_root_profile 提权的 root 壳，不需要真实文件。
            if [ -e "\$D/.sucompat" ] || [ -x /system/bin/su ]; then
                echo "\$(date +%H:%M:%S) shim -> 内核 su 兼容(root)" >> "\$L" 2>/dev/null
                case "\$3" in
                    -g|--global-mnt) exec /system/bin/su -M ;;
                esac
                exec /system/bin/su
            fi
            echo "\$(date +%H:%M:%S) shim -> /system/bin/sh(su兼容不可用)" >> "\$L" 2>/dev/null
            exec /system/bin/sh
        fi
        ;;
esac
[ -w "\$E" ] && exec 2>> "\$E"
exec "\$REAL" "\$@"
WRAP
    chmod 0755 "$_w" 2>/dev/null
    chmod 666 /data/local/tmp/libksud_calls.log /data/local/tmp/libksud_err.log 2>/dev/null
    log "libksud.so 探针 -> $(basename "$_src")"
}

# 重装 APK 会分配新的 uid，写死 uid 会让 is_manager() 失效。
# 优先用 pm list packages -U，退化到 dumpsys package。
detect_manager_uid() {
    _uid=$(pm list packages -U </dev/null 2>/dev/null | \
        sed -n "s/.*package:.*=${PKG} uid:\([0-9][0-9]*\).*/\1/p" | head -n 1)
    [ -n "$_uid" ] || _uid=$(dumpsys package "$PKG" </dev/null 2>/dev/null | \
        sed -n 's/.*userId=\([0-9][0-9]*\).*/\1/p' | head -n 1)
    echo "$_uid"
}

die() {
    log "ERROR: $*"
    exit 1
}

cleanup() {
    if [ -n "$ORIG_ENFORCE" ]; then
        if [ "${KSU_KEEP_PERMISSIVE:-0}" != 1 ]; then
            echo "$ORIG_ENFORCE" > /sys/fs/selinux/enforce 2>/dev/null || \
                log "WARN: failed to restore SELinux enforce=$ORIG_ENFORCE"
        else
            log "keeping SELinux permissive by request"
        fi
    fi
    rmdir "$LOCK" 2>/dev/null || true
}

# 上一次跑挂了（比如 koreloc 卡死被强杀）会留下空锁目录，直接 die 会让人
# 以为「一点就失败」。超过 15 分钟的锁按过期处理，并说明原因。
if [ -d "$LOCK" ]; then
    _age=$(( $(date +%s) - $(stat -c %Y "$LOCK" 2>/dev/null || echo 0) ))
    if [ "$_age" -gt 180 ]; then
        echo "清理过期锁（已 ${_age}s）：上一次运行没有正常退出"
        rmdir "$LOCK" 2>/dev/null || rm -rf "$LOCK" 2>/dev/null || true
    fi
fi
mkdir "$LOCK" 2>/dev/null || die "another ksu_boot.sh is running"

# 之前这里只有 exec >>"$LOG"，脚本的每一行都只进文件，管理器界面就永远停在
# 「加载 KSU」那一行，看不出到底卡在哪。改成双写：界面实时显示 + 文件留档。
log() {
    _ts=$(date '+%Y-%m-%d %H:%M:%S')
    printf '[%s] %s\n' "$_ts" "$*"
    printf '[%s] %s\n' "$_ts" "$*" >> "$LOG" 2>/dev/null
}

step() {
    _ts=$(date '+%Y-%m-%d %H:%M:%S')
    printf '[%s] ##STEP|%s\n' "$_ts" "$*"
    printf '[%s] ##STEP|%s\n' "$_ts" "$*" >> "$LOG" 2>/dev/null
}

trap cleanup EXIT

log "=== PD1981 KSU per-boot bring-up start ==="
step "准备环境"

# ---- 换机兼容（融合 iqooksu 7.1）-----------------------------------------
# 这套 insmod 链的前提是 PD1981 的 4.19 非 GKI 内核：要 koreloc 按 KASLR 重定位
# 补丁模块、要 81 条符号表、要 /sys/module/ksushim。换到 5.x/6.x GKI 机器上这些
# 前提全不成立，硬跑只会停在「加载 KSU」。内核不是 4.19 就直接交给通用 late-load
# 链：那边用管理器自带的 ksud + KMI 推导，不碰 KASLR 和符号表。
if ! uname -r | grep -q '^4\.19\.'; then
    log "内核 $(uname -r) 不是 4.19，转通用融合链 iqoo_root.sh"
    if [ ! -s "$DIR/iqoo_root.sh" ]; then
        _apk=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
        if [ -n "$_apk" ]; then
            unzip -p "$_apk" assets/iqoo_root.sh > "$DIR/iqoo_root.sh" 2>/dev/null || true
        fi
    fi
    [ -s "$DIR/iqoo_root.sh" ] || die "缺少 iqoo_root.sh（APK 里没解出来）"
    chmod 0755 "$DIR/iqoo_root.sh" 2>/dev/null
    trap - EXIT
    exec sh "$DIR/iqoo_root.sh"
fi
[ "$(id -u)" = 0 ] || die "this script must run through su2/root"

for f in koreloc syms_min.txt ksu_uapi_patched.ko ksud; do
    [ -f "$DIR/$f" ] || die "missing asset: $DIR/$f"
done
[ -x "$DIR/koreloc" ] || die "koreloc is not executable"

# 【2026-12-13 补丁】syms.txt 是本脚本 koreloc 要用的符号表。
# exploit 内部也有一枪 koreloc+insmod，它用的是同名的 syms.txt，并且是「先 kernelsu
# 后 ksushim」的错误顺序 —— 那会给内核留下一个永久的 kernelsu (... Loading) 死模块，
# 把 load 顶到 200+，watchdog 直接把手机重启，用户就永远抽不到 root。
# 所以：syms.txt 只在「本脚本运行期间」存在（这里补、结尾删）。exploit 跑的时候它
# 不在，那一枪 koreloc 直接失败、不会 insmod，也就不会有死模块。
if [ ! -s "$DIR/syms.txt" ]; then
    cp "$DIR/syms_min.txt" "$DIR/syms.txt" 2>/dev/null && \
        log "syms.txt 已从 syms_min.txt 重建（exploit 那一枪因此打空，避免死模块）"
fi
[ -s "$DIR/syms.txt" ] || die "cannot create $DIR/syms.txt"

if [ -f /sys/fs/selinux/enforce ]; then
    ORIG_ENFORCE=$(cat /sys/fs/selinux/enforce 2>/dev/null || echo 1)
    echo 0 > /sys/fs/selinux/enforce 2>/dev/null || \
        log "WARN: cannot switch SELinux to permissive"
fi

# /sys/module/kernelsu 可能不存在（骨架 struct module 与内核布局有差异），
# 统一用 /proc/modules 判断模块是否真的在内核里。
module_live() {
    grep -q "^$1 " /proc/modules 2>/dev/null
}

# 管理器被换掉/重装后 uid 会变，而模块是按旧 uid 加载的（内核里写的是 manager_uid），
# 那样它就不是 manager：拿不到 fd、列表空、保存必失败。所以 uid 一变就重载模块。
WANT_UID=${KSU_MANAGER_UID:-$(detect_manager_uid)}
# 记录格式 "<boot_id> <uid>"：模块的 manager_uid 写在模块参数里而且读不回来，
# 只能靠自己加载时记档。跨开机一律视为不可信（模块可能早就没了），必须重载。
MARK="$DIR/.ksu_mgr_uid"
BOOTID=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)
if module_live kernelsu; then
    MARKED=$(cat "$MARK" 2>/dev/null || true)
    MARK_BOOT=${MARKED%% *}
    MARK_UID=${MARKED##* }
    if [ -z "$MARKED" ]; then
        log "没有 uid 记档，无法确认模块按哪个 uid 加载，重载一次保证一致"
        KSU_RELOAD=1
    elif [ "$MARK_BOOT" != "$BOOTID" ]; then
        log "uid 记档来自别的开机（$MARK_BOOT），模块状态不可信，重载"
        KSU_RELOAD=1
    elif [ "$MARK_UID" != "$WANT_UID" ]; then
        log "manager uid 变化: 模块按 $MARK_UID 加载，现在是 $WANT_UID，重载模块"
        KSU_RELOAD=1
    else
        log "模块已按 $WANT_UID 加载（本次开机内），无需重载"
    fi
fi

module_live kernelsu && step "检查已加载模块"
if [ "${KSU_RELOAD:-0}" = 1 ]; then
    if module_live kernelsu || module_live ksushim; then
        log "reloading kernelsu and ksushim modules"
        step "卸载旧模块（重载）"
        am force-stop "$PKG" 2>/dev/null || true
        # ksushim 引用 kernelsu 的符号，顺序反了 kernelsu 的 refcnt 不归零会 EBUSY。
        if module_live ksushim; then
            rmmod ksushim 2>/dev/null || log "WARN: rmmod ksushim failed"
        fi
        if module_live kernelsu; then
            _n=0
            while [ $_n -lt 5 ]; do
                rmmod kernelsu 2>/dev/null && break
                _n=$((_n + 1))
                sleep 1
            done
            # busybox 的 rmmod -f 会先清引用计数，能救回被 fd 顶住的模块。
            if module_live kernelsu; then
                for bbx in /data/adb/ksu/bin/busybox /data/local/tmp/busybox /system/bin/busybox; do
                    [ -x "$bbx" ] || continue
                    "$bbx" rmmod -f kernelsu 2>/dev/null && break
                done
            fi
            if module_live kernelsu; then
                log "ERROR: kernelsu 卸载不掉（refcnt=$(awk '/^kernelsu /{print $3}' /proc/modules)），无法换 manager_uid"
                rm -f "$MARK" 2>/dev/null || true
                die "需要重启手机后再点一键：重启后模块是干净的，会按当前管理器 uid 重新加载"
            fi
        fi
        log "modules unloaded: $(grep -c '^kernelsu ' /proc/modules 2>/dev/null) kernelsu live"
    fi
fi

    step "加载 KernelSU 内核模块"
if ! module_live kernelsu; then
    if [ ! -d /sys/module/ksushim ]; then
        [ -f "$DIR/ksushim2_patched.ko" ] || die "missing ksushim2_patched.ko"
        log "loading ksushim"
        insmod "$DIR/ksushim2_patched.ko" || die "insmod ksushim failed"
    fi

    BASE=$(cat "$DIR/Kaslr.txt" 2>/dev/null || true)
    case "$BASE" in
        *[!0-9a-fA-F]*|""|0000000000000000) die "invalid KASLR base in $DIR/Kaslr.txt" ;;
    esac
    [ "${#BASE}" = 16 ] || die "KASLR base must contain 16 hex digits"

    # 重定位只跟 KASLR 基址有关，同一次开机内基址不变，没必要每点一次一键
    # 就重算几分钟。基址对得上就直接复用上次的 kernelsu.ko。
    if [ -f "$DIR/kernelsu.ko" ] && \
       [ "$(cat "$DIR/.ksu_reloc_base" 2>/dev/null)" = "$BASE" ]; then
        log "复用已重定位模块（base=$BASE 未变，跳过 koreloc）"
    else
    log "relocating KSU for KASLR base $BASE"
    step "重定位内核符号（koreloc）"
    rm -f "$DIR/kernelsu.ko.new"
    # 只用模块真正引用的符号（81 条）。koreloc 加载符号表是二次复杂度，
    # 101264 条的完整表会让它在设备上无限期空转。这里再加 300s 上限，
    # 免得界面一直停在「加载 KSU」看不出是卡住了。
    _t0=$(date +%s)
    timeout 300 "$DIR/koreloc" "$DIR/syms_min.txt" "$BASE" \
        "$DIR/ksu_uapi_patched.ko" "$DIR/kernelsu.ko.new"
    _rc=$?
    _el=$(( $(date +%s) - _t0 ))
    log "koreloc 完成 rc=$_rc 耗时=${_el}s"
    [ "$_rc" = 124 ] && die "koreloc 超时（300s），符号表或 KASLR 基址不对"
    [ "$_rc" = 0 ] || die "koreloc failed (rc=$_rc)"
    # 内核按文件名校验模块名：文件名必须是 kernelsu.ko，否则 insmod 报 ENOEXEC。
    mv "$DIR/kernelsu.ko.new" "$DIR/kernelsu.ko" || \
        die "cannot publish relocated module"
    echo "$BASE" > "$DIR/.ksu_reloc_base" 2>/dev/null || true
    fi

    log "loading kernelsu module"
    step "insmod kernelsu 模块"
    WANT_UID=${KSU_MANAGER_UID:-$(detect_manager_uid)}
    case "$WANT_UID" in
        ''|*[!0-9]*) die "cannot detect uid for manager package $PKG" ;;
    esac
    log "manager uid for $PKG = $WANT_UID"
    set -x
    _t0=$(date +%s)
    timeout 90 insmod "$DIR/kernelsu.ko" manager_uid="$WANT_UID"
    _rc=$?
    _el=$(( $(date +%s) - _t0 ))
    log "insmod 完成 rc=$_rc 耗时=${_el}s"
    [ "$_rc" = 124 ] && die "insmod 超时（90s）"
    [ "$_rc" = 0 ] || die "insmod kernelsu failed (rc=$_rc)"
    set +x
    echo "$BOOTID $WANT_UID" > "$MARK" 2>/dev/null || true
    log "uid 记档: $(cat "$MARK" 2>/dev/null)"
cmd notification post -S bigtext -t '临时Root' 'pd1981root' '已抽到临时root，KernelSU已加载' >/dev/null 2>&1
    # 模块加载时会读 /data/adb/ksu/.allowlist，读没读进去全在这里。
    timeout 5 dmesg 2>/dev/null | grep -aiE 'allowlist|allow_uid|manager_uid|kernelsu' | \
        tail -n 30 > "$DIR/dmesg_load.txt" 2>/dev/null || true
    log "加载期内核日志: $(wc -l < "$DIR/dmesg_load.txt" 2>/dev/null) 行 -> $DIR/dmesg_load.txt"
else
    log "kernelsu module already loaded; skipping reload"
fi

step "安装 ksud 与目录布局"
module_live kernelsu || die "kernelsu module is not live"
WANT_UID=${KSU_MANAGER_UID:-$(detect_manager_uid)}
MANAGER_UID=$(cat /sys/module/kernelsu/parameters/manager_uid 2>/dev/null || true)
if [ -n "$MANAGER_UID" ]; then
    [ -n "$WANT_UID" ] && [ "$MANAGER_UID" = "$WANT_UID" ] || \
        die "manager_uid mismatch: module=$MANAGER_UID package($PKG)=$WANT_UID"
else
    log "WARN: /sys/module/kernelsu/parameters 不存在，无法回读 manager_uid（本次按 $WANT_UID 加载）"
fi

mkdir -p /data/adb/modules /data/adb/ksu || die "cannot create /data/adb directories"
# 管理器认的必须是它能识别的 ksud 本体：放 wrapper 会被它判定无效并触发 hot-install
rm -f /data/adb/ksud.new || die "cannot remove stale /data/adb/ksud.new"
cp "$DIR/ksud" /data/adb/ksud.new || die "cannot stage /data/adb/ksud"
chown 0:0 /data/adb/ksud.new || die "cannot chown ksud"
chmod 0755 /data/adb/ksud.new || die "cannot chmod ksud"
mv -f /data/adb/ksud.new /data/adb/ksud || die "cannot install /data/adb/ksud"
chcon u:object_r:ksu_file:s0 /data/adb/ksud 2>/dev/null || \
    log "WARN: cannot set ksu_file context on ksud"
log "ksud 安装: $(ls -l /data/adb/ksud 2>&1)"

# 新版管理器（SukiSU Ultra 4.x）期望的布局
for d in bin lib log zygisk profile profile/selinux module_configs modules; do
    mkdir -p "/data/adb/ksu/$d" 2>/dev/null || log "WARN: mkdir /data/adb/ksu/$d failed"
done
ln -sf /data/adb/ksud /data/adb/ksu/bin/ksud 2>/dev/null || \
    log "WARN: cannot link /data/adb/ksu/bin/ksud"
ln -sf /data/adb/ksud /data/adb/ksu/bin/su 2>/dev/null || true
log "ksu 目录: $(ls -la /data/adb/ksu 2>&1 | tr '\n' ' ')"

# 管理器每次读 App Profile 都会先 get-sepolicy <pkg>，文件不存在就 ENOENT。
# 管理器会热更新覆盖 /data/adb/ksud（wrapper 挡不住），所以这里把现有包的规则文件全部预建。
for p in $(pm list packages 2>/dev/null | sed 's/^package://'); do
    f="/data/adb/ksu/profile/selinux/$p"
    [ -e "$f" ] || : > "$f" 2>/dev/null
done
log "profile 规则文件: $(ls /data/adb/ksu/profile/selinux 2>/dev/null | wc -l) 个"

# 过期租约会挡住之后所有授权：ksud 的 apply 在 allowSu=true && expected_root=true 时
# 一旦发现该 uid 有 expired lease 就直接 bail，管理器把它显示成「更新 App Profile 失败」。
# 租约里带 boot_id，重启后必然全部过期，所以每轮 bring-up 把旧租约挪走，别让它一直挡路。
TRD=/data/adb/ksu/temporary-root
if [ -f "$TRD/leases.conf" ]; then
    if mv -f "$TRD/leases.conf" "$TRD/leases.conf.bak" 2>/dev/null; then
        log "清掉旧租约: leases.conf -> leases.conf.bak"
    else
        log "WARN: 清租约失败"
    fi
fi

# 管理器的 dex 是冻结的（手上没有 JDK，改不了 Java/资产清单），新加的 assets 根本不会
# 被上传到 /data/local/tmp。所以 fix_profiles.sh 在这里自己落地，跟 APK 版本无关。
cat > "$DIR/fix_profiles.sh" <<'FIXPROF_EOF'
#!/system/bin/sh
#FIXPROF4
# fix_profiles.sh —— 把能想到的入口一次性全写上：
#   1) 打开内核 su 兼容特性（内核 execve("/system/bin/su") 直接接管提权）
#   2) 以内核认的管理器身份写 App Profile(allow_su)，让超级用户列表有内容
#   3) 用管理器 uid 实测内核 su 兼容，成功就留标记 .sucompat 给 libksud.so 探针用
#   4) 把「列表为什么空 / escape 有没有失败」的证据一次性落盘
set -u
K=/data/adb/ksud
DIR=/data/local/tmp
MGR_PKG=$PKG
SELF_PKG=com.pdroot.app
LOG=$DIR/fix_profiles.log

: > "$LOG" 2>/dev/null
chmod 666 "$LOG" 2>/dev/null

say() {
    echo "$*"
    echo "$*" >> "$LOG" 2>/dev/null
}
sect() {
    say ""
    say "=== $* ==="
}

uid_of() {
    _p=$1
    # 注意：pm/dumpsys 在 while read 循环里会抢 stdin，必须 </dev/null
    _u=$(pm list packages -U </dev/null 2>/dev/null | sed -n "s/.*package:${_p} uid:\([0-9][0-9]*\).*/\1/p" | head -n 1)
    [ -n "$_u" ] || _u=$(dumpsys package "$_p" </dev/null 2>/dev/null | sed -n 's/.*userId=\([0-9][0-9]*\).*/\1/p' | head -n 1)
    echo "$_u"
}

MU=$(uid_of "$MGR_PKG")
SELF=$(uid_of "$SELF_PKG")

# 降权执行：这台机器的 toybox 没编 setuidgid，得用 KSU 自带的 busybox applet，
# 否则每次 A/B 测试都只剩一句 "setuidgid: No such file or directory"。
_asuid() {  # _asuid <uid> <cmd...>
    _u=$1; shift
    if command -v setuidgid >/dev/null 2>&1; then
        timeout 20 setuidgid "$_u" "$@"
    elif [ -x /data/adb/ksu/bin/busybox ]; then
        timeout 20 /data/adb/ksu/bin/busybox setuidgid "$_u" "$@"
    elif [ -x /data/adb/ksu/bin/busybox.nosuid ]; then
        timeout 20 /data/adb/ksu/bin/busybox.nosuid setuidgid "$_u" "$@"
    else
        echo "no setuidgid applet on this device" >&2
        return 127
    fi
}

sect "身份"
say "manager($MGR_PKG)=$MU  self($SELF_PKG)=$SELF"
say "id: $(id 2>&1)"
say "manager_uid 参数: $(cat /sys/module/kernelsu/parameters/manager_uid 2>/dev/null || echo '(节点不存在)')"
say "debug info: $($K debug info 2>&1 | tr '\n' ' ')"

sect "内核特性（入口开关）"
say "get su_compat: $($K feature get su_compat 2>&1 | tr '\n' ' ')"
say "set su_compat 1: $($K feature set su_compat 1 2>&1 | tr '\n' ' ')"
say "get su_compat(回读): $($K feature get su_compat 2>&1 | tr '\n' ' ')"
for f in kernel_umount sulog adb_root selinux_hide avc_spoof shell_su_adb_only mount_hide; do
    say "get $f: $($K feature get "$f" 2>&1 | tr '\n' ' ')"
done

sect "写 App Profile（allow_su）"
grant() {
    _u=$1
    _n=$2
    case "$_u" in
        ''|*[!0-9]*) say "skip $_n: 取不到 uid"; return 1 ;;
    esac
    _j='{"name":"'"$_n"'","currentUid":'"$_u"',"allowSu":true,"rootUseDefault":true,"rootTemplate":null,"uid":0,"gid":0,"groups":[],"capabilities":[],"context":"u:r:ksu:s0","namespace":0,"nonRootUseDefault":true,"umountModules":true,"rules":"","flags":1}'
    _o=$($K temporary-root apply "$MU" permanent false "$_j" 2>&1)
    _r=$?
    say "grant $_n($_u) rc=$_r out=$_o"
    say "  status: $($K temporary-root status "$_u" 2>&1 | tr '\n' ' ')"
    return $_r
}
if [ -n "$MU" ]; then
    grant "$SELF" "$SELF_PKG"
else
    say "没有管理器 uid，跳过授权"
fi
# 额外名单：一行一个包名，自己往里加，例如 com.termux
if [ -f "$DIR/grant_pkgs.txt" ]; then
    while read -r _p; do
        [ -n "$_p" ] || continue
        grant "$(uid_of "$_p")" "$_p"
    done < "$DIR/grant_pkgs.txt"
fi

sect "内核 su 兼容自测（不需要真实 /system/bin/su）"
rm -f "$DIR/.sucompat" 2>/dev/null
say "/system/bin/su 真实文件: $([ -e /system/bin/su ] && echo 存在 || echo 不存在（正常，靠内核 hook）)"
say "faccessat hook 探测 [ -x ] : $([ -x /system/bin/su ] && echo yes || echo no)"
if [ -n "$MU" ]; then
    _o=$(_asuid "$MU" /system/bin/su -c 'id' </dev/null 2>&1)
    _r=$?
    say "setuidgid $MU su -c id -> rc=$_r out=$_o"
    case "$_o" in
        *"uid=0"*)
            : > "$DIR/.sucompat" 2>/dev/null
            chmod 644 "$DIR/.sucompat" 2>/dev/null
            say "SUCOMPAT=ok"
            ;;
        *)
            say "SUCOMPAT=fail"
            ;;
    esac
else
    say "SUCOMPAT=skip（没有管理器 uid）"
fi

sect "allowlist 文件"
AL=/data/adb/ksu/.allowlist
if [ -f "$AL" ]; then
    _sz=$(stat -c %s "$AL" 2>/dev/null || echo 0)
    say "size=$_sz  magic/version: $(od -An -tu4 -N8 "$AL" 2>/dev/null | tr -s ' ')"
    say "按 784B/条 估算条目数: $(( (${_sz:-8} - 8) / 784 ))"
else
    say "没有 $AL（正常：内核会按需生成）"
fi

sect "内核日志：allowlist / escape / sucompat"
if [ -f "$DIR/dmesg_load.txt" ]; then
    say "--- 模块加载期 ---"
    cat "$DIR/dmesg_load.txt" 2>/dev/null
fi
timeout 8 dmesg 2>/dev/null > "$DIR/dmesg.txt" || true
say "dmesg 行数: $(wc -l < "$DIR/dmesg.txt" 2>/dev/null || echo 0)"
# dmesg 被内核限制成 0 行时，logd 的 kernel buffer 是同样的内容，换条路拿。
timeout 20 logcat -b kernel -d -v time 2>/dev/null > "$DIR/kmsg.txt" || true
_kc=$(wc -l < "$DIR/kmsg.txt" 2>/dev/null || echo 0)
say "logcat -b kernel 行数: $_kc"
# logd 的 kernel buffer 在这台机器上也是空的（logcat: Unexpected EOF），
# 那就直读 /dev/kmsg 和 /proc/kmsg —— 这是最后一条能拿到 printk 的路。
timeout 8 dd if=/dev/kmsg of="$DIR/kmsg2.txt" bs=8192 count=400 2>/dev/null || true
timeout 8 dd if=/proc/kmsg of="$DIR/kmsg3.txt" bs=8192 count=400 2>/dev/null || true
say "/dev/kmsg 行数: $(wc -l < "$DIR/kmsg2.txt" 2>/dev/null || echo 0)  /proc/kmsg 行数: $(wc -l < "$DIR/kmsg3.txt" 2>/dev/null || echo 0)"
for _f in "$DIR/kmsg.txt" "$DIR/kmsg2.txt" "$DIR/kmsg3.txt"; do
    if [ -s "$_f" ]; then
        cp "$_f" "$DIR/dmesg.txt"
        say "（已用 $(basename "$_f") 替代 dmesg）"
        break
    fi
done
# 这个 .ko 是改过的分支，报错全是它自己的 pr_info/pr_err：profile 被拒、
# install magic 被忽略、GRANT_ROOT 的 mode/ret 都只在 dmesg 里，之前过滤词漏了。
# prepare_manager_seccomp 每次 execve 都打一行，几千行噪音会把真正的原因挤掉。
grep -aiE 'profile|GRANT_ROOT|allowlist|allow_uid|escape|sucompat|install magic|truncated|Unsupported|deferred|tif_ksu' "$DIR/dmesg.txt" 2>/dev/null | \
    grep -av 'prepare_manager_seccomp' | tail -n 150 > "$DIR/dmesg_sel.txt" || true
say "--- 筛选后（$(wc -l < "$DIR/dmesg_sel.txt" 2>/dev/null || echo 0) 行）---"
cat "$DIR/dmesg_sel.txt" 2>/dev/null

sect "模拟 libsu 握手（管理器真正做的那一步）"
_apk=$(pm path "$MGR_PKG" 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -z "$_apk" ]; then
    say "取不到管理器 APK 路径"
else
    _nl=$(dirname "$_apk")/lib/arm64
    if [ ! -e "$_nl/libksud.so" ]; then
        say "没有 $_nl/libksud.so（探针没装上）"
    else
        printf 'echo SHELL_TEST\nid -u\nexit\n' > "$DIR/.hs.in"
        _o=$(_asuid "$MU" "$_nl/libksud.so" debug su < "$DIR/.hs.in" 2>&1)
        _r=$?
        say "shim 直跑: rc=$_r out=$(printf '%s' "$_o" | tr '\n' ';' | head -c 400)"
        _o=$(_asuid "$MU" sh "$_nl/libksud.so" debug su < "$DIR/.hs.in" 2>&1)
        _r=$?
        say "shim 经 sh: rc=$_r out=$(printf '%s' "$_o" | tr '\n' ';' | head -c 400)"
        rm -f "$DIR/.hs.in"
    fi
fi

sect "以管理器 uid（$MU）直接试内核接口"
if [ -n "$MU" ] && [ -x /data/adb/ksud ]; then
    # /data/adb 是 0700 root，降权到 10015 后连目录都进不去（Permission denied），
    # 所以要用管理器 APK 自己 lib 目录里的那份 ksud。
    _ks=$(ls -S "$_nl"/*.so 2>/dev/null | head -n 1)
    _o=$(_asuid "$MU" "$_ks" debug info 2>&1 | head -n 3 | tr '\n' ' ')
    say "  debug info: rc=$? out=[$_o]"
    printf 'id -u\n' > "$DIR/.d1.in" 2>/dev/null
    _o=$(_asuid "$MU" "${_ks:-/data/adb/ksud}" debug su < "$DIR/.d1.in" 2>&1 | head -n 3 | tr '\n' ' ')
    say "  debug su:   out=[$_o]"
    rm -f "$DIR/.d1.in"
    say "  feature su_compat: $(timeout 10 /data/adb/ksud feature get su_compat 2>&1 | tr '\n' ' ')"
fi

sect "ksud 子命令（找直接写 profile 的口子）"
say "  $(/data/adb/ksud --help 2>&1 | tr '\n' ' ' | cut -c1-600)"
say "  $(/data/adb/ksud debug --help 2>&1 | tr '\n' ' ' | cut -c1-400)"

sect "模块参数（.ko 里的隐藏开关）"
if [ -d /sys/module/kernelsu/parameters ]; then
    for _pn in ioctl_mask hook_mask install_enable install_allow_app ioctl_allow_extended ksu_root_mode ksu_skip_seccomp ksu_skip_groups ksu_skip_domain manager_uid; do
        _f=/sys/module/kernelsu/parameters/$_pn
        [ -f "$_f" ] && say "  $_pn=$(cat "$_f" 2>&1)"
    done
    say "  （共 $(ls /sys/module/kernelsu/parameters 2>/dev/null | wc -l) 个可读参数）"
else
    say "  模块没建 sysfs 参数节点（perm=0，正常），跳过"
fi

sect "管理器有没有拿到驱动 fd"
if [ "${KSU_LAUNCH_MANAGER:-1}" = 1 ]; then sleep 2; fi
_mpid=$(pidof com.sukisu.ultra 2>/dev/null | awk '{print $1}')
say "  管理器 pid=$_mpid"
if [ -n "$_mpid" ]; then
    _n=$(ls -l "/proc/$_mpid/fd" 2>/dev/null | grep -icE 'ksu|anon_inode')
    say "  fd 里 anon_inode/ksu 共 $_n 条"
    ls -l "/proc/$_mpid/fd" 2>/dev/null | grep -iE 'ksu' | head -n 5 | while IFS= read -r _l; do say "    $_l"; done
    say "  $(grep -m1 -E 'Seccomp|NoNewPrivs' "/proc/$_mpid/status" 2>/dev/null)"
else
    say "  管理器进程没在跑"
fi

sect "管理器调 ksud 的原始报错（libksud_err.log）"
if [ -f /data/local/tmp/libksud_err.log ]; then
    tail -n 12 /data/local/tmp/libksud_err.log 2>/dev/null | while IFS= read -r _l; do say "  $_l"; done
else
    say "  (没有这个文件)"
fi
say "  最近调用:"
tail -n 6 /data/local/tmp/libksud_calls.log 2>/dev/null | while IFS= read -r _l; do say "  $_l"; done

sect "结论"
if [ -e "$DIR/.sucompat" ]; then
    say "SUCOMPAT=ok —— 管理器用 su 起 shell 会拿到真 root"
else
    say "SUCOMPAT=fail —— escape 或 hook 没生效，证据在上面的 dmesg"
fi
exit 0
FIXPROF_EOF
chmod 0755 "$DIR/fix_profiles.sh"
log "已落地 fix_profiles.sh ($(stat -c %s "$DIR/fix_profiles.sh" 2>/dev/null) B)"

# 所有入口一次写全：内核特性、App Profile(allow_su)、内核 su 兼容自检、证据落盘。
step "写入 App Profile 与 su 兼容"
if [ -x "$DIR/fix_profiles.sh" ]; then
    log "写入口/授权/自检（fix_profiles.sh）"
    PKG="$PKG" sh "$DIR/fix_profiles.sh" 2>&1 | while IFS= read -r _fl; do log "$_fl"; done
else
    log "WARN: 缺少 $DIR/fix_profiles.sh"
fi

# 管理器界面只会显示 ksu_boot.log 的最后 25 行，所以把结论压缩到最后几行。
log "=== 结果 ==="
log "SUCOMPAT=$([ -e "$DIR/.sucompat" ] && echo ok || echo fail)  模块=$(awk '/^kernelsu /{print $1" live"}' /proc/modules 2>/dev/null | head -1)"
log "manager_uid=$(cat /sys/module/kernelsu/parameters/manager_uid 2>/dev/null || echo '?')  管理器=$PKG($WANT_UID)"

# 分支面具适配（7kimisu / com.sevenk.core）：它认 /data/adb/sevenk/bin/ksud，
# 内核侧认主只跟 manager_uid 走，这里只摆文件并报告认主状态。
if pm list packages </dev/null 2>/dev/null | grep -qx package:com.sevenk.core; then
    if [ ! -s "$DIR/sevenk_adopt.sh" ]; then
        _apk7=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
        [ -n "$_apk7" ] && unzip -p "$_apk7" assets/sevenk_adopt.sh > "$DIR/sevenk_adopt.sh" 2>/dev/null
        chmod 0755 "$DIR/sevenk_adopt.sh" 2>/dev/null
    fi
    [ -s "$DIR/sevenk_adopt.sh" ] && sh "$DIR/sevenk_adopt.sh" 2>&1 || log "WARN: sevenk_adopt.sh 不可用"
fi
log "libksud 探针=$([ -f "$(dirname "$(pm path "$PKG" </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)")/lib/arm64/libksud.so" ] && echo 已装 || echo 缺失)"
# 之前这行一直是 "setuidgid: No such file or directory"（toybox 里没这个 applet），
# 所以「su 兼容实测」从来不是失败，而是根本没跑。改用 KSU 自带 busybox。
_BB=/data/adb/ksu/bin/busybox
[ -x "$_BB" ] || _BB=/data/adb/ksu/bin/busybox.nosuid
if [ -x "$_BB" ]; then
    log "su 兼容实测: $(timeout 20 "$_BB" setuidgid "$WANT_UID" /system/bin/su -c 'id -u' </dev/null 2>&1 | head -n 1)"
    log "管理器 uid 试 GRANT_ROOT: $(timeout 20 "$_BB" setuidgid "$WANT_UID" /data/adb/ksud debug su </dev/null 2>&1 | tr '\n' ' ' | cut -c1-160)"
else
    log "su 兼容实测: 没有 busybox，跳过"
fi
# 界面只显示最后 25 行，所以把内核自己的判决原话塞进这几行里。
log "内核判决: $(timeout 6 dmesg 2>/dev/null | grep -aiE 'invalid profile|Failed to set app profile|install magic|GRANT_ROOT|root mode=|deferred root|Unsupported profile|truncated' | tail -n 3 | tr '\n' ' | ' | cut -c1-300)"
log "管理器报错: $(tail -n 2 "$DIR/libksud_err.log" 2>/dev/null | tr '\n' ' | ' | cut -c1-220)"
log "完整日志: $LOG"

# 探针只是锦上添花，放在证据之后；外面套子 shell，它死了也不带走主脚本。
log "装 libksud 探针"
( fix_manager_libksud ) || log "WARN: 探针步骤异常（不影响上面的结论）"

# ===== [amm-sufix 补丁] su2 兼容包装：修 libsu 退出码解析（模块 WebUI 打不开）=====
# 根因（实测 su_io.log + logcat）：ghostlock 的 su 把 root sh 的 0/1/2 全接到同一个
# socket，stderr 并进了 stdout 流；而 libsu 的协议是 `echo UUID; echo UUID >&2;
# echo $__RET`，合并流里会出现两行 UUID，解析退出码时把第二行 UUID 当整数 ->
# NumberFormatException -> 永远 code=1 -> SuFile.canRead() 永远 false ->
# SuFilePathHandler 读 /data/adb/modules/<id>/webroot/index.html 报
# FileNotFoundException "No such file or directory: ..." -> WebUI ERR_INVALID_RESPONSE。
# 修法：把 /data/local/tmp/su2 换成一个小壳（原 ELF 保留为 su2.real）：
#   - -c / --daemon：原样 exec su2.real（amm 自己的提权流程不受影响）
#   - P 模式（管理器起 root shell）：把流里"连续重复的哨兵 UUID 行"丢掉一行
install_sufix() {
    log ""
    log "=== [sufix] 安装 su2 兼容包装（修 libsu 退出码 -> WebUI 读文件）==="
    S="$DIR/su2"
    R="$DIR/su2.real"
    if [ ! -f "$S" ]; then
        log "FAIL: $S 不存在，跳过 sufix"
        return 1
    fi
    if ! grep -q 'amm-sufix' "$S" 2>/dev/null; then
        cp -f "$S" "$R" 2>/dev/null || { log "FAIL: 备份 $R 失败"; return 1; }
    fi
    if [ ! -f "$R" ]; then
        log "FAIL: $R 不存在，无法安装 sufix"
        return 1
    fi
    chmod 0755 "$R" 2>/dev/null
    cat > "$S.sufix.tmp" <<'SUFIX_EOF'
#!/system/bin/sh
# amm-sufix: ghostlock su2 包装（libsu 退出码兼容）
#  - -c / --daemon 等：原样交给 /data/local/tmp/su2.real
#  - P 模式（管理器起 root shell）：过滤合并流里重复的哨兵 UUID 行
REAL=/data/local/tmp/su2.real
for a in "$@"; do
    case "$a" in
        -c|--daemon|--daemonize) exec "$REAL" "$@" ;;
    esac
done
"$REAL" "$@" | (
    last=""
    while IFS= read -r line || [ -n "$line" ]; do
        if [ "$line" = "$last" ]; then
            case "$line" in
                ????????-????-????-????-????????????) continue ;;
            esac
        fi
        printf '%s\n' "$line"
        last="$line"
    done
)
SUFIX_EOF
    chmod 0755 "$S.sufix.tmp" 2>/dev/null
    mv -f "$S.sufix.tmp" "$S" 2>/dev/null || { log "FAIL: 替换 $S 失败"; return 1; }
    log "sufix 已安装: $(ls -l "$S" "$R" 2>/dev/null | tr '\n' ' ' | cut -c1-180)"
    return 0
}
step "安装 su2 兼容包装"
( install_sufix ) || log "WARN: sufix 安装异常（不影响其它步骤）"

step "重启管理器"
if [ "${KSU_LAUNCH_MANAGER:-1}" = 1 ]; then
    log "restarting manager $PKG"
    am force-stop "$PKG" 2>/dev/null || true
    monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 \
        >/dev/null 2>&1 || log "WARN: cannot launch manager $PKG"
fi

# ---- 以下是收尾步骤，每一步都可能 SIGILL，全部放到证据之后 ----
# ksud boot-completed 在这台机器上会被 SIGILL 打断（Illegal instruction），而且它会
# 把整个脚本带走，导致后面给管理器写的入口、自检、结论一行都没跑 —— 前面几版之所以
# 每次都「卡在加载 KSU」，根子在这里。默认跳过它，只跑 post-fs-data/services；
# 需要时用 KSU_BOOT_COMPLETED=1 单独打开，并放到最后一步。
# 每一步都套子 shell：ksud 被 SIGILL 打死时，死的是子 shell，不是主脚本。
# 【2026-12-13 补丁】实测：在这台机器上跑到 post-fs-data 阶段，模块的
# post-fs-data.sh（Zygisk Next 会改 SELinux 策略 + 挂载 lib）会触发框架重启，
# 重启把 exploit 那层 su 守护进程（@ghostlock_su）带走，root 就「拿到又丢了」。
# 而模块一旦落位（/data/adb/modules 已有、modules_update 已空），Zygisk 也已经
# 在重启后的 zygote 里起来了，不需要再跑一次。所以默认跳过这两个阶段，
# 只在确实要重新落模块时用 KSU_FS_STAGE=1 显式打开。
if [ "${KSU_FS_STAGE:-0}" = 1 ]; then
    log "running ksud post-fs-data"
    ( timeout 120 /data/adb/ksud post-fs-data ); log "  post-fs-data rc=$?"
    log "running ksud services"
    ( timeout 120 /data/adb/ksud services ); log "  services rc=$?"
else
    log "跳过 post-fs-data/services（模块已落位；需要时 KSU_FS_STAGE=1）"
fi

# 加固过的管理器会把 libksud.so 改名成随机名，但它自己的 getKsuDaemonPath() 还是拼
# <nativeLibraryDir>/libksud.so。文件不存在 -> 每次保存/刷新都是 exit 127 ->
# 超级用户列表空 + 每次保存弹「更新 App Profile 失败」。这里补一个链接顶上。

# ---- 管理器自己把错因写进 logcat（Java 层异常），等它把列表刷出来再抓 ----
log "等管理器 8 秒，抓它自己的报错"
sleep 8
_LC=
for _args in "-b main,system,crash" "-b all" ""; do
    _LC=$(timeout 15 logcat -d -t 800 -v threadtime $_args 2>/dev/null | \
        grep -aiE 'sukisu|AppProfile|app_profile|ksuctl|kernelsu|ProfileUpdate|Exception|\bksu\b' | tail -n 40)
    [ -n "$_LC" ] && break
done
log "=== 管理器 logcat ==="
if [ -n "$_LC" ]; then
    printf '%s\n' "$_LC" | while IFS= read -r _l; do log "  $_l"; done
    printf '%s\n' "$_LC" > "$DIR/mgr_logcat.txt"
else
    log "  （logcat 也是空的，logd 在这机器上基本不可用）"
fi

# ---- 一次性把关键文件的原话全部打出来，避免再让用户跑第二遍 ----
log "=== 原始文件 ==="
for _f in libksud_err.log libksud_calls.log; do
    if [ -s "/data/local/tmp/$_f" ]; then
        log "  --- $_f ---"
        tail -n 8 "/data/local/tmp/$_f" 2>/dev/null | while IFS= read -r _l; do log "  $_l"; done
    fi
done
log "  allowlist: $(stat -c '%s B' /data/adb/ksu/.allowlist 2>/dev/null || echo '无')  dmesg: $(wc -l < "$DIR/dmesg.txt" 2>/dev/null || echo 0) 行  kmsg: $(wc -l < "$DIR/kmsg2.txt" 2>/dev/null || echo 0) 行"

log "=== 结果2 ==="
_BB2=/data/adb/ksu/bin/busybox
[ -x "$_BB2" ] || _BB2=/data/adb/ksu/bin/busybox.nosuid
if [ -x "$_BB2" ]; then
    _mks=$(ls -S "$(dirname "$(pm path "$PKG" </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)")/lib/arm64"/*.so 2>/dev/null | head -n 1)
    log "GRANT_ROOT(10015): $(timeout 20 "$_BB2" setuidgid 10015 "${_mks:-/data/adb/ksud}" debug su </dev/null 2>&1 | tr '\n' ' ' | cut -c1-160)"
else
    log "GRANT_ROOT(10015): 无 busybox，跳过"
fi
log "管理器 logcat 行数: $(wc -l < "$DIR/mgr_logcat.txt" 2>/dev/null || echo 0)"

if [ "${KSU_BOOT_COMPLETED:-0}" = 1 ]; then
    log "running ksud boot-completed（可选，可能被 SIGILL 打断，不影响前面结果）"
    timeout 60 /data/adb/ksud boot-completed; log "  boot-completed rc=$?"
fi

# ===== 融合自检：调 status.sh 打一份真实状态（只读）=====
_APK=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$_APK" ]; then
    for _n in amm_lib.sh status.sh; do
        unzip -p "$_APK" "assets/$_n" > "$DIR/$_n" 2>/dev/null && chmod 755 "$DIR/$_n"
    done
fi
step "自检与状态收集"
if [ -s "$DIR/status.sh" ]; then
    log "=== 融合状态（status.sh --short）==="
    sh "$DIR/status.sh" --short 2>&1 | while IFS= read -r _l; do log "  $_l"; done
fi

sync
# 【2026-12-13 补丁】收尾把 syms.txt 撤掉：下一次点「一键」时 exploit 内部那一枪
# 没有符号表、koreloc 直接失败，就不会再给内核塞死模块；本脚本下次会自己重建。
rm -f "$DIR/syms.txt" 2>/dev/null || true
log "syms.txt 已撤下（下次 exploit 那一枪会打空，由本脚本按正确顺序加载）"
log "=== PD1981 KSU per-boot bring-up complete ==="
# ===== [amm-lsp 集成] 取 root 后顺手把 LSPosed 的 logd / lspd 摆平 =====
# 背景：logd 假活（进程在但 logcat 读 0 行）会让 lspd 卡在 "Logd maybe crashed" 死循环，
# 建不出 lspbridge，软重启 zygote 后 LSPosed 就显示「未激活」。
# 这里每次「一键」都把新版 zygote_restart.sh 从 APK 里刷出来并做一次 --prep 预检修复；
# 之后 App 调起的 zygote 软重启用的就是加固版（含重试/安全网）。
_APK_LSP=$(pm path com.pdroot.app </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1)
if [ -n "$_APK_LSP" ]; then
    unzip -p "$_APK_LSP" assets/zygote_restart.sh > "$DIR/zygote_restart.sh.tmp" 2>/dev/null && \
        mv -f "$DIR/zygote_restart.sh.tmp" "$DIR/zygote_restart.sh" && chmod 0755 "$DIR/zygote_restart.sh" 2>/dev/null
fi
if [ -s "$DIR/zygote_restart.sh" ]; then
    log "=== LSPosed 预检修复（集成）==="
    sh "$DIR/zygote_restart.sh" --prep 2>&1 | while IFS= read -r _l; do log "  $_l"; done
else
    log "WARN 没解出 zygote_restart.sh，跳过 LSPosed 预检"
fi

# ===== [amm-ksud 补丁] 一键收尾：顺便启动 ksud =====
# 原脚本默认跳过 ksud 的 post-fs-data/services 阶段（前者会重启框架、可能丢临时 root）。
# 这里补上最小化的“启动 ksud”：
#   1) 常驻 watcher: /data/adb/ksud temporary-root watch（已在跑就不重复起）
#   2) services 阶段: /data/adb/ksud services
#   3) post-fs-data 仅在 KSU_POSTFS=1 时显式执行（有风险，默认关）
start_ksud() {
    log ""
    log "=== 一键收尾：启动 ksud ==="
    K=/data/adb/ksud
    if [ ! -x "$K" ]; then
        log "FAIL: $K 不存在或不可执行，跳过启动 ksud"
        return 1
    fi
    log "ksud 版本: $("$K" --version 2>&1 | head -n 1)"
    # 1) 常驻 watcher（进程名可能被伪装，按 argv 里的 temporary-root watch 匹配）
    if ps -A -o ARGS 2>/dev/null | grep -q '[t]emporary-root watch'; then
        log "ksud watcher 已在运行"
    else
        ( setsid "$K" temporary-root watch </dev/null >>"$DIR/ksud_watch.log" 2>&1 & ) 2>/dev/null
        sleep 1
        if ps -A -o ARGS 2>/dev/null | grep -q '[t]emporary-root watch'; then
            log "ksud watcher 已启动"
        else
            log "WARN: ksud watcher 启动失败，看 $DIR/ksud_watch.log"
        fi
    fi
    # 2) services 阶段
    timeout 60 "$K" services >/dev/null 2>&1
    log "ksud services rc=$?"
    # 3) post-fs-data（可选）
    if [ "${KSU_POSTFS:-0}" = 1 ]; then
        log "执行 ksud post-fs-data（KSU_POSTFS=1，可能触发框架重启）"
        timeout 120 "$K" post-fs-data 2>&1 | tail -n 8 | while IFS= read -r _l; do log "  $_l"; done
        log "ksud post-fs-data rc=$?"
    else
        log "跳过 post-fs-data（默认；需要时 KSU_POSTFS=1）"
    fi
    log "ksud 进程: $(ps -A -o PID,ARGS 2>/dev/null | grep '[t]emporary-root watch' | head -n 3 | tr '\n' ' ')"
    return 0
}
step "启动 ksud 守护进程"
start_ksud
