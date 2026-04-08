#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════
#  test-claude-max.sh  —  逐层诊断 claude-max 为什么卡住
#  在有问题的 Mac 上执行: bash test-claude-max.sh
# ═══════════════════════════════════════════════════════════════

GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
PASS() { echo -e "${GREEN}✅ PASS: $*${NC}"; }
FAIL() { echo -e "${RED}❌ FAIL: $*${NC}"; }
INFO() { echo -e "${YELLOW}➜  $*${NC}"; }
WARN() { echo -e "${YELLOW}⚠️  $*${NC}"; }

echo ""
echo "═══════════════════════════════════════════════════"
echo "  Claude Max 代理诊断工具"
echo "═══════════════════════════════════════════════════"
echo "  时间: $(date)"
echo "  主机: $(hostname)"
echo "  架构: $(uname -m)"
echo "  Node: $(node --version 2>/dev/null || echo 'NOT FOUND')"
echo ""

ERRORS=0

# macOS 没有 timeout 命令，用 perl 模拟
_timeout() {
    local secs=$1; shift
    perl -e "alarm $secs; exec @ARGV" -- "$@"
}

# ────────────────────────────────────────────────────────
echo "── 第1层: VPN 客户端 ──────────────────────────────"
# ────────────────────────────────────────────────────────

INFO "检查 vpn-client 进程..."
if pgrep -f vpn-client > /dev/null 2>&1; then
    PASS "vpn-client 进程在运行 (PID=$(pgrep -f vpn-client | head -1))"
else
    FAIL "vpn-client 进程未运行！请先执行: vpn start"
    ERRORS=$((ERRORS+1))
fi

INFO "检查 SOCKS5 端口 1080..."
if nc -z -w 3 127.0.0.1 1080 2>/dev/null; then
    PASS "SOCKS5 端口 1080 已开放"
else
    FAIL "SOCKS5 端口 1080 未开放！vpn-client 可能未正常启动"
    ERRORS=$((ERRORS+1))
fi

