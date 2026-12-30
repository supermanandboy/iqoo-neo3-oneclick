#!/system/bin/sh
# enforce_fix.sh — SELinux 底线逃生 + 显示伪装（融合 iQOO 项目的 enforce_off / fake_enforce）
#   用法：sh enforce_fix.sh             # 看状态
#         sh enforce_fix.sh --off       # 真关：enforce=0（需要 root）
#         sh enforce_fix.sh --on        # 真开：enforce=1
#         sh enforce_fix.sh --fake      # 真实仍是 permissive，但 getenforce 显示 Enforcing
#         sh enforce_fix.sh --unfake    # 撤伪装
#         sh enforce_fix.sh --arm       # 布防：后台每 2 秒确保 enforce=0
D=/data/local/tmp
[ -f "$D/amm_lib.sh" ] && . "$D/amm_lib.sh" || { echo "缺 amm_lib.sh"; exit 1; }
NODE=/sys/fs/selinux/enforce
FAKE=$D/.fake_enforce
PIDF=$D/enforce_arm.pid

show() {
    echo "真值 enforce=$(cat $NODE 2>/dev/null)  getenforce=$(getenforce 2>/dev/null)"
    if grep -q " $NODE " /proc/self/mounts 2>/dev/null; then
        echo "伪装：开（$NODE 被 bind 盖住，内容=$(cat $NODE 2>/dev/null)）"
    else
        echo "伪装：关"
    fi
    [ -f "$PIDF" ] && kill -0 "$(cat $PIDF)" 2>/dev/null && echo "布防：在跑 pid=$(cat $PIDF)" || echo "布防：没跑"
}

case "$1" in
"") amm_need_root; show ;;
--off)
    amm_need_root
    echo 0 > "$NODE" 2>&1 && echo "OK enforce=0" || echo "FAIL 写不了 $NODE（Enforcing 下会被拒）"
    show ;;
--on)
    amm_need_root
    umount /sys/fs/selinux/enforce 2>/dev/null
    echo 1 > "$NODE" 2>&1 && echo "OK enforce=1" || echo "FAIL"
    show ;;
--fake)
    amm_need_root
    printf '1' > "$FAKE" 2>/dev/null || { echo "FAIL 写 $FAKE"; exit 1; }
    mount --bind "$FAKE" "$NODE" 2>&1 && echo "OK 伪装已挂：getenforce 现在显示 $(getenforce)" || { echo "FAIL bind"; exit 1; }
    show ;;
--unfake)
    amm_need_root
    umount "$NODE" 2>/dev/null && echo "OK 伪装已撤" || echo "没挂着"
    show ;;
--arm)
    amm_need_root
    if [ -f "$PIDF" ] && kill -0 "$(cat $PIDF)" 2>/dev/null; then echo "已在跑 pid=$(cat $PIDF)"; exit 0; fi
    cat > "$D/.enforce_arm.sh" <<'W'
#!/system/bin/sh
while true; do
    [ "$(cat /sys/fs/selinux/enforce 2>/dev/null)" = "1" ] && echo 0 > /sys/fs/selinux/enforce 2>/dev/null
    sleep 2
done
W
    chmod 755 "$D/.enforce_arm.sh"
    setsid sh "$D/.enforce_arm.sh" </dev/null >/dev/null 2>&1 &
    echo $! > "$PIDF"
    echo "OK 布防在跑 pid=$(cat $PIDF)（每 2 秒把 enforce 拉回 0）"
    show ;;
*) echo "用法: sh $0 [--off|--on|--fake|--unfake|--arm]"; exit 2 ;;
esac
