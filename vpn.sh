#!/usr/bin/env bash
# ─────────────────────────────────────────────
#  vpn.sh  —  VPN Client 管理脚本
#  用法: vpn [start|stop|status|restart]
# ─────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLIENT_BIN="$SCRIPT_DIR/client/vpn-client"
CLIENT_CFG="$SCRIPT_DIR/client/config.json"
PID_FILE="/tmp/vpn-client.pid"
LOG_FILE="/tmp/vpn-client.log"
PROXY_ADDR="socks5h://127.0.0.1:1080"
PAC_FILE="$SCRIPT_DIR/proxy.pac"
NET_IFACE="Wi-Fi"

# ── 颜色 ────────────────────────────────────
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
ok()   { echo -e "${GREEN}✅ $*${NC}"; }
err()  { echo -e "${RED}❌ $*${NC}"; }
info() { echo -e "${YELLOW}➜  $*${NC}"; }

# ── 系统代理（直接 SOCKS，分流由 vpn-client 内部处理）─────
proxy_on() {
    # 关闭 PAC（不再使用）
    networksetup -setautoproxystate "$NET_IFACE" off 2>/dev/null
    # 设置直接 SOCKS 代理
    networksetup -setsocksfirewallproxy     "$NET_IFACE" 127.0.0.1 1080 2>/dev/null
    networksetup -setsocksfirewallproxystate "$NET_IFACE" on             2>/dev/null
}

proxy_off() {
    # 1. 关闭 PAC 和 SOCKS 代理
    networksetup -setautoproxystate          "$NET_IFACE" off 2>/dev/null
    networksetup -setsocksfirewallproxystate "$NET_IFACE" off 2>/dev/null

    # 2. 其他接口也清理
    for iface in "Thunderbolt Bridge" "iPhone USB" "ExpressVPN Lightway"; do
        networksetup -setautoproxystate "$iface" off 2>/dev/null
        networksetup -setsocksfirewallproxystate "$iface" off 2>/dev/null
    done

    # 3. scutil 底层清理
    scutil_clean_proxy
}

scutil_clean_proxy() {
    # scutil 需要交互式输入，通过 heredoc 实现
    # 如果有 sudo 权限就用 sudo，否则尝试无 sudo（可能需要密码弹窗）
    local scutil_cmds=$(cat <<'SCUTIL'
d.init
d.add SOCKSEnable # 0
d.add SOCKSProxy ""
d.add SOCKSPort # 0
set State:/Network/Global/Proxies
SCUTIL
)
    # 先检查当前状态，如果已经是 SOCKSEnable:0 就不需要清理
    local current=$(scutil --proxy 2>/dev/null | grep "SOCKSEnable" | head -1)
    if echo "$current" | grep -q ": 0" 2>/dev/null; then
        return  # 已经是关闭状态
    fi
    if echo "$current" | grep -q ": 1" 2>/dev/null; then
        info "Cleaning global proxy via scutil..."
        echo "$scutil_cmds" | sudo scutil 2>/dev/null
        if [ $? -ne 0 ]; then
            echo -e "${YELLOW}  需要密码清理底层代理，请在终端执行:${NC}"
            echo "  sudo scutil <<< 'd.init"
            echo "  d.add SOCKSEnable # 0"
            echo "  set State:/Network/Global/Proxies'"
        fi
    fi
}

# ── 验证代理是否真正关闭 ───────────────────────
verify_proxy_off() {
    local socks_state=$(scutil --proxy 2>/dev/null | grep "SOCKSEnable" | head -1 | awk '{print $3}')
    if [ "$socks_state" = "1" ]; then
        err "WARNING: System SOCKS proxy still active!"
        echo -e "  ${YELLOW}请手动执行以下命令清理:${NC}"
        echo "  sudo scutil <<EOF"
        echo "  d.init"
        echo "  d.add SOCKSEnable # 0"
        echo "  d.add SOCKSProxy \"\""
        echo "  d.add SOCKSPort # 0"
        echo "  set State:/Network/Global/Proxies"
        echo "  EOF"
        return 1
    fi
    return 0
}

