#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════
#  Claude Code + VPN 诊断脚本
#  在另一台 Mac 上运行，输出日志传回来分析
# ═══════════════════════════════════════════════════════════════

LOG="/tmp/claude-vpn-debug.log"
exec > >(tee "$LOG") 2>&1

echo "═══════════════════════════════════════════"
echo "  Claude Code + VPN 诊断"
echo "  $(date)"
echo "  主机: $(hostname)"
echo "  用户: $(whoami)"
echo "═══════════════════════════════════════════"
echo ""

# ── 1. 基础环境 ──────────────────────────────────
echo "=== 1. 基础环境 ==="
echo "macOS: $(sw_vers -productVersion)"
echo "Arch: $(uname -m)"
echo "Node: $(node --version 2>&1)"
echo "npm: $(npm --version 2>&1)"
echo "Claude: $(which claude 2>&1)"
echo "Claude version: $(claude --version 2>&1)"
echo ""

# ── 2. 环境变量 ──────────────────────────────────
echo "=== 2. 环境变量（代理/Anthropic 相关）==="
echo "ALL_PROXY=$ALL_PROXY"
echo "HTTPS_PROXY=$HTTPS_PROXY"
echo "HTTP_PROXY=$HTTP_PROXY"
echo "NO_PROXY=$NO_PROXY"
echo "ANTHROPIC_BASE_URL=$ANTHROPIC_BASE_URL"
echo "ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY:+SET(${#ANTHROPIC_API_KEY}chars)}"
echo "ANTHROPIC_AUTH_TOKEN=${ANTHROPIC_AUTH_TOKEN:+SET(${#ANTHROPIC_AUTH_TOKEN}chars)}"
echo "ANTHROPIC_MODEL=$ANTHROPIC_MODEL"
echo "CLAUDE_CODE_DEBUG=$CLAUDE_CODE_DEBUG"
echo "CLAUDE_CODE_REMOTE=$CLAUDE_CODE_REMOTE"
echo "CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS=$CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS"
echo ""

# ── 3. Keychain Token ────────────────────────────
echo "=== 3. Keychain Token ==="
TOKEN_RAW=$(security find-generic-password -s "Claude Code-credentials" -w 2>&1)
if echo "$TOKEN_RAW" | grep -q "claudeAiOauth"; then
    echo "Token: EXISTS (claudeAiOauth)"
    echo "subscriptionType: $(echo "$TOKEN_RAW" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("claudeAiOauth",{}).get("subscriptionType","N/A"))' 2>/dev/null)"
    EXPIRES=$(echo "$TOKEN_RAW" | python3 -c 'import sys,json,datetime; d=json.load(sys.stdin); ts=d.get("claudeAiOauth",{}).get("expiresAt",0); print(datetime.datetime.fromtimestamp(ts/1000).strftime("%Y-%m-%d %H:%M:%S") if ts else "N/A")' 2>/dev/null)
    echo "expiresAt: $EXPIRES"
    NOW_MS=$(python3 -c 'import time; print(int(time.time()*1000))')
    EXPIRES_MS=$(echo "$TOKEN_RAW" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("claudeAiOauth",{}).get("expiresAt",0))' 2>/dev/null)
    if [ "$EXPIRES_MS" -gt "$NOW_MS" ] 2>/dev/null; then
        echo "Token状态: 未过期"
    else
        echo "Token状态: ⚠️  已过期！"
    fi
else
    echo "Token: NOT FOUND"
    echo "Raw: $TOKEN_RAW"
fi
echo ""

# ── 4. Claude Code 配置文件 ──────────────────────
echo "=== 4. Claude Code 配置文件 ==="
if [ -f ~/.claude/settings.json ]; then
    echo "~/.claude/settings.json:"
    cat ~/.claude/settings.json
else
    echo "~/.claude/settings.json: 不存在"
fi
echo ""
echo "~/.claude/ 目录内容:"
ls -la ~/.claude/ 2>/dev/null || echo "  目录不存在"
echo ""

# ── 5. VPN 状态 ───────────────────────────────────
echo "=== 5. VPN 状态 ==="
VPN_PID=$(cat /tmp/vpn-client.pid 2>/dev/null)
if [ -n "$VPN_PID" ] && kill -0 "$VPN_PID" 2>/dev/null; then
    echo "vpn-client: 运行中 (PID=$VPN_PID)"
else
    echo "vpn-client: 未运行"
fi
echo ""

# ── 6. 网络连通性（无代理）─────────────────────────
echo "=== 6. 网络连通性（无代理直连）==="
echo -n "httpbin.org: "
curl -s --max-time 5 http://httpbin.org/ip 2>&1 | tr -d '\n'
echo ""
echo -n "api.anthropic.com: "
curl -s --max-time 5 https://api.anthropic.com/v1/models -o /dev/null -w "HTTP %{http_code} (%{time_total}s)" 2>&1
echo ""
echo -n "claude.ai: "
curl -s --max-time 5 https://claude.ai -o /dev/null -w "HTTP %{http_code} (%{time_total}s)" 2>&1
echo ""
echo -n "console.anthropic.com: "
curl -s --max-time 5 https://console.anthropic.com -o /dev/null -w "HTTP %{http_code} (%{time_total}s)" 2>&1
echo ""
echo ""