INFO "通过 SOCKS5 测试外网连通性..."
SOCKS_RESULT=$(curl -s --max-time 10 --proxy socks5h://127.0.0.1:1080 https://httpbin.org/ip 2>&1)
if echo "$SOCKS_RESULT" | grep -q '"origin"'; then
    SOCKS_IP=$(echo "$SOCKS_RESULT" | grep -o '"[0-9.]*"' | tr -d '"')
    PASS "SOCKS5 代理可达外网 (出口IP: $SOCKS_IP)"
else
    FAIL "SOCKS5 代理无法连接外网: $SOCKS_RESULT"
    ERRORS=$((ERRORS+1))
fi

INFO "通过 SOCKS5 测试 Anthropic API..."
ANTHROPIC_RESULT=$(curl -s --max-time 10 --proxy socks5h://127.0.0.1:1080 \
    -H "Content-Type: application/json" \
    -H "x-api-key: test" \
    -H "anthropic-version: 2023-06-01" \
    https://api.anthropic.com/v1/messages \
    -d '{"model":"claude-sonnet-4-6","max_tokens":1,"messages":[{"role":"user","content":"hi"}]}' 2>&1)
if echo "$ANTHROPIC_RESULT" | grep -q "authentication_error\|invalid"; then
    PASS "SOCKS5 → Anthropic API 可达 (返回 401 认证错误 = 网络通)"
elif echo "$ANTHROPIC_RESULT" | grep -q "forbidden"; then
    FAIL "Anthropic API 返回 403 Forbidden — 出口 IP 可能被封"
    echo "      出口 IP: $SOCKS_IP"
    ERRORS=$((ERRORS+1))
else
    FAIL "SOCKS5 → Anthropic API 异常: $ANTHROPIC_RESULT"
    ERRORS=$((ERRORS+1))
fi

# ────────────────────────────────────────────────────────
echo ""
echo "── 第2层: gost HTTP 代理 ─────────────────────────"
# ────────────────────────────────────────────────────────

INFO "检查 gost 二进制..."
GOST_BIN=""
if [ -x "$HOME/Documents/vpntunnel/bin/gost" ]; then
    GOST_BIN="$HOME/Documents/vpntunnel/bin/gost"
    PASS "gost 二进制: $GOST_BIN"
elif command -v gost >/dev/null 2>&1; then
    GOST_BIN="$(which gost)"
    PASS "gost 二进制: $GOST_BIN (系统PATH)"
else
    FAIL "gost 未找到！"
    ERRORS=$((ERRORS+1))
fi

INFO "检查 gost 进程和端口 1081..."
if nc -z -w 3 127.0.0.1 1081 2>/dev/null; then
    PASS "HTTP 代理端口 1081 已开放"
else
    FAIL "HTTP 代理端口 1081 未开放！"
    echo "      gost 可能未启动。手动启动:"
    echo "      $GOST_BIN -L http://127.0.0.1:1081 -F socks5://127.0.0.1:1080 &"
    ERRORS=$((ERRORS+1))

    # 尝试自动启动
    if [ -n "$GOST_BIN" ]; then
        INFO "尝试自动启动 gost..."
        "$GOST_BIN" -L http://127.0.0.1:1081 -F socks5://127.0.0.1:1080 > /dev/null 2>&1 &
        sleep 2
        if nc -z -w 3 127.0.0.1 1081 2>/dev/null; then
            PASS "gost 已自动启动成功"
            ERRORS=$((ERRORS-1))
        else
            FAIL "gost 自动启动失败"
        fi
    fi
fi

INFO "通过 HTTP 代理 (gost) 测试外网..."
if nc -z -w 1 127.0.0.1 1081 2>/dev/null; then
    HTTP_RESULT=$(curl -s --max-time 10 --proxy http://127.0.0.1:1081 https://httpbin.org/ip 2>&1)
    if echo "$HTTP_RESULT" | grep -q '"origin"'; then
        HTTP_IP=$(echo "$HTTP_RESULT" | grep -o '"[0-9.]*"' | tr -d '"')
        PASS "HTTP 代理 → 外网可达 (出口IP: $HTTP_IP)"
    else
        FAIL "HTTP 代理 → 外网失败: $HTTP_RESULT"
        ERRORS=$((ERRORS+1))
    fi

    HTTP_API=$(curl -s --max-time 10 --proxy http://127.0.0.1:1081 \
        -H "x-api-key: test" -H "anthropic-version: 2023-06-01" \
        https://api.anthropic.com/v1/messages 2>&1)
    if echo "$HTTP_API" | grep -q "authentication_error\|invalid\|not_found"; then
        PASS "HTTP 代理 → Anthropic API 可达"
    elif echo "$HTTP_API" | grep -q "forbidden"; then
        FAIL "HTTP 代理 → Anthropic 返回 403"
        ERRORS=$((ERRORS+1))
    else
        FAIL "HTTP 代理 → Anthropic 异常: $(echo "$HTTP_API" | head -1)"
        ERRORS=$((ERRORS+1))
    fi
else
    WARN "跳过 HTTP 代理测试 (端口 1081 未开放)"
fi

# ────────────────────────────────────────────────────────
echo ""
echo "── 第3层: Node.js 代理注入 ───────────────────────"
# ────────────────────────────────────────────────────────

INFO "检查 node-proxy-bootstrap.js..."
BOOTSTRAP="$HOME/.config/node-proxy-bootstrap.js"
if [ -f "$BOOTSTRAP" ]; then
    PASS "引导脚本存在: $BOOTSTRAP"
    # 检查内容是否正确
    if grep -q "EnvHttpProxyAgent" "$BOOTSTRAP"; then
        PASS "引导脚本包含 EnvHttpProxyAgent"
    else
        FAIL "引导脚本内容不正确，缺少 EnvHttpProxyAgent"
        ERRORS=$((ERRORS+1))
    fi
else
    FAIL "引导脚本不存在: $BOOTSTRAP"
    ERRORS=$((ERRORS+1))
fi

INFO "检查 undici npm 包..."
NPM_ROOT=$(npm root -g 2>/dev/null)
if [ -d "$NPM_ROOT/undici" ]; then
    UNDICI_VER=$(node -e "console.log(require('$NPM_ROOT/undici/package.json').version)" 2>/dev/null)
    PASS "undici 已安装: v$UNDICI_VER (at $NPM_ROOT/undici)"
else
    FAIL "undici 未安装！执行: npm install -g undici"
    ERRORS=$((ERRORS+1))
fi

INFO "测试 Node.js 加载引导脚本..."
if [ -f "$BOOTSTRAP" ] && [ -d "$NPM_ROOT/undici" ]; then
    LOAD_RESULT=$(HTTPS_PROXY=http://127.0.0.1:1081 node -e "
        require('$BOOTSTRAP');
        console.log('LOAD_OK');
    " 2>&1)
    if echo "$LOAD_RESULT" | grep -q "LOAD_OK"; then
        PASS "Node.js 可加载引导脚本"
    else
        FAIL "Node.js 加载引导脚本失败: $LOAD_RESULT"
        ERRORS=$((ERRORS+1))
    fi
fi

INFO "测试 NODE_OPTIONS 注入方式..."
if [ -f "$BOOTSTRAP" ]; then
    INJECT_RESULT=$(HTTPS_PROXY=http://127.0.0.1:1081 NODE_OPTIONS="-r $BOOTSTRAP" node -e "console.log('INJECT_OK')" 2>&1)
    if echo "$INJECT_RESULT" | grep -q "INJECT_OK"; then
        PASS "NODE_OPTIONS 注入成功"
    else
        FAIL "NODE_OPTIONS 注入失败: $INJECT_RESULT"
        ERRORS=$((ERRORS+1))
    fi
fi

INFO "测试 Node.js fetch 通过代理访问 Anthropic..."
if nc -z -w 1 127.0.0.1 1081 2>/dev/null && [ -f "$BOOTSTRAP" ]; then
    NODE_FETCH=$(HTTPS_PROXY=http://127.0.0.1:1081 NODE_OPTIONS="-r $BOOTSTRAP" \
        node -e "
        const ac = new AbortController();
        const t = setTimeout(() => { console.log('NODE_TIMEOUT'); process.exit(1); }, 15000);
        fetch('https://api.anthropic.com/v1/messages', {
            method: 'POST',
            signal: ac.signal,
            headers: {'Content-Type':'application/json','x-api-key':'test','anthropic-version':'2023-06-01'},
            body: JSON.stringify({model:'claude-sonnet-4-6',max_tokens:1,messages:[{role:'user',content:'hi'}]})
        })
        .then(r => { clearTimeout(t); console.log('NODE_STATUS:' + r.status); return r.json(); })
        .then(d => { console.log('NODE_BODY:' + JSON.stringify(d)); process.exit(0); })
        .catch(e => { clearTimeout(t); console.log('NODE_ERROR:' + e.message); process.exit(1); });
    " 2>&1)

    if echo "$NODE_FETCH" | grep -q "NODE_STATUS:401"; then
        PASS "Node.js fetch → Anthropic API 成功 (401 = 网络通)"
    elif echo "$NODE_FETCH" | grep -q "NODE_STATUS:403"; then
        FAIL "Node.js fetch → Anthropic 返回 403 (IP被封)"
        ERRORS=$((ERRORS+1))
    elif echo "$NODE_FETCH" | grep -q "NODE_TIMEOUT"; then
        FAIL "Node.js fetch → Anthropic 超时！代理注入可能未生效"
        ERRORS=$((ERRORS+1))
    elif echo "$NODE_FETCH" | grep -q "NODE_ERROR"; then
        FAIL "Node.js fetch 错误: $(echo "$NODE_FETCH" | grep NODE_ERROR)"
        ERRORS=$((ERRORS+1))
    else
        FAIL "Node.js fetch 异常输出: $NODE_FETCH"
        ERRORS=$((ERRORS+1))
    fi

    # 额外检查：不带代理的 Node.js 是否超时（验证代理确实在工作）
    INFO "对比测试: Node.js 不走代理直连 Anthropic..."
    DIRECT_RESULT=$(node -e "
        const t = setTimeout(() => { console.log('DIRECT_TIMEOUT'); process.exit(1); }, 8000);
        fetch('https://api.anthropic.com')
        .then(r => { clearTimeout(t); console.log('DIRECT_STATUS:' + r.status); process.exit(0); })
        .catch(e => { clearTimeout(t); console.log('DIRECT_ERROR:' + e.message); process.exit(1); });
    " 2>&1)
    if echo "$DIRECT_RESULT" | grep -q "DIRECT_TIMEOUT\|DIRECT_ERROR"; then
        PASS "直连确认被墙（预期行为）"
    else
        WARN "直连居然通了？可能不需要代理: $DIRECT_RESULT"
    fi
else
    WARN "跳过 Node.js fetch 测试 (前置条件不满足)"
fi

# ────────────────────────────────────────────────────────
echo ""
echo "── 第4层: Claude Code 集成 ───────────────────────"
# ────────────────────────────────────────────────────────

INFO "检查 claude 命令..."
CLAUDE_PATH=$(which claude 2>/dev/null)
if [ -n "$CLAUDE_PATH" ]; then
    PASS "claude 命令: $CLAUDE_PATH"
else
    FAIL "claude 未安装"
    ERRORS=$((ERRORS+1))
fi

INFO "检查 claude-max 别名定义..."
ALIAS_DEF=$(grep 'alias claude-max' ~/.zshrc 2>/dev/null)
if [ -n "$ALIAS_DEF" ]; then
    PASS "claude-max 别名已定义"
    echo "      $ALIAS_DEF"

    # 检查别名中的关键参数
    echo "$ALIAS_DEF" | grep -q "HTTPS_PROXY=http://127.0.0.1:1081" && \
        PASS "  含 HTTPS_PROXY" || { FAIL "  缺少 HTTPS_PROXY"; ERRORS=$((ERRORS+1)); }
    echo "$ALIAS_DEF" | grep -q "NODE_OPTIONS" && \
        PASS "  含 NODE_OPTIONS" || { FAIL "  缺少 NODE_OPTIONS"; ERRORS=$((ERRORS+1)); }
    echo "$ALIAS_DEF" | grep -q "node-proxy-bootstrap" && \
        PASS "  含 bootstrap 路径" || { FAIL "  缺少 bootstrap 路径"; ERRORS=$((ERRORS+1)); }
else
    FAIL "claude-max 别名未定义"
    ERRORS=$((ERRORS+1))
fi

INFO "模拟 claude-max: claude --version..."
if [ -n "$CLAUDE_PATH" ] && nc -z -w 1 127.0.0.1 1081 2>/dev/null; then
    VERSION_RESULT=$(_timeout 15 env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
        HTTPS_PROXY=http://127.0.0.1:1081 \
        HTTP_PROXY=http://127.0.0.1:1081 \
        NODE_OPTIONS="-r $HOME/.config/node-proxy-bootstrap.js" \
        claude --version 2>&1)
    if [ $? -eq 0 ] && echo "$VERSION_RESULT" | grep -q "Claude Code"; then
        PASS "claude --version 成功: $VERSION_RESULT"
    else
        FAIL "claude --version 失败或超时: $VERSION_RESULT"
        ERRORS=$((ERRORS+1))
    fi
fi

INFO "模拟 claude-max: claude auth status..."
if [ -n "$CLAUDE_PATH" ] && nc -z -w 1 127.0.0.1 1081 2>/dev/null; then
    AUTH_RESULT=$(_timeout 20 env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
        HTTPS_PROXY=http://127.0.0.1:1081 \
        HTTP_PROXY=http://127.0.0.1:1081 \
        NODE_OPTIONS="-r $HOME/.config/node-proxy-bootstrap.js" \
        claude auth status 2>&1)
    if echo "$AUTH_RESULT" | grep -q "loggedIn"; then
        PASS "claude auth status 成功"
        echo "$AUTH_RESULT" | grep -E "(loggedIn|email|subscriptionType)" | sed 's/^/      /'
    elif echo "$AUTH_RESULT" | grep -q "loggedIn.*false"; then
        WARN "未登录，需要执行: claude auth login (在代理环境下)"
    else
        FAIL "claude auth status 失败或超时: $(echo "$AUTH_RESULT" | head -3)"
        ERRORS=$((ERRORS+1))
    fi
fi

# ────────────────────────────────────────────────────────
echo ""
echo "── 第5层: 环境变量和路径 ─────────────────────────"
# ────────────────────────────────────────────────────────

INFO "npm 全局路径..."
echo "      npm root -g: $(npm root -g 2>/dev/null)"
echo "      npm prefix:  $(npm prefix -g 2>/dev/null)"

INFO "关键文件检查..."
for f in \
    "$HOME/Documents/vpntunnel/client/vpn-client" \
    "$HOME/Documents/vpntunnel/vpn.sh" \
    "$HOME/Documents/vpntunnel/bin/gost" \
    "$HOME/.config/node-proxy-bootstrap.js"; do
    if [ -f "$f" ]; then
        if [ -x "$f" ] || [[ "$f" == *.js ]]; then
            echo -e "      ${GREEN}✓${NC} $f"
        else
            echo -e "      ${RED}✗${NC} $f (存在但不可执行)"
        fi
    else
        echo -e "      ${RED}✗${NC} $f (不存在)"
    fi
done

INFO "bootstrap.js 中的 npm root 路径匹配..."
if [ -f "$BOOTSTRAP" ]; then
    # 测试 bootstrap 里动态获取的 npm root 是否和实际一致
    DYNAMIC_ROOT=$(node -e "console.log(require('child_process').execSync('npm root -g',{encoding:'utf8'}).trim())" 2>&1)
    echo "      动态 npm root: $DYNAMIC_ROOT"
    if [ -d "$DYNAMIC_ROOT/undici" ]; then
        PASS "动态路径下 undici 存在"
    else
        FAIL "动态路径下 undici 不存在！"
        echo "      bootstrap.js 用 'npm root -g' 动态查找 undici"
        echo "      但该路径下没有 undici，请执行: npm install -g undici"
        ERRORS=$((ERRORS+1))
    fi
fi

# ────────────────────────────────────────────────────────
echo ""
echo "═══════════════════════════════════════════════════"
if [ $ERRORS -eq 0 ]; then
    echo -e "${GREEN}  全部通过！claude-max 应该可以正常工作${NC}"
else
    echo -e "${RED}  发现 $ERRORS 个问题，请根据上方提示修复${NC}"
fi
echo "═══════════════════════════════════════════════════"
echo ""