# ── 连通性检查 ─────────────────────────────────
check_server() {
    curl -s --max-time 5 -H "X-Token: bad" \
        "https://bcz.banch.top/api/v1/stream" -o /dev/null -w "%{http_code}" 2>/dev/null
}

# ── 状态判断 ─────────────────────────────────
is_running() {
    [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null
}

# ────────────────────────────────────────────
cmd_start() {
    if is_running; then
        ok "Already running (PID=$(cat $PID_FILE))"
        return
    fi

    # 先检查服务器是否可达
    info "Checking server..."
    local code=$(check_server)
    if [ "$code" != "403" ]; then
        err "Server unreachable (HTTP $code). Aborting."
        echo "  不开启系统代理，避免浏览器无法上网"
        return 1
    fi
    ok "Server reachable"

    info "Starting vpn-client..."
    "$CLIENT_BIN" "$CLIENT_CFG" >> "$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    sleep 1

    if is_running; then
        proxy_on
        ok "VPN started (PID=$(cat $PID_FILE))"
        echo ""
        echo "  Mode         : PAC 智能分流（只有被墙网站走代理）"
        echo "  Log file     : $LOG_FILE"
        echo ""
        echo -e "  ${YELLOW}终端工具 (Claude Code / curl / npm / git):${NC}"
        echo "  export ALL_PROXY=$PROXY_ADDR"
    else
        err "Failed to start. Last log:"
        tail -5 "$LOG_FILE"
        rm -f "$PID_FILE"
    fi
}

cmd_stop() {
    # 无论进程是否在运行，都要清理代理
    if is_running; then
        PID=$(cat "$PID_FILE")
        kill "$PID" 2>/dev/null
        sleep 1
        kill -9 "$PID" 2>/dev/null
        rm -f "$PID_FILE"
    fi

    info "Cleaning up proxy settings..."
    proxy_off

    # 验证代理是否真正关闭
    if verify_proxy_off; then
        ok "VPN stopped, proxy fully cleaned"
    else
        err "VPN stopped, but proxy cleanup incomplete (see above)"
    fi
}

cmd_status() {
    echo "─────────────────────────────────"
    if is_running; then
        PID=$(cat "$PID_FILE")
        ok "VPN is running (PID=$PID)"

        PROXY_STATE=$(scutil --proxy 2>/dev/null | grep "SOCKSEnable" | head -1 | awk '{print $3}')
        [ "$PROXY_STATE" = "1" ] && echo "  System proxy  : ON" || echo "  System proxy  : OFF"

        info "Checking outbound IP..."
        IP=$(curl -s --max-time 6 --proxy "$PROXY_ADDR" http://httpbin.org/ip 2>/dev/null \
             | grep -o '"[0-9.]*"' | tr -d '"')
        [ -n "$IP" ] && echo "  Outbound IP   : $IP (Singapore)" || echo "  Outbound IP   : (check failed)"
    else
        err "VPN is not running"
        # 检查是否有代理残留
        PROXY_STATE=$(scutil --proxy 2>/dev/null | grep "SOCKSEnable" | head -1 | awk '{print $3}')
        if [ "$PROXY_STATE" = "1" ]; then
            err "WARNING: SOCKS proxy still active! Run 'vpn stop' to clean up"
        fi
    fi
    echo "─────────────────────────────────"
}

cmd_restart() {
    cmd_stop
    sleep 1
    cmd_start
}

cmd_log() {
    tail -f "$LOG_FILE"
}

usage() {
    echo ""
    echo "Usage: $(basename "$0") <command>"
    echo ""
    echo "  start    启动 VPN + 开启系统代理"
    echo "  stop     关闭 VPN + 彻底清理所有接口代理"
    echo "  status   查看运行状态和出口 IP"
    echo "  restart  重启"
    echo "  log      实时查看日志"
    echo ""
}

case "${1:-}" in
    start)   cmd_start   ;;
    stop)    cmd_stop    ;;
    status)  cmd_status  ;;
    restart) cmd_restart ;;
    log)     cmd_log     ;;
    *)       usage       ;;
esac
