#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════
#  pack-deploy.sh  —  打包部署包（含所有离线依赖）
#  生成 vpntunnel-deploy.tar.gz，新 Mac 上无需网络即可部署
# ═══════════════════════════════════════════════════════════

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STAGING="/tmp/vpntunnel-deploy"
OUTPUT="$SCRIPT_DIR/vpntunnel-deploy.tar.gz"

echo "➜  准备打包..."

rm -rf "$STAGING"
mkdir -p "$STAGING/client" "$STAGING/bin" "$STAGING/offline"

# VPN 客户端二进制（双架构）
cp "$SCRIPT_DIR/client/vpn-client"       "$STAGING/client/vpn-client"
[ -f "$SCRIPT_DIR/client/vpn-client-amd64" ] && \
cp "$SCRIPT_DIR/client/vpn-client-amd64" "$STAGING/client/vpn-client-amd64"
cp "$SCRIPT_DIR/client/config.json"      "$STAGING/client/config.json"

# gost 二进制（双架构）
[ -f "$SCRIPT_DIR/bin/gost-arm64" ] && cp "$SCRIPT_DIR/bin/gost-arm64" "$STAGING/bin/gost-arm64"
[ -f "$SCRIPT_DIR/bin/gost-amd64" ] && cp "$SCRIPT_DIR/bin/gost-amd64" "$STAGING/bin/gost-amd64"

# undici 离线包
for f in "$SCRIPT_DIR"/offline/undici-*.tgz; do
    [ -f "$f" ] && cp "$f" "$STAGING/offline/undici.tgz"
done

# 脚本和文档
cp "$SCRIPT_DIR/vpn.sh"              "$STAGING/vpn.sh"
cp "$SCRIPT_DIR/setup-claude-vpn.sh" "$STAGING/setup-claude-vpn.sh"
cp "$SCRIPT_DIR/test-claude-max.sh"  "$STAGING/test-claude-max.sh"
cp "$SCRIPT_DIR/DEPLOY-GUIDE.md"     "$STAGING/DEPLOY-GUIDE.md"

chmod +x "$STAGING/client/vpn-client" "$STAGING/bin/"gost-* 2>/dev/null
chmod +x "$STAGING/vpn.sh" "$STAGING/setup-claude-vpn.sh"

# 打包
cd /tmp
tar czf "$OUTPUT" vpntunnel-deploy

# 清理
rm -rf "$STAGING"

SIZE=$(du -h "$OUTPUT" | cut -f1)
echo "✅ 打包完成: $OUTPUT ($SIZE)"
echo ""
echo "包内容:"
tar tzf "$OUTPUT" | sed 's/^/  /'
echo ""
echo "在新 Mac 上部署:"
echo "  tar xzf vpntunnel-deploy.tar.gz"
echo "  bash vpntunnel-deploy/setup-claude-vpn.sh"
