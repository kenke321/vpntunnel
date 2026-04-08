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
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

// ─── 配置 ─────────────────────────────────────────────────────────────────────

type Config struct {
	Listen   string `json:"listen"`    // ":8443" 或 ":443"
	CertFile string `json:"cert_file"` // 空则使用明文 HTTP（测试用）
	KeyFile  string `json:"key_file"`
	Token    string `json:"token"` // 共享密钥
	Path     string `json:"path"`  // WebSocket 隐藏路径
}

// ─── WebSocket → io.ReadWriteCloser ──────────────────────────────────────────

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

func (s *wsStream) Close() error {
	return s.conn.Close()
}

// ─── 协议：读取目标地址 ───────────────────────────────────────────────────────
// 格式: [addrLen(1)] [addr(N)] [port(2 大端)]

func readTarget(r io.Reader) (addr string, port uint16, err error) {
	lenBuf := make([]byte, 1)
	if _, err = io.ReadFull(r, lenBuf); err != nil {
		return
	}
	addrBuf := make([]byte, lenBuf[0])
	if _, err = io.ReadFull(r, addrBuf); err != nil {
		return
	}
	portBuf := make([]byte, 2)
	if _, err = io.ReadFull(r, portBuf); err != nil {
		return
	}
	addr = string(addrBuf)
	port = binary.BigEndian.Uint16(portBuf)
	return
}

// ─── 双向转发 ─────────────────────────────────────────────────────────────────

func relay(a io.ReadWriteCloser, b net.Conn) {
	done := make(chan struct{}, 2)
	go func() { io.Copy(b, a); done <- struct{}{} }()
	go func() { io.Copy(a, b); done <- struct{}{} }()
	<-done
}

// ─── WebSocket 处理 ───────────────────────────────────────────────────────────

var upgrader = websocket.Upgrader{
	CheckOrigin:      func(r *http.Request) bool { return true },
	HandshakeTimeout: 10 * time.Second,
}

func makeHandler(token string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		// Token 验证
		if r.Header.Get("X-Token") != token {
			http.Error(w, "forbidden", http.StatusForbidden)
			log.Printf("[DENY] %s bad token", r.RemoteAddr)
			return
		}

		wsConn, err := upgrader.Upgrade(w, r, nil)
		if err != nil {
			log.Printf("[ERROR] upgrade: %v", err)
			return
		}

		stream := &wsStream{conn: wsConn}
		defer stream.Close()

		// 读取目标地址
		addr, port, err := readTarget(stream)
		if err != nil {
			log.Printf("[ERROR] read target: %v", err)
			return
		}

		target := fmt.Sprintf("%s:%d", addr, port)
		log.Printf("[CONN] %s -> %s", r.RemoteAddr, target)

		// 连接目标
		targetConn, err := net.DialTimeout("tcp", target, 10*time.Second)
		if err != nil {
			stream.Write([]byte{0xFF})
			log.Printf("[FAIL] %s: %v", target, err)
			return
		}
		defer targetConn.Close()

		// 回复成功
		stream.Write([]byte{0x00})

		// 双向转发
		relay(stream, targetConn)
		log.Printf("[DONE] %s", target)
	}
}

// ─── 主入口 ───────────────────────────────────────────────────────────────────

func main() {
	data, err := os.ReadFile("config.json")
	if err != nil {
		log.Fatalf("read config: %v", err)
	}
	var cfg Config
	if err := json.Unmarshal(data, &cfg); err != nil {
		log.Fatalf("parse config: %v", err)
	}

	mux := http.NewServeMux()

	// 伪装页面
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		fmt.Fprintf(w, "<html><body><h1>403 Forbidden</h1></body></html>")
	})

	// 代理入口
	mux.HandleFunc(cfg.Path, makeHandler(cfg.Token))

	srv := &http.Server{
		Addr:    cfg.Listen,
		Handler: mux,
	}

	log.Printf("[START] listening on %s, path=%s", cfg.Listen, cfg.Path)

	if cfg.CertFile != "" && cfg.KeyFile != "" {
		log.Fatal(srv.ListenAndServeTLS(cfg.CertFile, cfg.KeyFile))
	} else {
		log.Printf("[WARN] No TLS cert configured, using plain HTTP")
		log.Fatal(srv.ListenAndServe())
	}
}
