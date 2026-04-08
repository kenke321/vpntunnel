#!/bin/bash
set -e

echo "=== VPN Server Setup ==="

# 1. 安装 Go
if ! command -v go &>/dev/null; then
    echo "[*] Installing Go..."
    cd /tmp
    wget -q https://go.dev/dl/go1.21.6.linux-amd64.tar.gz
    tar -C /usr/local -xzf go1.21.6.linux-amd64.tar.gz
    echo 'export PATH=$PATH:/usr/local/go/bin' >> /etc/profile
    export PATH=$PATH:/usr/local/go/bin
    echo "[OK] Go installed: $(go version)"
else
    echo "[OK] Go already installed: $(go version)"
fi

export PATH=$PATH:/usr/local/go/bin

# 2. 创建项目目录
mkdir -p /opt/vpntunnel
cd /opt/vpntunnel

# 3. 下载依赖并编译
echo "[*] Building server..."
go mod tidy
go build -o vpn-server . 2>&1
echo "[OK] Build success"

# 4. 开放防火墙端口
if command -v ufw &>/dev/null; then
    ufw allow 8443/tcp 2>/dev/null || true
    echo "[OK] UFW port 8443 opened"
fi
if command -v firewall-cmd &>/dev/null; then
    firewall-cmd --permanent --add-port=8443/tcp 2>/dev/null || true
    firewall-cmd --reload 2>/dev/null || true
    echo "[OK] Firewall port 8443 opened"
fi
# iptables fallback
iptables -I INPUT -p tcp --dport 8443 -j ACCEPT 2>/dev/null || true

# 5. 注册 systemd 服务
cat > /etc/systemd/system/vpn-server.service << 'EOF'
[Unit]
Description=VPN Tunnel Server
After=network.target

[Service]
WorkingDirectory=/opt/vpntunnel
ExecStart=/opt/vpntunnel/vpn-server
Restart=always
RestartSec=3
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable vpn-server
systemctl restart vpn-server
sleep 2

# 6. 检查状态
if systemctl is-active --quiet vpn-server; then
    echo "[OK] Service is running!"
    echo ""
    echo "=== Test command (run from your Mac) ==="
    SERVER_IP=$(curl -s ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')
    echo "curl -v ws://${SERVER_IP}:8443/api/v1/stream"
else
    echo "[FAIL] Service failed to start. Logs:"
    journalctl -u vpn-server -n 20
    exit 1
fi
