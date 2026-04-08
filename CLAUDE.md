# CLAUDE.md — vpntunnel 项目

> 本文件用于 AI 辅助开发时的完整上下文恢复。
> 每次进入此项目的新会话，先读此文件，即可完整还原项目状态。

---

## 项目概述

自研 VPN 代理隧道服务，用于在中国大陆通过新加坡服务器访问境外网站（OpenAI API、Claude API 等）。

- **协议**：WebSocket over TLS（伪装成普通 HTTPS，走 443 端口）
- **语言**：Go 1.21
- **本地代理协议**：SOCKS5（监听 127.0.0.1:1080）

---

## 基础设施

| 角色 | 地址 | 说明 |
|------|------|------|
| 新加坡云服务器 | `43.119.41.128` | 阿里云，Ubuntu 22.04 |
| 服务端域名 | `bcz.banch.top` | 已有 Let's Encrypt 证书 |
| 本地代理端口 | `127.0.0.1:1080` | Mac 客户端 SOCKS5 |
| 服务端内部端口 | `:8443` | vpn-server 监听，nginx 转发 |
| 对外入口 | `wss://bcz.banch.top/api/v1/stream` | 走 443，nginx 反代到 8443 |

### 服务器已有服务（不要影响）

- **nginx**：443/80，有现成 HTTPS 证书
- **Streamlit 应用**：127.0.0.1:8501，域名 `bcz.banch.top` 的根路径 `/`
- **vpn-server**：127.0.0.1:8443，通过 nginx `/api/v1/stream` 路径反代

---

## 目录结构

```
~/Documents/vpntunnel/
├── vpn.sh                  # 管理脚本（start/stop/status/restart/log）
├── server/
│   ├── main.go             # 服务端源码
│   ├── go.mod
│   ├── go.sum
│   ├── config.json         # 服务端配置
│   ├── test_e2e.go         # 端到端测试（Mac 上运行）
│   ├── setup.sh            # 服务器初始化脚本（已运行过）
│   └── vpn-server-linux    # 已编译的 Linux 二进制（部署用）
└── client/
    ├── main.go             # 客户端源码
    ├── go.mod
    ├── go.sum
    ├── config.json         # 客户端配置
    ├── vpn-client          # 已编译的 Mac 二进制
    └── test.sh             # 客户端端到端测试脚本
```

---

## 核心协议设计

### 通信流程

```
[Mac 本地应用]
    │ SOCKS5 (127.0.0.1:1080)
    ▼
[vpn-client 进程]
    │ WebSocket（Header: X-Token: <token>）
    │ TLS 加密（bcz.banch.top 证书）
    ▼  443 端口
[nginx 反向代理]
    │ proxy_pass http://127.0.0.1:8443
    ▼
[vpn-server 进程]
    │ TCP
    ▼
[目标网站/API]
```

### 自定义协议格式（客户端 → 服务端，WebSocket 建立后）

```
[addrLen: 1字节] [addr: N字节（域名或IP字符串）] [port: 2字节大端]
```

服务端回复：
- `0x00` — 连接成功，开始双向转发
- `0xFF` — 连接目标失败

### 认证方式

HTTP Header：`X-Token: vpntunnel-secret-token-2026-secure`
在 WebSocket 握手阶段传入，nginx 通过 `proxy_set_header X-Token $http_x_token` 透传。

---

## 服务端（新加坡服务器）

### 关键文件

**`server/config.json`**
```json
{
  "listen":    ":8443",
  "cert_file": "",
  "key_file":  "",
  "token":     "vpntunnel-secret-token-2026-secure",
  "path":      "/api/v1/stream"
}
```
> `cert_file`/`key_file` 为空 → 使用明文 HTTP（TLS 由 nginx 负责）

### nginx 配置（追加到 `/etc/nginx/sites-enabled/banchengzhang`）

```nginx
# VPN Tunnel Proxy
location /api/v1/stream {
    proxy_pass http://127.0.0.1:8443;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Token $http_x_token;
    proxy_connect_timeout 30s;
    proxy_read_timeout 86400s;
    proxy_send_timeout 86400s;
    proxy_buffering off;
}
```

### systemd 服务

```
单元文件: /etc/systemd/system/vpn-server.service
WorkingDirectory: /opt/vpntunnel/
ExecStart: /opt/vpntunnel/vpn-server
开机自启: enabled
```

常用命令：
```bash
ssh root@43.119.41.128
systemctl status vpn-server
systemctl restart vpn-server
journalctl -u vpn-server -f        # 实时日志
```

### 重新部署服务端

