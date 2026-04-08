package main

import (
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/gorilla/websocket"
)

// ─── 配置 ─────────────────────────────────────────────────────────────────────

type Config struct {
	Listen    string `json:"listen"`
	ServerURL string `json:"server_url"`
	Token     string `json:"token"`
	MaxConns  int    `json:"max_conns"`
}

var cfg Config

// ─── 分流规则：反转逻辑 ──────────────────────────────────────────────────────
// 默认走代理（保证所有被墙网站可达）
// 只有明确的国内域名才直连（避免绕道新加坡浪费延迟）

var directDomains = []string{
	// 顶级域名
	"cn", "中国", "公司", "网络",

	// 搜索/门户
	"baidu.com", "sogou.com", "so.com", "soso.com",
	"sina.com", "sina.com.cn", "sohu.com",
	"163.com", "126.com", "yeah.net",
	"ifeng.com", "people.com.cn",

	// 社交/通讯
	"qq.com", "weixin.qq.com", "wechat.com", "wx.qq.com",
	"weibo.com", "weibo.cn",
	"zhihu.com", "douban.com", "xiaohongshu.com",
	"toutiao.com", "snssdk.com", "bytedance.com", "bytecdn.cn",
	"douyin.com", "douyinvod.com", "amemv.com",
	"kuaishou.com", "gifshow.com",
	"bilibili.com", "bilivideo.com", "biliapi.com", "hdslb.com",

	// 电商
	"taobao.com", "tmall.com", "alicdn.com",
	"alipay.com", "alipayobjects.com",
	"jd.com", "jd.hk", "360buyimg.com",
	"pinduoduo.com", "yangkeduo.com",
	"meituan.com", "dianping.com", "dpfile.com",
	"ele.me", "elemecdn.com",
	"suning.com", "vip.com",

	// 云/企业
	"alibaba.com", "alibabacloud.com",
	"aliyun.com", "aliyuncs.com", "alikunlun.com",
	"tencentcloud.com", "myqcloud.com", "tencent.com", "tencent-cloud.net",
	"huaweicloud.com", "huawei.com", "vmall.com",
	"baidubce.com", "bcebos.com",
	"qiniu.com", "qiniucdn.com", "qiniudn.com",
	"ucloud.cn",
	"volcengine.com", "volces.com",

	// 办公/协作
	"feishu.cn", "feishu.net", "larksuite.com",
	"dingtalk.com", "aliwork.com",
	"wps.cn", "wps.com", "wpscdn.cn", "kdocs.cn", "kingsoft.com",
	"youdao.com",
	"mubu.com", "shimo.im", "yuque.com",

	// 开发
	"gitee.com", "coding.net", "csdn.net",
	"cnblogs.com", "jianshu.com", "segmentfault.com", "oschina.net",
	"npmmirror.com", "cnpmjs.org",
	"bootcdn.cn", "staticfile.org",
	"v2ex.com",

	// 游戏/娱乐
	"iqiyi.com", "qiyi.com",
	"youku.com", "tudou.com", "soku.com",
	"music.163.com", "kugou.com", "kuwo.cn", "qtfm.cn",
	"4399.com", "7k7k.com",
	"netease.com", "nie.163.com", "battlenet.com.cn",
	"mihoyo.com", "hoyoverse.com",

	// 出行/生活
	"ctrip.com", "qunar.com", "fliggy.com", "ly.com",
	"didi.com", "xiaomi.com", "mi.com",
	"58.com", "ganji.com", "lianjia.com", "ke.com",

	// 金融
	"eastmoney.com", "xueqiu.com", "futu.com", "longbridgeapp.com",
	"lufax.com", "ant.com",

	// 工作相关
	"shopee.com", "shopee.io", "shopee.co.id", "shopee.sg",
	"sea.com", "seagroup.com", "garena.com",

	// CDN/基础设施（国内）
	"cdn20.com", "alicdn.com", "myqcloud.com",
	"bdstatic.com", "bdimg.com", "baidustatic.com",
	"gtimg.com", "idqqimg.com", "qpic.cn",
	"sinaimg.cn", "sinajs.cn",
	"sohucs.com", "itc.cn",
	"ksyun.com", "kssws.ks-cdn.com",
	"clouddn.com",
	"mmstat.com", "tbcdn.cn", "alikunlun.net",
	"alyasset.com", "alidns.com",
	"tanx.com", "mmstat.com",

	// 政府/教育
	"gov.cn", "edu.cn", "mil.cn", "ac.cn", "org.cn",
}

