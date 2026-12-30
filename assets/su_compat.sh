#!/system/bin/sh
# 给系统 PATH 补一个能用的 su：管理器的 root shell 由 libsu 用 "su" 起，
# 系统里没有 su 就退化成普通 sh —— 超级用户列表空、保存 profile 必失败。
SRC=""
for c in /data/local/tmp/su_mnt/su /data/local/tmp/su2; do
    [ -x "$c" ] && SRC="$c" && break
done
[ -n "$SRC" ] || { echo "FAIL 没有可用的 su 源"; exit 1; }
echo "su 源: $SRC"

if /system/bin/su -c 'echo ok' >/dev/null 2>&1; then
    echo "已经有 /system/bin/su"
    exit 0
fi
echo "overlayfs: $(grep -c overlay /proc/filesystems 2>/dev/null)"

WRAP=/data/local/tmp/ksu_su_wrap
cat > "$WRAP" <<'W'
#!/system/bin/sh
exec /data/local/tmp/su_mnt/su "$@"
W
chmod 0755 "$WRAP"
echo "源 su 自测: $("$SRC" -c 'id -u' 2>&1 | head -1)"

# 方案一：overlayfs 只叠一个 su
ERR1=/data/local/tmp/.su_mount_err
OV=/data/local/tmp/ksu_ovl
mkdir -p "$OV/upper" "$OV/work" 2>/dev/null
cp -f "$WRAP" "$OV/upper/su" 2>/dev/null
chmod 0755 "$OV/upper/su"
chcon u:object_r:system_file:s0 "$OV/upper/su" 2>/dev/null
if mount -t overlay overlay -o lowerdir=/system/bin,upperdir="$OV/upper",workdir="$OV/work" /system/bin 2>"$ERR1"; then
    if /system/bin/su -c 'echo ok' >/dev/null 2>&1; then
        echo "OK overlay 方式: su=$(/system/bin/su -c 'id -u' 2>&1)"
        exit 0
    fi
    echo "overlay 装上了但 su 不可用，回滚"
    umount /system/bin 2>/dev/null
else
    echo "overlay 失败: $(cat "$ERR1" 2>/dev/null)"
fi

# 方案二：tmpfs 接管 /system/bin，全部符号链接回原目录，再加一个 su
LOW=/data/local/tmp/sysbin_orig
mkdir -p "$LOW" 2>/dev/null
if ! mount --bind /system/bin "$LOW" 2>"$ERR1"; then
    echo "FAIL bind 原目录失败: $(cat "$ERR1" 2>/dev/null)"
    exit 1
fi
if ! mount -t tmpfs tmpfs /system/bin 2>"$ERR1"; then
    echo "FAIL tmpfs 失败: $(cat "$ERR1" 2>/dev/null)"
    umount "$LOW" 2>/dev/null
    exit 1
fi
for f in "$LOW"/*; do
    ln -sf "$f" "/system/bin/$(basename "$f")" 2>/dev/null
done
cp -f "$WRAP" /system/bin/su 2>/dev/null
chmod 0755 /system/bin/su
if /system/bin/sh -c 'echo ok' >/dev/null 2>&1 && /system/bin/su -c 'echo ok' >/dev/null 2>&1; then
    echo "OK tmpfs 方式: su=$(/system/bin/su -c 'id -u' 2>&1)"
    exit 0
fi
echo "FAIL tmpfs 方式不可用，回滚"
umount /system/bin 2>/dev/null
umount "$LOW" 2>/dev/null
exit 1