```bash
# Mac 上交叉编译
cd ~/Documents/vpntunnel/server
GOOS=linux GOARCH=amd64 go build -o vpn-server-linux .

# 上传并重启
sshpass -p '<密码>' scp vpn-server-linux config.json root@43.119.41.128:/opt/vpntunnel/
sshpass -p '<密码>' ssh root@43.119.41.128 \
  'cd /opt/vpntunnel && mv vpn-server-linux vpn-server && chmod +x vpn-server && systemctl restart vpn-server'
```

---

## 客户端（Mac）

### 关键文件

**`client/config.json`**
```json
{
  "listen":     "127.0.0.1:1080",
  "server_url": "wss://bcz.banch.top/api/v1/stream",
  "token":      "vpntunnel-secret-token-2026-secure",
  "max_conns":  30
}
```
> `auto_proxy` 已移除 — 代理的开启/关闭由 vpn.sh 脚本统一管理
> `max_conns` — 并发连接数上限（防止压垮服务器）

### 重新编译

```bash
cd ~/Documents/vpntunnel/client
go build -o vpn-client .
```

---

## 日常使用

### `vpn.sh` 管理脚本（主要入口）

```bash
~/Documents/vpntunnel/vpn.sh start    # 启动 + 开系统代理
~/Documents/vpntunnel/vpn.sh stop     # 停止 + 彻底清理所有接口代理
~/Documents/vpntunnel/vpn.sh status   # 查看状态 + 出口IP
~/Documents/vpntunnel/vpn.sh restart  # 重启
~/Documents/vpntunnel/vpn.sh log      # 实时日志
```

### shell function（已写入 `~/.zshrc`）

```bash
vpn start     # 启动 + export ALL_PROXY（终端工具立即生效）
vpn stop      # 停止 + unset ALL_PROXY
vpn status    # 状态查看
vpn log       # 日志
```

`vpn start` 会自动执行：
```bash
export ALL_PROXY=socks5://127.0.0.1:1080
export HTTPS_PROXY=socks5://127.0.0.1:1080
export HTTP_PROXY=socks5://127.0.0.1:1080
```

### 代理覆盖范围

**终端工具（通过 ALL_PROXY 环境变量，可靠覆盖）：**

| 应用类型 | 走代理 | 方式 |
|---------|--------|------|
| Claude Code（CLI） | ✅ | `ALL_PROXY` 环境变量 |
| curl / wget | ✅ | `ALL_PROXY` 环境变量 |
| npm / pip / brew | ✅ | `ALL_PROXY` 环境变量 |
| git push/pull | ✅ | `ALL_PROXY` 环境变量 |

**浏览器（取决于是否有公司 VPN 运行）：**

| 场景 | 系统代理生效？ | 解决方案 |
|------|-------------|---------|
| 无公司 VPN | ✅ 自动 | Wi-Fi SOCKS5 代理生效 |
| 有公司 VPN（AnyConnect） | ❌ 不生效 | 安装 Chrome SwitchyOmega 扩展 |

> **重要：** 用户使用 Cisco AnyConnect 公司 VPN，utun 接口优先级高于 Wi-Fi，
> macOS 系统代理设置不会影响浏览器。需通过 SwitchyOmega 扩展单独配置。

---

## 已踩坑记录（重要！）

### 坑1：vpn stop 后浏览器无法上网（2026-04-06）

**根因：** `networksetup -setsocksfirewallproxy "Wi-Fi"` 设置代理后，macOS 的 configd
有时会将代理设置同步到 utun（公司VPN）接口。`vpn stop` 只清了 Wi-Fi 的代理，
utun 上残留 `SOCKSEnable:1 SOCKSProxy:127.0.0.1:1080`，浏览器读到后尝试连接
已关闭的 1080 端口，所有请求失败。

**修复：** vpn.sh 的 `proxy_off()` 增加了 scutil 底层清理和多接口清理。

**诊断命令：**
```bash
scutil --proxy                # 查看底层真实代理状态（不是 networksetup 的！）
route get default             # 查看默认路由走哪个接口
```

### 坑2：所有流量涌入导致服务器高负载

**根因：** 系统代理开启后，浏览器所有请求（几十个标签页）全部通过 VPN 服务器转发，
服务器内存不足（2GB, 89%占用）导致过载。

**修复：** 客户端增加 `max_conns: 30` 并发限制。

---

## 测试方法

### 服务端端到端测试（Mac 上运行）

```bash
cd ~/Documents/vpntunnel/server
go run test_e2e.go
# 预期：出口 IP = 43.119.41.128，All Tests PASSED
```

### 客户端完整测试

```bash
cd ~/Documents/vpntunnel/client
bash test.sh
# 预期：5/5 PASS，出口 IP = 43.119.41.128
```

### 快速验证（日常）