# ── 7. 网络连通性（通过 VPN 代理）────────────────────
echo "=== 7. 网络连通性（通过 SOCKS 代理 127.0.0.1:1080）==="
echo -n "1080 端口监听: "
lsof -i :1080 -P -n 2>/dev/null | grep LISTEN | head -1 || echo "未监听"

if lsof -i :1080 -P -n 2>/dev/null | grep -q LISTEN; then
    echo -n "socks5h httpbin: "
    curl -s --max-time 10 --proxy socks5h://127.0.0.1:1080 http://httpbin.org/ip 2>&1 | tr -d '\n'
    echo ""
    echo -n "socks5 httpbin: "
    curl -s --max-time 10 --proxy socks5://127.0.0.1:1080 http://httpbin.org/ip 2>&1 | tr -d '\n'
    echo ""
    echo -n "socks5h anthropic: "
    curl -s --max-time 10 --proxy socks5h://127.0.0.1:1080 https://api.anthropic.com/v1/models -o /dev/null -w "HTTP %{http_code} (%{time_total}s)" 2>&1
    echo ""
    echo -n "socks5 anthropic: "
    curl -s --max-time 10 --proxy socks5://127.0.0.1:1080 https://api.anthropic.com/v1/models -o /dev/null -w "HTTP %{http_code} (%{time_total}s)" 2>&1
    echo ""
    echo -n "socks5h claude.ai: "
    curl -s --max-time 10 --proxy socks5h://127.0.0.1:1080 https://claude.ai -o /dev/null -w "HTTP %{http_code} (%{time_total}s)" 2>&1
    echo ""
    echo -n "socks5 claude.ai: "
    curl -s --max-time 10 --proxy socks5://127.0.0.1:1080 https://claude.ai -o /dev/null -w "HTTP %{http_code} (%{time_total}s)" 2>&1
    echo ""
else
    echo "SOCKS 代理未运行，跳过"
fi
echo ""

# ── 8. DNS 解析测试 ───────────────────────────────
echo "=== 8. DNS 解析 ==="
for domain in api.anthropic.com claude.ai statsigapi.net sentry.io; do
    echo -n "$domain → "
    dig +short "$domain" 2>/dev/null | head -1 || echo "dig not available"
done
echo ""

# ── 9. Claude 启动测试（各种代理配置）──────────────────
echo "=== 9. Claude 启动测试 ==="

# 测试1: 无代理
echo "--- 测试1: 无代理 ---"
echo -n "  claude auth status (无代理, 5s超时): "
env -u ALL_PROXY -u HTTPS_PROXY -u HTTP_PROXY \
  timeout 5 claude auth status 2>&1 || echo "(超时或失败)"
echo ""

# 测试2: socks5h
echo "--- 测试2: socks5h 代理 ---"
echo -n "  claude auth status (socks5h, 5s超时): "
ALL_PROXY=socks5h://127.0.0.1:1080 HTTPS_PROXY=socks5h://127.0.0.1:1080 HTTP_PROXY=socks5h://127.0.0.1:1080 \
  timeout 5 claude auth status 2>&1 || echo "(超时或失败)"
echo ""

# 测试3: socks5 (不带h)
echo "--- 测试3: socks5 代理（不带h）---"
echo -n "  claude auth status (socks5, 5s超时): "
ALL_PROXY=socks5://127.0.0.1:1080 HTTPS_PROXY=socks5://127.0.0.1:1080 HTTP_PROXY=socks5://127.0.0.1:1080 \
  timeout 5 claude auth status 2>&1 || echo "(超时或失败)"
echo ""

# 测试4: 只设 HTTPS_PROXY
echo "--- 测试4: 只设 HTTPS_PROXY ---"
echo -n "  claude auth status (只HTTPS_PROXY, 5s超时): "
env -u ALL_PROXY -u HTTP_PROXY HTTPS_PROXY=socks5://127.0.0.1:1080 \
  timeout 5 claude auth status 2>&1 || echo "(超时或失败)"
echo ""

# 测试5: socks5h + NO_PROXY
echo "--- 测试5: socks5h + NO_PROXY ---"
echo -n "  claude auth status (socks5h+NO_PROXY, 5s超时): "
ALL_PROXY=socks5h://127.0.0.1:1080 NO_PROXY="localhost,127.0.0.1,::1" \
  timeout 5 claude auth status 2>&1 || echo "(超时或失败)"
echo ""

# ── 10. VPN Client 日志（最后20行）──────────────────
echo "=== 10. VPN Client 最近日志 ==="
tail -20 /tmp/vpn-client.log 2>/dev/null || echo "无日志"
echo ""

# ── 完成 ──────────────────────────────────────────
echo "═══════════════════════════════════════════"
echo "  诊断完成！日志已保存到: $LOG"
echo "  请将此文件传回给我分析："
echo "    cat $LOG | pbcopy   (复制到剪贴板)"
echo "  或者直接："
echo "    cat $LOG"
echo "═══════════════════════════════════════════"
