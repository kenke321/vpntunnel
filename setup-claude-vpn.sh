#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════
#  setup-claude-vpn.sh  —  一键部署 VPN + Claude Code 代理方案
#
#  在新 Mac 上执行:
#    bash setup-claude-vpn.sh
#
#  前提: 已安装 Node.js, npm, Claude Code
#  无需网络 — gost/undici 均从包内离线安装
# ═══════════════════════════════════════════════════════════════

set -e

GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
ok()   { echo -e "${GREEN}✅ $*${NC}"; }
err()  { echo -e "${RED}❌ $*${NC}"; exit 1; }
warn() { echo -e "${YELLOW}⚠️  $*${NC}"; }
info() { echo -e "${YELLOW}➜  $*${NC}"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="$HOME/Documents/vpntunnel"
ARCH=$(uname -m)

echo ""
echo "═══════════════════════════════════════════════════"
echo "  VPN + Claude Code 代理方案 — 一键部署"
echo "═══════════════════════════════════════════════════"
echo "  架构: $ARCH"
echo ""

# ── 1. 检查前置依赖 ──────────────────────────────────────
info "检查依赖..."

command -v node  >/dev/null 2>&1 || err "请先安装 Node.js: brew install node"
command -v npm   >/dev/null 2>&1 || err "npm 未找到"
command -v claude >/dev/null 2>&1 || warn "Claude Code 未安装，部署完成后请执行: npm install -g @anthropic-ai/claude-code"

ok "基础依赖检查通过"

# ── 2. 部署 gost (SOCKS5 → HTTP 代理转换) ──────────────────
info "部署 gost..."

GOST_DIR="$INSTALL_DIR/bin"
mkdir -p "$GOST_DIR"

if [ "$ARCH" = "arm64" ]; then
    GOST_SRC="$SCRIPT_DIR/bin/gost-arm64"
else
    GOST_SRC="$SCRIPT_DIR/bin/gost-amd64"
fi

if [ -f "$GOST_SRC" ]; then
    cp "$GOST_SRC" "$GOST_DIR/gost"
    chmod +x "$GOST_DIR/gost"
    ok "gost 已部署 (离线, $ARCH)"
elif command -v gost >/dev/null 2>&1; then
    ok "gost 已存在于系统 PATH"
else
    warn "包内无 $ARCH 的 gost 二进制，尝试 brew 安装..."
    if command -v brew >/dev/null 2>&1; then
        brew install gost || err "gost 安装失败，请手动安装: brew install gost"
        ok "gost 通过 brew 安装完成"
    else
        err "无法安装 gost。请手动安装: brew install gost"
    fi
fi

# ── 3. 安装 undici (Node.js 代理支持) ──────────────────────
info "安装 undici..."

NPM_GLOBAL_ROOT="$(npm root -g)"
if [ -d "$NPM_GLOBAL_ROOT/undici" ]; then
    ok "undici 已安装"
else
    if [ -f "$SCRIPT_DIR/offline/undici.tgz" ]; then
        npm install -g "$SCRIPT_DIR/offline/undici.tgz"
        ok "undici 已安装 (离线包)"
    else
        npm install -g undici 2>/dev/null && ok "undici 已安装 (在线)" || warn "undici 安装失败，请联网后执行: npm install -g undici"
    fi
fi

# ── 4. 部署 VPN 客户端 ─────────────────────────────────────
info "部署 VPN 客户端..."
mkdir -p "$INSTALL_DIR/client"

if [ "$ARCH" = "arm64" ]; then
    CLIENT_SRC="$SCRIPT_DIR/client/vpn-client"
else
    CLIENT_SRC="$SCRIPT_DIR/client/vpn-client-amd64"
fi

if [ ! -f "$CLIENT_SRC" ]; then
    err "找不到客户端二进制: $CLIENT_SRC"
fi

cp "$CLIENT_SRC" "$INSTALL_DIR/client/vpn-client"
chmod +x "$INSTALL_DIR/client/vpn-client"
ok "VPN 客户端已部署 ($ARCH)"

# 复制配置和管理脚本
cp "$SCRIPT_DIR/client/config.json" "$INSTALL_DIR/client/config.json"
cp "$SCRIPT_DIR/vpn.sh" "$INSTALL_DIR/vpn.sh"
chmod +x "$INSTALL_DIR/vpn.sh"
ok "vpn.sh 管理脚本已就位"

# ── 5. 创建 Node.js 代理引导脚本 ─────────────────────────
info "配置 Node.js 代理引导..."
mkdir -p "$HOME/.config"

cat > "$HOME/.config/node-proxy-bootstrap.js" << 'NODESCRIPT'
// Node.js 代理引导脚本
// 让 Claude Code (Node.js) 的 fetch 请求通过 HTTP 代理
// 原理: 用 undici 的 EnvHttpProxyAgent 替换全局 dispatcher
//       使 fetch() 自动读取 HTTPS_PROXY 环境变量
try {
  var undiciPath = require("path").join(
    require("child_process").execSync("npm root -g", { encoding: "utf8" }).trim(),
    "undici"
  );
  var _u = require(undiciPath);
  _u.setGlobalDispatcher(new _u.EnvHttpProxyAgent());
} catch(e) {
  // 静默失败，不影响非代理场景
}
NODESCRIPT

ok "node-proxy-bootstrap.js 已创建"

# ── 6. 配置 shell (zshrc) ────────────────────────────────
info "配置 shell..."

ZSHRC="$HOME/.zshrc"
touch "$ZSHRC"

# 删除旧的自动生成块（如果有）
if grep -q "# ── VPN + Claude Code 代理 (auto-generated)" "$ZSHRC" 2>/dev/null; then
    info "检测到已有配置，将替换..."
    sed -i '' '/# ── VPN + Claude Code 代理 (auto-generated)/,/# ── END VPN + Claude Code ──/d' "$ZSHRC"
fi

# 确定 gost 路径
if [ -x "$GOST_DIR/gost" ]; then
    GOST_CMD="$GOST_DIR/gost"
elif command -v gost >/dev/null 2>&1; then
    GOST_CMD="gost"
else
    GOST_CMD="$GOST_DIR/gost"
fi

cat >> "$ZSHRC" << ZSHRC_BLOCK

# ── VPN + Claude Code 代理 (auto-generated) ──────────────
# VPN 管理函数
vpn() {
    local script="\$HOME/Documents/vpntunnel/vpn.sh"
    case "\${1:-}" in
        start)
            bash "\$script" start
            export ALL_PROXY=socks5h://127.0.0.1:1080
            export HTTPS_PROXY=socks5h://127.0.0.1:1080
            export HTTP_PROXY=socks5h://127.0.0.1:1080
            export NO_PROXY="localhost,127.0.0.1,*.cn,*.baidu.com,*.qq.com,*.aliyun.com,*.taobao.com,*.jd.com,*.bilibili.com,*.weibo.com,*.zhihu.com,*.wps.cn,*.wpscdn.cn,*.shopee.com,*.shopee.io,*.sea.com,*.feishu.cn,*.dingtalk.com,*.apple.com,*.microsoft.com,*.github.com,10.*,172.16.*,192.168.*"
            # 启动 gost HTTP 代理 (供 Node.js/Claude Code 使用)
            if ! nc -z 127.0.0.1 1081 2>/dev/null; then
                "$GOST_CMD" -L http://127.0.0.1:1081 -F socks5://127.0.0.1:1080 > /dev/null 2>&1 &
                echo "  HTTP proxy     : 127.0.0.1:1081 (for Node.js)"
            fi
            ;;
        stop)
            bash "\$script" stop
            unset ALL_PROXY HTTPS_PROXY HTTP_PROXY NO_PROXY
            pkill -f "gost.*1081" 2>/dev/null
            ;;
        *)
            bash "\$script" "\$@"
            ;;
    esac
}

