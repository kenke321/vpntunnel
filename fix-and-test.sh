#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════
#  fix-and-test.sh  —  修复引导脚本 + 完整诊断
#  另一台 Mac 执行:
#    curl -sO http://192.168.0.105:9999/fix-and-test.sh && bash fix-and-test.sh
# ═══════════════════════════════════════════════════════════════

GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
PASS() { echo -e "${GREEN}✅ PASS: $*${NC}"; }
FAIL() { echo -e "${RED}❌ FAIL: $*${NC}"; }
INFO() { echo -e "${YELLOW}➜  $*${NC}"; }
WARN() { echo -e "${YELLOW}⚠️  $*${NC}"; }

ERRORS=0
BOOTSTRAP="$HOME/.config/node-proxy-bootstrap.js"

echo ""
echo "═══════════════════════════════════════════════════"
echo "  修复 + 诊断工具"
echo "═══════════════════════════════════════════════════"
echo "  主机: $(hostname) | 架构: $(uname -m)"
echo "  Node: $(node --version 2>/dev/null || echo 'NOT FOUND')"
echo "  npm root: $(npm root -g 2>/dev/null)"
echo ""

# ══════════════════════════════════════════════════════
echo "── 修复: 重写 node-proxy-bootstrap.js ───────────"
# ══════════════════════════════════════════════════════

INFO "写入新版引导脚本 (去掉 execSync，兼容 Node 24 + undici v8)..."
mkdir -p "$HOME/.config"
cat > "$BOOTSTRAP" << 'JSEOF'
try {
  var proxy = process.env.HTTPS_PROXY || process.env.HTTP_PROXY;
  if (!proxy) throw new Error("no proxy env");
  var undici, paths = [
    "/opt/homebrew/lib/node_modules/undici",
    "/usr/local/lib/node_modules/undici",
    (process.env.HOME || "") + "/.npm-global/lib/node_modules/undici",
    (process.env.HOME || "") + "/node_modules/undici",
  ];
  for (var i = 0; i < paths.length; i++) {
    try { undici = require(paths[i]); break; } catch(e) {}
  }
  if (!undici) throw new Error("undici not found");
  if (typeof undici.EnvHttpProxyAgent === "function") {
    undici.setGlobalDispatcher(new undici.EnvHttpProxyAgent());
  } else if (typeof undici.ProxyAgent === "function") {
    undici.setGlobalDispatcher(new undici.ProxyAgent(proxy));
  }
} catch(e) {}
JSEOF
PASS "引导脚本已重写: $BOOTSTRAP"

# ══════════════════════════════════════════════════════
echo ""
echo "── 第1层: VPN + SOCKS5 (端口 1080) ──────────────"
# ══════════════════════════════════════════════════════

if pgrep -f vpn-client > /dev/null 2>&1; then
    PASS "vpn-client 在运行"
else
    FAIL "vpn-client 未运行！请先执行: vpn start"; ERRORS=$((ERRORS+1))
fi

if nc -z -w 3 127.0.0.1 1080 2>/dev/null; then
    PASS "SOCKS5 端口 1080 开放"
else
    FAIL "SOCKS5 端口 1080 未开放"; ERRORS=$((ERRORS+1))
fi

