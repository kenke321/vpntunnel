# VPN + Claude Code 代理方案 — 部署指南

> 解决在中国大陆使用 Claude Code Max 订阅时 API 被墙的问题。

---

## 问题背景

Claude Code 的 Max 订阅模式使用 OAuth 认证，需要直连 `api.anthropic.com`。
在中国大陆，该域名被 GFW 封锁。即使有 SOCKS5 代理，Node.js（Claude Code 的运行时）
**不支持 SOCKS5 代理环境变量**（`ALL_PROXY=socks5h://...` 对 Node.js 无效）。

### 为什么常见方案都不行

| 方案 | 结果 | 原因 |
|------|------|------|
| `ALL_PROXY=socks5h://...` | ❌ | Node.js 不读 SOCKS5 环境变量 |
| `HTTPS_PROXY=socks5h://...` | ❌ | 同上 |
| `proxychains4` | ❌ | macOS SIP 保护，拦截不到所有进程 |
| 系统偏好设置 SOCKS 代理 | ❌ | Node.js 不读 macOS 系统代理 |

### 本方案的架构

```
Claude Code (Node.js)
    │ HTTPS_PROXY=http://127.0.0.1:1081
    │ + undici EnvHttpProxyAgent (通过 NODE_OPTIONS 注入)
    ▼
gost (HTTP CONNECT 代理, 端口 1081)
    │ 转发到 SOCKS5
    ▼
vpn-client (SOCKS5 代理, 端口 1080)
    │ WebSocket over TLS
    ▼
新加坡服务器 (43.119.41.128)
    │ TCP
    ▼
api.anthropic.com
```

**关键点**：用 `gost` 把 SOCKS5 转成 HTTP 代理，再用 `undici` 的 `EnvHttpProxyAgent`
在 Node.js 进程内部注入代理支持。这样 Claude Code 的所有 `fetch` 请求都会自动走代理。

---

## 方案组件

| 组件 | 作用 | 端口 |
|------|------|------|
| `vpn-client` | 自研 VPN 客户端，SOCKS5 代理 | 127.0.0.1:**1080** |
| `gost` | SOCKS5 → HTTP CONNECT 代理转换 | 127.0.0.1:**1081** |
| `node-proxy-bootstrap.js` | Node.js 启动时注入代理 Agent | - |
| `undici` (npm) | 提供 `EnvHttpProxyAgent` | - |

---

## 一键部署（新 Mac）

### 前提条件

