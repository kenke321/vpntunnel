#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════
#  fix-login.sh  —  修复 claude auth login (让浏览器走代理)
#  curl -sO http://192.168.0.105:9999/fix-login.sh && bash fix-login.sh
# ═══════════════════════════════════════════════════════════════

GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'

echo ""
echo "═══════════════════════════════════════════════════"
echo "  修复 Claude Code 登录"
echo "═══════════════════════════════════════════════════"
echo ""

# 1. 确保 gost 在运行
if ! nc -z -w 2 127.0.0.1 1081 2>/dev/null; then
    echo -e "${YELLOW}➜  启动 gost HTTP 代理...${NC}"
    GOST_BIN=""
    for p in "$HOME/Documents/vpntunnel/bin/gost" "$(which gost 2>/dev/null)"; do
        [ -x "$p" ] && GOST_BIN="$p" && break
    done
    if [ -n "$GOST_BIN" ]; then
        "$GOST_BIN" -L http://127.0.0.1:1081 -F socks5://127.0.0.1:1080 > /dev/null 2>&1 &
        sleep 2
    fi
fi

if ! nc -z -w 2 127.0.0.1 1081 2>/dev/null; then
    echo -e "${RED}❌ gost HTTP 代理未启动，请先 vpn start${NC}"
    exit 1
fi

# 2. 设置 macOS 系统 HTTPS 代理 (让浏览器走 HTTP 代理)
echo -e "${YELLOW}➜  临时设置系统 HTTPS 代理 → 127.0.0.1:1081${NC}"
echo -e "${YELLOW}   (浏览器将通过 VPN 访问 anthropic.com)${NC}"
echo ""

networksetup -setsecurewebproxy Wi-Fi 127.0.0.1 1081 2>/dev/null
networksetup -setwebproxy Wi-Fi 127.0.0.1 1081 2>/dev/null

echo -e "${GREEN}✅ 系统代理已设置${NC}"
echo ""
echo "  现在请执行:"
echo ""
echo "    HTTPS_PROXY=http://127.0.0.1:1081 HTTP_PROXY=http://127.0.0.1:1081 NODE_OPTIONS=\"-r \$HOME/.config/node-proxy-bootstrap.js\" claude auth login"
echo ""
echo "  浏览器会打开 Anthropic 登录页面，正常登录即可。"
echo ""
echo "  ⚠️  登录完成后，执行以下命令恢复系统代理:"
echo ""
echo "    bash -c 'networksetup -setsecurewebproxystate Wi-Fi off; networksetup -setwebproxystate Wi-Fi off; echo Done'"
echo ""

# 等待用户操作
read -p "按回车开始登录（或 Ctrl+C 取消）..."

# 3. 执行 claude auth login
echo ""
echo -e "${YELLOW}➜  启动 claude auth login...${NC}"
env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
    HTTPS_PROXY=http://127.0.0.1:1081 \
    HTTP_PROXY=http://127.0.0.1:1081 \
    NODE_OPTIONS="-r $HOME/.config/node-proxy-bootstrap.js" \
    claude auth login

LOGIN_EXIT=$?

# 4. 恢复系统代理
echo ""
echo -e "${YELLOW}➜  恢复系统代理设置...${NC}"
networksetup -setsecurewebproxystate Wi-Fi off 2>/dev/null
networksetup -setwebproxystate Wi-Fi off 2>/dev/null
echo -e "${GREEN}✅ 系统代理已恢复${NC}"

# 5. 验证
if [ $LOGIN_EXIT -eq 0 ]; then
    echo ""
    echo -e "${YELLOW}➜  验证登录状态...${NC}"
    env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL \
        HTTPS_PROXY=http://127.0.0.1:1081 \
        HTTP_PROXY=http://127.0.0.1:1081 \
        NODE_OPTIONS="-r $HOME/.config/node-proxy-bootstrap.js" \
        claude auth status
    echo ""
    echo -e "${GREEN}✅ 登录完成！现在可以使用:${NC}"
    echo "    source ~/.zshrc && claude-max"
fi