// 中国大陆 IP 段（简化版，覆盖主要段）
var directCIDRs = []string{
	"10.0.0.0/8",
	"127.0.0.0/8",
	"172.16.0.0/12",
	"192.168.0.0/16",
	"100.64.0.0/10", // CGNAT
}

var parsedCIDRs []*net.IPNet

func init() {
	for _, cidr := range directCIDRs {
		_, ipnet, err := net.ParseCIDR(cidr)
		if err == nil {
			parsedCIDRs = append(parsedCIDRs, ipnet)
		}
	}
}

func shouldProxy(host string) bool {
	// 去掉端口
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	host = strings.ToLower(host)

	// 内网 IP → 直连
	if ip := net.ParseIP(host); ip != nil {
		for _, cidr := range parsedCIDRs {
			if cidr.Contains(ip) {
				return false
			}
		}
		// 公网 IP → 走代理（可能是被墙的 CDN）
		return true
	}

	// 匹配国内域名 → 直连
	for _, d := range directDomains {
		if host == d || strings.HasSuffix(host, "."+d) {
			return false
		}
	}

	// 默认走代理（保证所有未知/被墙域名都能访问）
	return true
}

// ─── 并发控制 ─────────────────────────────────────────────────────────────────

var activeConns int64

type connLimiter struct {
	sem chan struct{}
}

func newConnLimiter(max int) *connLimiter {
	if max <= 0 {
		max = 100
	}
	return &connLimiter{sem: make(chan struct{}, max)}
}

func (l *connLimiter) acquire() bool {
	select {
	case l.sem <- struct{}{}:
		atomic.AddInt64(&activeConns, 1)
		return true
	default:
		return false
	}
}

func (l *connLimiter) release() {
	<-l.sem
	atomic.AddInt64(&activeConns, -1)
}

// ─── WebSocket 流 ─────────────────────────────────────────────────────────────

type wsStream struct {
	conn *websocket.Conn
	rbuf []byte
	wmu  sync.Mutex
}

func (s *wsStream) Read(p []byte) (int, error) {
	if len(s.rbuf) > 0 {
		n := copy(p, s.rbuf)
		s.rbuf = s.rbuf[n:]
		return n, nil
	}
	_, msg, err := s.conn.ReadMessage()
	if err != nil {
		return 0, err
	}
	n := copy(p, msg)
	if n < len(msg) {
		s.rbuf = msg[n:]
	}
	return n, nil
}

func (s *wsStream) Write(p []byte) (int, error) {
	s.wmu.Lock()
	defer s.wmu.Unlock()
	if err := s.conn.WriteMessage(websocket.BinaryMessage, p); err != nil {
		return 0, err
	}
	return len(p), nil
}

func (s *wsStream) Close() error { return s.conn.Close() }

// ─── 协议 ─────────────────────────────────────────────────────────────────────

func writeTarget(w io.Writer, addr string, port uint16) error {
	buf := make([]byte, 1+len(addr)+2)
	buf[0] = byte(len(addr))
	copy(buf[1:], addr)
	binary.BigEndian.PutUint16(buf[1+len(addr):], port)
	_, err := w.Write(buf)
	return err
}

// ─── 直连隧道（国内网站）─────────────────────────────────────────────────────

func tunnelDirect(localConn net.Conn, targetAddr string, targetPort uint16) {
	defer localConn.Close()

	target := fmt.Sprintf("%s:%d", targetAddr, targetPort)
	targetConn, err := net.DialTimeout("tcp", target, 10*time.Second)
	if err != nil {
		log.Printf("[DIRECT-FAIL] %s: %v", target, err)
		return
	}
	defer targetConn.Close()

	log.Printf("[DIRECT] %s", target)

	done := make(chan struct{}, 2)
	go func() { io.Copy(targetConn, localConn); done <- struct{}{} }()
	go func() { io.Copy(localConn, targetConn); done <- struct{}{} }()
	<-done
}

// ─── 代理隧道（被墙网站）─────────────────────────────────────────────────────

var wsDialer = &websocket.Dialer{
	HandshakeTimeout: 15 * time.Second,
}