# Claude Code Max 订阅模式（通过 VPN 代理连接 Anthropic API）
alias claude-max='env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL -u ANTHROPIC_MODEL HTTPS_PROXY=http://127.0.0.1:1081 HTTP_PROXY=http://127.0.0.1:1081 NODE_OPTIONS="-r \$HOME/.config/node-proxy-bootstrap.js" claude'
# ── END VPN + Claude Code ──────────────────────────────────
ZSHRC_BLOCK

ok "shell 配置已写入 ~/.zshrc"

# ── 7. 验证 ──────────────────────────────────────────────
echo ""
info "运行验证..."

[ -x "$INSTALL_DIR/client/vpn-client" ] && ok "VPN 客户端可执行" || warn "VPN 客户端异常"
[ -x "$GOST_DIR/gost" ] || command -v gost >/dev/null 2>&1 && ok "gost 可用" || warn "gost 不可用"
[ -f "$HOME/.config/node-proxy-bootstrap.js" ] && ok "Node.js 代理脚本就位" || warn "代理脚本缺失"
[ -d "$(npm root -g)/undici" ] && ok "undici 已安装" || warn "undici 未安装（需联网: npm install -g undici）"

echo ""
echo "═══════════════════════════════════════════════════"
echo -e "${GREEN}  部署完成！${NC}"
echo "═══════════════════════════════════════════════════"
echo ""
echo "  使用方法:"
echo "    1. source ~/.zshrc"
echo "    2. vpn start          # 启动 VPN + gost 代理"
echo "    3. claude-max          # 以 Max 订阅启动 Claude Code"
echo ""
echo "  首次使用需要登录:"
echo "    vpn start && claude auth login"
echo ""
echo "  架构:"
echo "    vpn-client (SOCKS5:1080)"
echo "        ↓"
echo "    gost (HTTP:1081 → SOCKS5:1080)"
echo "        ↓"
echo "    Claude Code (HTTPS_PROXY → undici EnvHttpProxyAgent)"
echo "        ↓"
echo "    新加坡服务器 → api.anthropic.com"
echo ""
