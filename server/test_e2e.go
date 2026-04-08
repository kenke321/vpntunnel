package main

import (
	"encoding/binary"
	"fmt"
	"io"
	"net/http"
	"sync"

	"github.com/gorilla/websocket"
)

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

func writeTarget(w io.Writer, addr string, port uint16) error {
	buf := make([]byte, 1+len(addr)+2)
	buf[0] = byte(len(addr))
	copy(buf[1:], addr)
	binary.BigEndian.PutUint16(buf[1+len(addr):], port)
	_, err := w.Write(buf)
	return err
}

func main() {
	serverURL := "wss://bcz.banch.top/api/v1/stream"
	token := "vpntunnel-secret-token-2026-secure"

	fmt.Println("=== VPN Server End-to-End Test ===")
	fmt.Printf("Server: %s\n\n", serverURL)

	d := websocket.Dialer{}

	// Test 1: 错误 Token 被拒绝
	fmt.Print("Test 1: Wrong token should be rejected... ")
	_, _, err := d.Dial(serverURL, http.Header{"X-Token": {"bad-token"}})
	if err != nil {
		fmt.Printf("PASS (rejected)\n")
	} else {
		fmt.Println("FAIL (should have been rejected!)")
		return
	}

	// Test 2: 正确 Token 能连接并代理 HTTP 请求
	fmt.Print("Test 2: Proxy HTTP request to httpbin.org... ")
	headers := http.Header{"X-Token": {token}}
	wsConn, _, err := d.Dial(serverURL, headers)
	if err != nil {
		fmt.Printf("FAIL connect: %v\n", err)
		return
	}
	stream := &wsStream{conn: wsConn}
	defer stream.Close()

	// 发送目标地址
	if err := writeTarget(stream, "httpbin.org", 80); err != nil {
		fmt.Printf("FAIL write target: %v\n", err)
		return
	}

	// 等待服务端响应
	resp := make([]byte, 1)
	if _, err := io.ReadFull(stream, resp); err != nil {
		fmt.Printf("FAIL read resp: %v\n", err)
		return
	}
	if resp[0] != 0x00 {
		fmt.Printf("FAIL server refused (0x%02x)\n", resp[0])
		return
	}

	// 发送 HTTP 请求
	httpReq := "GET /ip HTTP/1.1\r\nHost: httpbin.org\r\nConnection: close\r\n\r\n"
	stream.Write([]byte(httpReq))

	// 读取响应
	body, _ := io.ReadAll(stream)
	if len(body) > 0 {
		fmt.Println("PASS")
		fmt.Println("\n--- Response from httpbin.org/ip (via VPN server in Singapore) ---")
		// 只打印 body 部分
		bodyStr := string(body)
		fmt.Println(bodyStr)
	} else {
		fmt.Println("FAIL (no response from target)")
		return
	}

	fmt.Println("=== All Tests PASSED ===")
}
