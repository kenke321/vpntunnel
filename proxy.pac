// PAC (Proxy Auto-Config) 文件
// 只对需要翻墙的域名走 SOCKS5 代理，其他直连
function FindProxyForURL(url, host) {
    // ─── 始终直连的域名（国内网站、内网）───────────────────
    // 本地/内网
    if (isPlainHostName(host) ||
        host === "localhost" ||
        host === "127.0.0.1" ||
        isInNet(host, "10.0.0.0", "255.0.0.0") ||
        isInNet(host, "172.16.0.0", "255.240.0.0") ||
        isInNet(host, "192.168.0.0", "255.255.0.0")) {
        return "DIRECT";
    }

    // 国内常用域名 — 直连
    var directDomains = [
        ".cn",
        ".baidu.com",
        ".qq.com",
        ".weixin.qq.com",
        ".wechat.com",
        ".taobao.com",
        ".tmall.com",
        ".alipay.com",
        ".alibaba.com",
        ".aliyun.com",
        ".aliyuncs.com",
        ".jd.com",
        ".163.com",
        ".126.com",
        ".bilibili.com",
        ".zhihu.com",
        ".douyin.com",
        ".tiktok.com",
        ".weibo.com",
        ".csdn.net",
        ".gitee.com",
        ".douban.com",
        ".meituan.com",
        ".dianping.com",
        ".ctrip.com",
        ".xiaomi.com",
        ".huawei.com",
        ".bytedance.com",
        ".feishu.cn",
        ".dingtalk.com",
        ".wps.cn",
        ".wpscdn.cn",
        ".kingsoft.com",
        ".shopee.com",
        ".shopee.io",
        ".sea.com",
        ".garena.com",
        ".apple.com",
        ".icloud.com",
        ".microsoft.com",
        ".office.com",
        ".live.com",
        ".windows.com",
        ".bing.com",
        ".github.com",
        ".githubusercontent.com",
        ".npmjs.org",
        ".npmmirror.com",
        ".pypi.org"
    ];

    for (var i = 0; i < directDomains.length; i++) {
        if (dnsDomainIs(host, directDomains[i]) ||
            host === directDomains[i].substring(1)) {
            return "DIRECT";
        }
    }

    // ─── 必须走代理的域名（被墙网站）───────────────────────
    var proxyDomains = [
        // Google 全家桶
        ".google.com",
        ".google.com.hk",
        ".google.com.sg",
        ".googleapis.com",
        ".googleusercontent.com",
        ".googlevideo.com",
        ".youtube.com",
        ".ytimg.com",
        ".ggpht.com",
        ".gstatic.com",
        ".gmail.com",
        // AI 服务
        ".openai.com",
        ".anthropic.com",
        ".claude.ai",
        ".chatgpt.com",
        // 社交媒体
        ".twitter.com",
        ".x.com",
        ".facebook.com",
        ".instagram.com",
        ".whatsapp.com",
        ".telegram.org",
        ".t.me",
        ".reddit.com",
        ".discord.com",
        ".discord.gg",
        // 开发者工具
        ".stackoverflow.com",
        ".docker.com",
        ".docker.io",
        ".medium.com",
        ".notion.so",
        ".figma.com",
        ".vercel.com",
        ".netlify.com",
        ".heroku.com",
        // 新闻/媒体
        ".nytimes.com",
        ".wsj.com",
        ".bbc.com",
        ".cnn.com",
        ".wikipedia.org",
        ".wikimedia.org",
        // 其他
        ".dropbox.com",
        ".spotify.com",
        ".twitch.tv",
        ".amazonaws.com",
        ".cloudflare.com"
    ];

    for (var i = 0; i < proxyDomains.length; i++) {
        if (dnsDomainIs(host, proxyDomains[i]) ||
            host === proxyDomains[i].substring(1)) {
            return "SOCKS5 127.0.0.1:1080; DIRECT";
        }
    }

    // ─── 默认：直连（不走代理）─────────────────────────────
    return "DIRECT";
}
