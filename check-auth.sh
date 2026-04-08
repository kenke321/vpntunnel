#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════
#  check-auth.sh  —  验证凭证迁移是否有效（带代理验证）
#  curl -sO http://192.168.0.105:9999/check-auth.sh && bash check-auth.sh
# ═══════════════════════════════════════════════════════════════

GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
BOOTSTRAP="$HOME/.config/node-proxy-bootstrap.js"

echo ""
echo "═══════════════════════════════════════════════════"
echo "  检查 Claude Code 登录状态"
echo "═══════════════════════════════════════════════════"
echo ""

# 0. 确保引导脚本是新版
echo -e "${YELLOW}➜  确保引导脚本为新版...${NC}"
mkdir -p "$HOME/.config"
cat > "$BOOTSTRAP" << 'JSEOF'
try {
  var proxy = process.env.HTTPS_PROXY || process.env.HTTP_PROXY;
  if (!proxy) throw new Error("no proxy env");
  var undici, paths = [
    "/opt/homebrew/lib/node_modules/undici",
    "/usr/local/lib/node_modules/undici",
    (process.env.HOME || "") + "/.npm-global/lib/node_modules/undici",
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
echo -e "${GREEN}✅ 引导脚本已更新${NC}"

# 1. 检查钥匙串里有没有凭证
echo ""
echo -e "${YELLOW}➜  检查钥匙串...${NC}"
CRED=$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null)
if [ -n "$CRED" ]; then
    echo -e "${GREEN}✅ 钥匙串中有凭证 (${#CRED} 字节)${NC}"
    # 检查凭证内容
    HAS_TOKEN=$(echo "$CRED" | grep -c "accessToken" 2>/dev/null)
    if [ "$HAS_TOKEN" -gt 0 ]; then
        echo -e "${GREEN}✅ 凭证包含 accessToken${NC}"
    else
        echo -e "${RED}❌ 凭证格式异常${NC}"
        echo "   内容前100字符: $(echo "$CRED" | head -c 100)"
    fi
else
    echo -e "${RED}❌ 钥匙串中无凭证${NC}"
    echo ""
    echo "  需要重新迁移。请在这台 Mac 执行:"
    echo "  curl -sO http://192.168.0.105:9999/migrate-auth.sh && bash migrate-auth.sh"
    exit 1
fi

# 2. 确保代理可用
echo ""
echo -e "${YELLOW}➜  检查代理...${NC}"
if ! nc -z -w 2 127.0.0.1 1080 2>/dev/null; then
    echo -e "${RED}❌ SOCKS5 端口 1080 未开放，请先 vpn start${NC}"
    exit 1
fi
echo -e "${GREEN}✅ SOCKS5 :1080 OK${NC}"

if ! nc -z -w 2 127.0.0.1 1081 2>/dev/null; then
    echo -e "${YELLOW}➜  启动 gost...${NC}"
    GOST_BIN=""
    for p in "$HOME/Documents/vpntunnel/bin/gost" "$(which gost 2>/dev/null)"; do
        [ -x "$p" ] && GOST_BIN="$p" && break
    done
    [ -n "$GOST_BIN" ] && "$GOST_BIN" -L http://127.0.0.1:1081 -F socks5://127.0.0.1:1080 > /dev/null 2>&1 &
    sleep 2
fi
if nc -z -w 2 127.0.0.1 1081 2>/dev/null; then
    echo -e "${GREEN}✅ HTTP :1081 OK${NC}"
else
    echo -e "${RED}❌ HTTP 代理未就绪${NC}"
    exit 1
fi

# 3. 带代理执行 claude auth status
echo ""
echo -e "${YELLOW}➜  带代理执行 claude auth status...${NC}"
R=$(env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
    HTTPS_PROXY=http://127.0.0.1:1081 \
    HTTP_PROXY=http://127.0.0.1:1081 \
    NODE_OPTIONS="-r $BOOTSTRAP" \
    claude auth status 2>&1 &
    BGPID=$!
    ( sleep 25; kill $BGPID 2>/dev/null ) &
    KILLPID=$!
    wait $BGPID 2>/dev/null
    kill $KILLPID 2>/dev/null
)

echo "$R"
echo ""

if echo "$R" | grep -q '"loggedIn": true'; then
    echo -e "${GREEN}═══════════════════════════════════════════════════${NC}"
    echo -e "${GREEN}  凭证迁移有效！已登录成功！${NC}"
    echo -e "${GREEN}═══════════════════════════════════════════════════${NC}"
    echo ""
    echo "  直接使用: source ~/.zshrc && claude-max"
elif echo "$R" | grep -q '"loggedIn": false'; then
    echo -e "${RED}═══════════════════════════════════════════════════${NC}"
    echo -e "${RED}  凭证无效（token 可能绑定了原设备）${NC}"
    echo -e "${RED}═══════════════════════════════════════════════════${NC}"
    echo ""
    echo "  需要在本机重新登录。将临时设置系统代理让浏览器也能访问..."
    echo ""
    read -p "  按回车开始登录流程（会打开浏览器）..."

    # 设置系统代理
    networksetup -setsecurewebproxy Wi-Fi 127.0.0.1 1081 2>/dev/null
    networksetup -setwebproxy Wi-Fi 127.0.0.1 1081 2>/dev/null

    # 执行登录
    env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
        HTTPS_PROXY=http://127.0.0.1:1081 \
        HTTP_PROXY=http://127.0.0.1:1081 \
        NODE_OPTIONS="-r $BOOTSTRAP" \
        claude auth login

    # 恢复系统代理
    networksetup -setsecurewebproxystate Wi-Fi off 2>/dev/null
    networksetup -setwebproxystate Wi-Fi off 2>/dev/null
    echo -e "${GREEN}✅ 系统代理已恢复${NC}"

    # 再次验证
    echo ""
    echo -e "${YELLOW}➜  验证...${NC}"
    env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
        HTTPS_PROXY=http://127.0.0.1:1081 \
        HTTP_PROXY=http://127.0.0.1:1081 \
        NODE_OPTIONS="-r $BOOTSTRAP" \
        claude auth status 2>&1
else
    echo -e "${RED}  超时或异常${NC}"
fi
