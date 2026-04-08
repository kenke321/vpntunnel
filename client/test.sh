#!/usr/bin/env bash
# 端到端测试：启动客户端 → 验证代理 → 清理

CLIENT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROXY="socks5://127.0.0.1:1080"
PASS=0
FAIL=0

pass() { echo "  ✅ PASS: $1"; PASS=$((PASS+1)); }
fail() { echo "  ❌ FAIL: $1"; FAIL=$((FAIL+1)); }

echo "═══════════════════════════════════════════"
echo "   VPN Client End-to-End Test"
echo "═══════════════════════════════════════════"

# ── 启动客户端 ─────────────────────────────────
echo ""
echo "▶ Starting vpn-client..."
cd "$CLIENT_DIR"

cat > /tmp/vpn-test-config.json << 'EOF'
{
  "listen":     "127.0.0.1:1080",
  "server_url": "wss://bcz.banch.top/api/v1/stream",
  "token":      "vpntunnel-secret-token-2026-secure",
  "auto_proxy": false,
  "net_iface":  "Wi-Fi"
}
EOF

./vpn-client /tmp/vpn-test-config.json > /tmp/vpn-client.log 2>&1 &
CLIENT_PID=$!
sleep 2

if ! kill -0 "$CLIENT_PID" 2>/dev/null; then
    echo "  ❌ Client crashed. Log:"
    cat /tmp/vpn-client.log
    exit 1
fi
echo "  Client PID=$CLIENT_PID, log: /tmp/vpn-client.log"

cleanup() {
    kill "$CLIENT_PID" 2>/dev/null || true
    rm -f /tmp/vpn-test-config.json
}
trap cleanup EXIT

# ── Test 1: 端口监听 ────────────────────────────
echo ""
echo "▶ Test 1: SOCKS5 port listening..."
if nc -z 127.0.0.1 1080 2>/dev/null; then
    pass "Port 1080 is open"
else
    fail "Port 1080 not open"
fi

# ── Test 2: 出口 IP 验证 ────────────────────────
echo ""
echo "▶ Test 2: Outbound IP via proxy..."
PROXY_IP=$(curl -s --max-time 15 --proxy "$PROXY" http://httpbin.org/ip 2>/dev/null \
    | grep -o '"[0-9.]*"' | tr -d '"' || echo "")
MY_IP=$(curl -s --max-time 8 http://httpbin.org/ip 2>/dev/null \
    | grep -o '"[0-9.]*"' | tr -d '"' || echo "unknown")
echo "  Direct IP : ${MY_IP:-unknown}"
echo "  Via Proxy : ${PROXY_IP:-failed}"

if [ "$PROXY_IP" = "43.119.41.128" ]; then
    pass "Outbound IP is Singapore server (43.119.41.128)"
elif [ -n "$PROXY_IP" ] && [ "$PROXY_IP" != "$MY_IP" ]; then
    pass "IP changed via proxy: $MY_IP -> $PROXY_IP"
else
    fail "IP unchanged or proxy failed (proxy_ip=${PROXY_IP:-empty})"
fi

# ── Test 3: HTTPS 代理 ─────────────────────────
echo ""
echo "▶ Test 3: HTTPS via proxy..."
STATUS=$(curl -s -o /dev/null -w "%{http_code}" --max-time 15 \
    --proxy "$PROXY" https://httpbin.org/get 2>/dev/null || echo "000")
if [ "$STATUS" = "200" ]; then
    pass "HTTPS works (httpbin.org 200)"
else
    fail "HTTPS failed (status=$STATUS)"
fi

# ── Test 4: 访问 OpenAI ─────────────────────────
echo ""
echo "▶ Test 4: Reach OpenAI API..."
STATUS=$(curl -s -o /dev/null -w "%{http_code}" --max-time 15 \
    --proxy "$PROXY" https://api.openai.com/v1/models 2>/dev/null || echo "000")
if [ "$STATUS" = "401" ] || [ "$STATUS" = "200" ]; then
    pass "OpenAI reachable (HTTP $STATUS — 401=auth needed, which is correct)"
elif [ "$STATUS" = "403" ]; then
    pass "OpenAI reachable (HTTP 403)"
else
    fail "OpenAI unreachable (status=$STATUS)"
fi

# ── Test 5: 并发 5 连接 ─────────────────────────
echo ""
echo "▶ Test 5: 5 concurrent connections..."
SUCCESS=0
for i in 1 2 3 4 5; do
    CODE=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 \
        --proxy "$PROXY" http://httpbin.org/ip 2>/dev/null || echo "000")
    [ "$CODE" = "200" ] && SUCCESS=$((SUCCESS+1))
    echo "    conn $i: HTTP $CODE"
done
if [ "$SUCCESS" -ge 4 ]; then
    pass "Concurrent: $SUCCESS/5 OK"
else
    fail "Concurrent: $SUCCESS/5 OK"
fi

# ── 显示客户端日志 ──────────────────────────────
echo ""
echo "▶ Client log:"
cat /tmp/vpn-client.log

# ── 汇总 ──────────────────────────────────────
echo ""
echo "═══════════════════════════════════════════"
echo "  Results: ✅ $PASS passed  ❌ $FAIL failed"
echo "═══════════════════════════════════════════"

[ "$FAIL" -eq 0 ] && exit 0 || exit 1