- macOS（Apple Silicon 或 Intel）
- 已安装 [Homebrew](https://brew.sh)
- 已安装 Node.js 18+（`brew install node`）
- 已安装 Claude Code（`npm install -g @anthropic-ai/claude-code`）

### 步骤

```bash
# 1. 将部署包复制到新 Mac（U盘、AirDrop、scp 均可）
#    文件: vpntunnel-deploy.tar.gz (21MB, 含所有离线依赖)

# 2. 解压
tar xzf vpntunnel-deploy.tar.gz -C /tmp/vpn-deploy

# 3. 一键部署
bash /tmp/vpn-deploy/setup-claude-vpn.sh

# 4. 生效
source ~/.zshrc

# 5. 启动 VPN
vpn start

# 6. 首次需要登录 Claude Max
claude-max
# 在 Claude 内执行 /login
```

### 部署包打包方法（在当前 Mac 上执行）

```bash
cd ~/Documents/vpntunnel
bash pack-deploy.sh
# 生成: ~/Documents/vpntunnel/vpntunnel-deploy.tar.gz
```

---

## 日常使用

### 启动

```bash
vpn start       # 启动 VPN + gost HTTP 代理
claude-max      # 以 Max 订阅模式启动 Claude Code
```

### 停止

```bash
vpn stop        # 停止 VPN + 清理所有代理
```

### 查看状态

```bash
vpn status      # 查看 VPN 运行状态和出口 IP
```

### 切换模式

```bash
claude-max       # Max 订阅模式（需要 VPN）
claude-compass   # Compass API 模式（公司 API，需要公司 VPN）
claude-opus      # Compass Opus 模式
```

---

## 文件清单

```
~/Documents/vpntunnel/
├── vpn.sh                      # VPN 管理脚本 (start/stop/status)
├── setup-claude-vpn.sh         # 一键部署脚本
├── pack-deploy.sh              # 打包脚本
├── DEPLOY-GUIDE.md             # 本文档
├── CLAUDE.md                   # AI 上下文文档
├── client/
│   ├── vpn-client              # Mac ARM64 客户端二进制
│   ├── vpn-client-amd64        # Mac Intel 客户端二进制
│   ├── config.json             # 客户端配置
│   ├── main.go                 # 客户端源码
│   └── test.sh                 # 测试脚本
└── server/
    ├── main.go                 # 服务端源码
    ├── config.json             # 服务端配置
    └── vpn-server-linux        # Linux 服务端二进制

~/.config/
└── node-proxy-bootstrap.js     # Node.js 代理注入脚本

~/.zshrc（追加内容）
├── vpn() 函数                  # VPN 管理 + gost 自动启停
└── claude-max 别名             # 带代理的 Claude Code 启动
```

---

## 故障排查

### 问题: claude-max 卡住无响应

```bash
# 1. 检查 VPN 是否运行
vpn status

# 2. 检查 SOCKS5 代理
nc -z 127.0.0.1 1080 && echo "OK" || echo "SOCKS5 端口未开"

# 3. 检查 gost HTTP 代理
nc -z 127.0.0.1 1081 && echo "OK" || echo "HTTP 代理未开"
# 如果没开: gost -L http://127.0.0.1:1081 -F socks5://127.0.0.1:1080 &

# 4. 测试代理连通性
curl --proxy http://127.0.0.1:1081 -s --max-time 10 https://api.anthropic.com
# 应返回 404 (正常，说明网络通了)

# 5. 测试 Node.js 代理
HTTPS_PROXY=http://127.0.0.1:1081 node -r ~/.config/node-proxy-bootstrap.js -e "
fetch('https://api.anthropic.com').then(r=>console.log('Status:',r.status)).catch(e=>console.log('ERR:',e.message))
"
# 应返回 Status: 404
```

### 问题: 403 Request not allowed

出口 IP 可能不对（流量没走 VPN）。

```bash
# 检查出口 IP
curl --proxy socks5h://127.0.0.1:1080 -s https://ipinfo.io
# 应显示 Singapore, IP: 43.119.41.128
```

### 问题: vpn stop 后浏览器无法上网

```bash
# 检查系统代理是否有残留
scutil --proxy | grep SOCKS

# 如果 SOCKSEnable: 1，手动清理:
networksetup -setsocksfirewallproxystate Wi-Fi off
```

---

## 技术细节

### node-proxy-bootstrap.js 原理

Claude Code 是 Node.js 应用，它的 HTTP 请求使用内置的 `undici` 引擎（`fetch` API）。
但 Node.js 的 `fetch` **不自动读取代理环境变量**。

解决方法：通过 `NODE_OPTIONS="-r bootstrap.js"` 在 Node.js 启动时注入一个脚本，
该脚本使用全局安装的 `undici` 包的 `EnvHttpProxyAgent` 替换默认的 HTTP dispatcher，
使得所有 `fetch` 请求自动走 `HTTPS_PROXY` 指定的代理。

### gost 的作用

Node.js 的 `undici` 只支持 **HTTP/HTTPS 代理**（`http://host:port`），
不支持 SOCKS5。而我们的 VPN 客户端只提供 SOCKS5 代理。

`gost` 在中间做协议转换：
- 监听 `127.0.0.1:1081`，接受 HTTP CONNECT 请求
- 转发到 `127.0.0.1:1080` 的 SOCKS5 代理

### 为什么不用 proxychains

macOS 有 SIP（System Integrity Protection），`proxychains` 通过 `DYLD_INSERT_LIBRARIES`
注入动态库来劫持网络调用，但 SIP 会阻止对系统签名二进制的注入。
实测 `proxychains4` 在 macOS 上对部分程序不生效（如 curl），流量会绕过代理。

---

## 服务端信息（参考）

| 项目 | 值 |
|------|------|
| 服务器 | 43.119.41.128（新加坡阿里云） |
| 域名 | bcz.banch.top |
| 入口 | wss://bcz.banch.top/api/v1/stream |
| Token | vpntunnel-secret-token-2026-secure |
| systemd 服务 | vpn-server |
| 服务端路径 | /opt/vpntunnel/ |

---

*最后更新: 2026-04-06*