func tunnelProxy(localConn net.Conn, targetAddr string, targetPort uint16) {
	defer localConn.Close()

	var wsConn *websocket.Conn
	var err error
	for i := 0; i < 3; i++ {
		wsConn, _, err = wsDialer.Dial(cfg.ServerURL, http.Header{"X-Token": {cfg.Token}})
		if err == nil {
			break
		}
		log.Printf("[RETRY %d] connect server: %v", i+1, err)
		time.Sleep(time.Duration(i+1) * time.Second)
	}
	if err != nil {
		log.Printf("[PROXY-FAIL] %s:%d server unreachable: %v", targetAddr, targetPort, err)
		return
	}

	stream := &wsStream{conn: wsConn}
	defer stream.Close()

	if err := writeTarget(stream, targetAddr, targetPort); err != nil {
		log.Printf("[PROXY-FAIL] write target: %v", err)
		return
	}

	resp := make([]byte, 1)
	if _, err := io.ReadFull(stream, resp); err != nil {
		log.Printf("[PROXY-FAIL] read resp: %v", err)
		return
	}
	if resp[0] != 0x00 {
		log.Printf("[PROXY-FAIL] server refused %s:%d", targetAddr, targetPort)
		return
	}

	log.Printf("[PROXY] %s:%d (active=%d)", targetAddr, targetPort, atomic.LoadInt64(&activeConns))

	done := make(chan struct{}, 2)
	go func() { io.Copy(stream, localConn); done <- struct{}{} }()
	go func() { io.Copy(localConn, stream); done <- struct{}{} }()
	<-done
}

// ─── SOCKS5 ───────────────────────────────────────────────────────────────────

func handleSOCKS5(conn net.Conn) {
	defer func() {
		if r := recover(); r != nil {
			log.Printf("[PANIC] %v", r)
			conn.Close()
		}
	}()

	conn.SetDeadline(time.Now().Add(30 * time.Second))

	header := make([]byte, 2)
	if _, err := io.ReadFull(conn, header); err != nil {
		return
	}
	if header[0] != 0x05 {
		conn.Close()
		return
	}
	methods := make([]byte, header[1])
	io.ReadFull(conn, methods)
	conn.Write([]byte{0x05, 0x00})

	req := make([]byte, 4)
	if _, err := io.ReadFull(conn, req); err != nil {
		return
	}
	if req[1] != 0x01 {
		conn.Write([]byte{0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		conn.Close()
		return
	}

	var targetAddr string
	switch req[3] {
	case 0x01:
		ip := make([]byte, 4)
		io.ReadFull(conn, ip)
		targetAddr = net.IP(ip).String()
	case 0x03:
		lenBuf := make([]byte, 1)
		io.ReadFull(conn, lenBuf)
		domain := make([]byte, lenBuf[0])
		io.ReadFull(conn, domain)
		targetAddr = string(domain)
	case 0x04:
		ip := make([]byte, 16)
		io.ReadFull(conn, ip)
		targetAddr = "[" + net.IP(ip).String() + "]"
	default:
		conn.Close()
		return
	}

	portBuf := make([]byte, 2)
	io.ReadFull(conn, portBuf)
	targetPort := binary.BigEndian.Uint16(portBuf)

	conn.Write([]byte{0x05, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00})
	conn.SetDeadline(time.Time{})

	// ── 分流决策 ──
	if shouldProxy(targetAddr) {
		tunnelProxy(conn, targetAddr, targetPort)
	} else {
		tunnelDirect(conn, targetAddr, targetPort)
	}
}

// ─── 主入口 ───────────────────────────────────────────────────────────────────

func main() {
	configPath := "config.json"
	if len(os.Args) > 1 {
		configPath = os.Args[1]
	}
	data, err := os.ReadFile(configPath)
	if err != nil {
		log.Fatalf("read config: %v", err)
	}
	if err := json.Unmarshal(data, &cfg); err != nil {
		log.Fatalf("parse config: %v", err)
	}

	limiter := newConnLimiter(cfg.MaxConns)

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	go func() {
		<-sigCh
		fmt.Println()
		log.Println("[EXIT] Goodbye")
		os.Exit(0)
	}()

	ln, err := net.Listen("tcp", cfg.Listen)
	if err != nil {
		log.Fatalf("listen %s: %v", cfg.Listen, err)
	}

	log.Printf("[START] SOCKS5 on %s -> %s (max=%d, split-routing)", cfg.Listen, cfg.ServerURL, cfg.MaxConns)
	log.Printf("[INFO]  %d direct domains, others go proxy", len(directDomains))

	for {
		conn, err := ln.Accept()
		if err != nil {
			log.Printf("[ERROR] accept: %v", err)
			continue
		}
		if !limiter.acquire() {
			log.Printf("[LIMIT] rejecting")
			conn.Close()
			continue
		}
		go func() {
			defer limiter.release()
			handleSOCKS5(conn)
		}()
	}
}