INFO "SOCKS5 → Anthropic API..."
R=$(curl -s --max-time 10 --proxy socks5h://127.0.0.1:1080 https://api.anthropic.com 2>&1)
RC=$?
if [ $RC -eq 0 ] && [ -n "$R" ]; then
    PASS "SOCKS5 → Anthropic 可达 (收到响应 ${#R} 字节)"
else
    FAIL "SOCKS5 → Anthropic 连接失败 (curl exit=$RC)"; ERRORS=$((ERRORS+1))
fi

# ══════════════════════════════════════════════════════
echo ""
echo "── 第2层: gost HTTP 代理 (端口 1081) ────────────"
# ══════════════════════════════════════════════════════

GOST_BIN=""
for p in "$HOME/Documents/vpntunnel/bin/gost" "$(which gost 2>/dev/null)"; do
    [ -x "$p" ] && GOST_BIN="$p" && break
done
[ -n "$GOST_BIN" ] && PASS "gost: $GOST_BIN" || { FAIL "gost 未找到"; ERRORS=$((ERRORS+1)); }

if nc -z -w 3 127.0.0.1 1081 2>/dev/null; then
    PASS "HTTP 代理端口 1081 开放"
else
    WARN "端口 1081 未开放，尝试启动 gost..."
    if [ -n "$GOST_BIN" ]; then
        "$GOST_BIN" -L http://127.0.0.1:1081 -F socks5://127.0.0.1:1080 > /dev/null 2>&1 &
        sleep 2
        if nc -z -w 3 127.0.0.1 1081 2>/dev/null; then
            PASS "gost 已自动启动"
        else
            FAIL "gost 启动失败"; ERRORS=$((ERRORS+1))
        fi
    fi
fi

INFO "HTTP 代理 → Anthropic API..."
R=$(curl -s --max-time 10 --proxy http://127.0.0.1:1081 https://api.anthropic.com 2>&1)
RC=$?
if [ $RC -eq 0 ] && [ -n "$R" ]; then
    PASS "HTTP 代理 → Anthropic 可达 (收到响应 ${#R} 字节)"
else
    FAIL "HTTP 代理 → Anthropic 连接失败 (curl exit=$RC)"; ERRORS=$((ERRORS+1))
fi

# ══════════════════════════════════════════════════════
echo ""
echo "── 第3层: Node.js 代理注入 ──────────────────────"
# ══════════════════════════════════════════════════════

INFO "undici 检查..."
UNDICI_FOUND=""
for p in "/opt/homebrew/lib/node_modules/undici" "/usr/local/lib/node_modules/undici" "$HOME/.npm-global/lib/node_modules/undici"; do
    if [ -d "$p" ]; then
        VER=$(node -e "try{console.log(require('$p/package.json').version)}catch(e){console.log('?')}" 2>/dev/null)
        PASS "undici v$VER at $p"
        UNDICI_FOUND="$p"
        break
    fi
done
[ -z "$UNDICI_FOUND" ] && { FAIL "undici 未找到！执行: npm install -g undici"; ERRORS=$((ERRORS+1)); }

INFO "NODE_OPTIONS 注入测试 (5秒超时)..."
R=$(HTTPS_PROXY=http://127.0.0.1:1081 NODE_OPTIONS="-r $BOOTSTRAP" \
    node -e "console.log('INJECT_OK')" 2>&1 &
    PID=$!; sleep 5; kill $PID 2>/dev/null; wait $PID 2>/dev/null)
# 重新执行一次取结果
R=$(HTTPS_PROXY=http://127.0.0.1:1081 NODE_OPTIONS="-r $BOOTSTRAP" \
    node -e "console.log('INJECT_OK'); process.exit(0)" 2>&1 &
    BGPID=$!
    ( sleep 5; kill $BGPID 2>/dev/null ) &
    KILLPID=$!
    wait $BGPID 2>/dev/null
    EXIT=$?
    kill $KILLPID 2>/dev/null
    echo "__EXIT=$EXIT"
)
if echo "$R" | grep -q "INJECT_OK"; then
    PASS "NODE_OPTIONS 注入成功"
else
    FAIL "NODE_OPTIONS 注入失败或超时"
    echo "      输出: $R"
    ERRORS=$((ERRORS+1))
fi

INFO "Node.js fetch → Anthropic (15秒超时)..."
R=$(HTTPS_PROXY=http://127.0.0.1:1081 NODE_OPTIONS="-r $BOOTSTRAP" \
    node -e "
var t=setTimeout(function(){console.log('TIMEOUT');process.exit(1)},14000);
fetch('https://api.anthropic.com').then(function(r){
  clearTimeout(t);console.log('STATUS:'+r.status);process.exit(0);
}).catch(function(e){clearTimeout(t);console.log('ERROR:'+e.message);process.exit(1)});
" 2>&1)
if echo "$R" | grep -qE "STATUS:[0-9]"; then
    STATUS=$(echo "$R" | grep -o "STATUS:[0-9]*")
    PASS "Node.js fetch 成功 ($STATUS)"
elif echo "$R" | grep -q "TIMEOUT"; then
    FAIL "Node.js fetch 超时 — 代理注入未生效"; ERRORS=$((ERRORS+1))
elif echo "$R" | grep -q "ERROR"; then
    FAIL "Node.js fetch 错误: $(echo "$R" | grep ERROR)"; ERRORS=$((ERRORS+1))
else
    FAIL "Node.js fetch 异常: $R"; ERRORS=$((ERRORS+1))
fi

# ══════════════════════════════════════════════════════
echo ""
echo "── 第4层: Claude Code ───────────────────────────"
# ══════════════════════════════════════════════════════

CLAUDE_BIN=$(which claude 2>/dev/null)
[ -n "$CLAUDE_BIN" ] && PASS "claude: $CLAUDE_BIN" || { FAIL "claude 未安装"; ERRORS=$((ERRORS+1)); }

if [ -n "$CLAUDE_BIN" ]; then
    INFO "claude --version (15秒超时)..."
    R=$(env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
        HTTPS_PROXY=http://127.0.0.1:1081 HTTP_PROXY=http://127.0.0.1:1081 \
        NODE_OPTIONS="-r $BOOTSTRAP" claude --version 2>&1 &
        BGPID=$!
        ( sleep 15; kill $BGPID 2>/dev/null ) &
        KILLPID=$!
        wait $BGPID 2>/dev/null
        kill $KILLPID 2>/dev/null
    )
    if echo "$R" | grep -q "Claude Code"; then
        PASS "claude --version: $(echo "$R" | grep 'Claude Code')"
    else
        FAIL "claude --version 超时或失败"
        [ -n "$R" ] && echo "      输出: $R"
        ERRORS=$((ERRORS+1))
    fi

    INFO "claude auth status (20秒超时)..."
    R=$(env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
        HTTPS_PROXY=http://127.0.0.1:1081 HTTP_PROXY=http://127.0.0.1:1081 \
        NODE_OPTIONS="-r $BOOTSTRAP" claude auth status 2>&1 &
        BGPID=$!
        ( sleep 20; kill $BGPID 2>/dev/null ) &
        KILLPID=$!
        wait $BGPID 2>/dev/null
        kill $KILLPID 2>/dev/null
    )
    if echo "$R" | grep -q '"loggedIn": true'; then
        PASS "已登录 Max"
        echo "$R" | grep -E "(email|subscriptionType)" | sed 's/^/      /'
    elif echo "$R" | grep -q "loggedIn"; then
        WARN "未登录，需要迁移凭证"
    else
        FAIL "auth status 超时或失败"
        [ -n "$R" ] && echo "      输出: $(echo "$R" | head -3)"
        ERRORS=$((ERRORS+1))
    fi
fi

# ══════════════════════════════════════════════════════
echo ""
echo "── 第5层: 别名和文件 ────────────────────────────"
# ══════════════════════════════════════════════════════

ALIAS_DEF=$(grep 'alias claude-max' ~/.zshrc 2>/dev/null | tail -1)
[ -n "$ALIAS_DEF" ] && PASS "claude-max 别名已定义" || { FAIL "claude-max 别名未定义"; ERRORS=$((ERRORS+1)); }

INFO "关键文件:"
for f in "$HOME/Documents/vpntunnel/client/vpn-client" \
         "$HOME/Documents/vpntunnel/vpn.sh" \
         "$BOOTSTRAP"; do
    [ -f "$f" ] && echo -e "      ${GREEN}✓${NC} $f" || echo -e "      ${RED}✗${NC} $f"
done

GOST_EXISTS=""
for p in "$HOME/Documents/vpntunnel/bin/gost" "$(which gost 2>/dev/null)"; do
    [ -x "$p" ] && GOST_EXISTS="$p" && break
done
[ -n "$GOST_EXISTS" ] && echo -e "      ${GREEN}✓${NC} gost: $GOST_EXISTS" || echo -e "      ${RED}✗${NC} gost"

# ══════════════════════════════════════════════════════
echo ""
echo "═══════════════════════════════════════════════════"
if [ $ERRORS -eq 0 ]; then
    echo -e "${GREEN}  全部通过！执行:${NC}"
    echo ""
    echo "    source ~/.zshrc && claude-max"
else
    echo -e "${RED}  发现 $ERRORS 个问题，请根据上方提示修复${NC}"
fi
echo "═══════════════════════════════════════════════════"
echo ""