```bash
vpn start
curl --proxy socks5://127.0.0.1:1080 http://httpbin.org/ip
# 应显示: "origin": "43.119.41.128"

# 验证 OpenAI 可访问（401 = 正常，说明能到达 OpenAI 服务器）
curl --proxy socks5://127.0.0.1:1080 https://api.openai.com/v1/models
```

---

## 核心代码关键点（续写/修改时注意）

### wsStream（两端一致，必须完整实现）

```go
// WebSocket 是基于「消息帧」的，不是字节流。
// 必须手动包装成 io.ReadWriteCloser 才能与 io.Copy 配合使用。
// rbuf 保存当前帧的未读尾部，Read 下次调用先消费 rbuf。
type wsStream struct {
    conn *websocket.Conn
    rbuf []byte
    wmu  sync.Mutex   // Write 并发安全
}
```

> **常见错误**：直接用 `wsConn.UnderlyingConn()` — gorilla/websocket 没有此方法。

### SOCKS5 握手顺序

```
客户端 → [0x05, nMethods, methods...]
服务端 → [0x05, 0x00]               // 选择「无认证」
客户端 → [0x05, 0x01, 0x00, ATYP, addr, port]
服务端 → [0x05, 0x00, 0x00, 0x01, 0,0,0,0, 0,0]  // 成功
// 之后开始数据转发
```

### nginx 代理 WebSocket 注意事项

- 必须设置 `proxy_http_version 1.1`
- 必须设置 `Upgrade` 和 `Connection` header
- `proxy_read_timeout` 必须设大（86400s），不能设 0（0 不等于无限）
- `proxy_buffering off` 避免缓冲延迟

---

## 已知限制和未来改进方向

| 项目 | 当前状态 | 改进方向 |
|------|---------|---------|
| TLS | 由 nginx 负责 | 可直接在 vpn-server 加证书，绕过 nginx |
| 流量混淆 | 无 | 可加随机 padding，防流量特征分析 |
| UDP 支持 | 不支持 | 需要 UDP over TCP 封装 |
| 多服务器 | 单节点 | 可扩展为多节点负载均衡 |
| 认证 | 共享 Token | 可改为 per-user token 或证书认证 |
| 监控 | 日志文件 | 可加 Prometheus metrics |

---

## 安全提醒

- **服务器密码**已在对话中暴露过，需及时修改：`ssh root@43.119.41.128` → `passwd`
- Token `vpntunnel-secret-token-2026-secure` 需定期轮换
- nginx 的 `/api/v1/stream` 路径虽然隐蔽，但非加密路径本身，安全依赖 Token

---

*最后更新：2026-04-06，由 Claude Code 自动生成*

---

## 迁移到其他 Mac

分发包位于 `~/Documents/vpntunnel/vpntunnel-mac.tar.gz`（8.7MB），包含 arm64 和 amd64 两个架构。

```bash
# 在目标 Mac 上执行：
tar xzf vpntunnel-mac.tar.gz -C /tmp/vpn-install
bash /tmp/vpn-install/install.sh
source ~/.zshrc
vpn start
```

安装脚本会自动：检测 CPU 架构、复制二进制、写入配置、添加 shell function。

---

## 分流策略（2026-04-06 最终版）

采用**反转分流**：默认走代理，只有国内域名直连。

- 分流逻辑在 vpn-client 内部（不用 PAC 文件，macOS PAC 引擎不支持 SOCKS5）
- 系统代理设为直接 SOCKS 127.0.0.1:1080
- Chrome 通过 SOCKS 代理自动做远程 DNS（绕过 GFW DNS 污染）
- 终端工具使用 `socks5h://`（h = DNS 也通过代理解析）

### 为什么不用 PAC 文件

macOS 的 PAC 引擎只认 `SOCKS`（SOCKS4，本地 DNS），不认 `SOCKS5`。
在 GFW 环境下本地 DNS 被污染（如 google.com → 185.45.5.35 假 IP），
导致即使走了代理，连接的也是假 IP，请求被 reset。

### 已踩坑汇总

| 坑 | 根因 | 修复 |
|----|------|------|
| vpn stop 后浏览器挂 | utun 接口代理残留 | scutil 底层清理 |
| 全量代理连接打满 | 国内流量占满并发槽 | 反转分流：国内直连 |
| PAC SOCKS5 无效 | macOS PAC 不认 SOCKS5 | 分流移到 vpn-client 内部 |
| curl 走代理仍被墙 | socks5:// 本地 DNS 被污染 | 改用 socks5h:// 远程 DNS |
| 服务器高负载 | 其他程序 + 全量代理涌入 | 迁走其他程序 + 分流 + max_conns |
