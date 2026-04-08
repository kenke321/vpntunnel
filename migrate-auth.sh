#!/usr/bin/env bash
# 将 Claude Code Max 登录凭证写入本机钥匙串（无需浏览器登录）
GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'

echo ""
echo "═══════════════════════════════════════════════"
echo "  Claude Code 登录凭证迁移"
echo "═══════════════════════════════════════════════"
echo ""

# 先删除旧的（如果有）
security delete-generic-password -s "Claude Code-credentials" 2>/dev/null

# 写入凭证
CREDENTIAL='{"claudeAiOauth":{"accessToken":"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","refreshToken":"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","expiresAt":1775492891314,"scopes":["user:inference","user:mcp_servers","user:profile","user:sessions:claude_code"],"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}}'

security add-generic-password \
    -s "Claude Code-credentials" \
    -a "Claude Code-credentials" \
    -w "$CREDENTIAL" \
    -U 2>/dev/null

if [ $? -eq 0 ]; then
    echo -e "${GREEN}✅ 凭证已写入钥匙串${NC}"
    echo ""
    echo "  验证:"
    echo "    claude auth status"
    echo ""
    echo "  使用:"
    echo "    claude-max"
else
    echo -e "${RED}❌ 写入失败${NC}"
    exit 1
fi

# 自毁（凭证不应留在磁盘上）
rm -f "$0"
echo "  (脚本已自动删除)"
