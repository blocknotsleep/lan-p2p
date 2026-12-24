#!/bin/bash
# 内部测试版。只在选定地址监听；配对邀请直接显示在终端，不写入服务日志。
set -eu
umask 077
cd "$(dirname "$0")"
# 双击时优先启动带有逐设备审批的图形端。显式传入地址才走旧命令行模式。
if [ "$#" -eq 0 ]; then
    for ui in "./局域互传.app" "../dist/局域互传.app"; do
        if [ -d "$ui" ]; then exec /usr/bin/open "$ui"; fi
    done
fi
echo '命令行模式会自动接收所有已配对设备发来的文件。需要逐台确认时，请使用局域互传.app。'
app=./lan-p2p
if [ ! -x "$app" ]; then app=../target/release/lan-p2p; fi
if [ ! -x "$app" ]; then echo '请先在项目中运行 cargo build --release -p lan-p2p --locked'; exit 1; fi
ip=${1:-}
if [ -z "$ip" ]; then
    wifi=$(/usr/sbin/networksetup -listallhardwareports | awk '/Hardware Port: (Wi-Fi|AirPort)/ {getline; print $2; exit}')
    ip=$(/usr/sbin/ipconfig getifaddr "${wifi:-en0}" 2>/dev/null || true)
fi
if [ -z "$ip" ]; then
    printf '请输入电脑在测试局域网的 IPv4 地址 > '
    read -r ip
fi
if [ "$ip" = "0.0.0.0" ]; then echo "请选择一个具体的本机地址"; exit 1; fi
address="$ip:47831"
inbox="$HOME/Downloads/LAN P2P"
logs="$HOME/.lan-p2p/logs"
mkdir -p "$logs"
log=$(mktemp "$logs/session.XXXXXXXX")
"$app" serve --bind "$address" --inbox "$inbox" --name "Mac" > >(tee -a "$log") 2>&1 &
server=$!
stop_receiver() {
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
}
trap stop_receiver EXIT
trap 'exit 0' HUP INT TERM
for n in {1..50}; do
    if grep -q '正在监听' "$log"; then break; fi
    if ! kill -0 "$server" 2>/dev/null; then break; fi
    sleep 0.1
done
if ! grep -q '正在监听' "$log"; then
    echo "启动失败。请检查 $address 是否可用，或关闭另一个接收窗口。"
    exit 1
fi
printf '\n局域互传 · 接收已就绪\n会话日志  %s\n' "$log"
printf '手机与电脑连接同一局域网。仅向自己的设备展示二维码。若二维码不完整，请放大窗口后输入 n。\n'
devices=$("$app" peers)
if [ -z "$devices" ]; then
    "$app" invite "$address"
else
    echo "$devices"
fi
while kill -0 "$server" 2>/dev/null; do
    printf '\nn 添加手机 / 刷新二维码    p 已配对设备    q 停止\n> '
    read -r answer || break
    case "$answer" in
        n|N) "$app" invite "$address" ;;
        p|P) "$app" peers ;;
        q|Q) break ;;
    esac
done
