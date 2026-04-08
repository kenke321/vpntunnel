# VPN Tunnel

A lightweight VPN proxy tunnel service built with Go, using WebSocket over TLS for secure communication.

## Features

- **Protocol**: WebSocket over TLS (disguised as regular HTTPS traffic on port 443)
- **Local Proxy**: SOCKS5 proxy (listening on 127.0.0.1:1080)
- **Language**: Go 1.21
- **Architecture**: Client-Server with reverse proxy support

## Architecture

```
[Local Applications]
    │ SOCKS5 (127.0.0.1:1080)
    ▼
[vpn-client]
    │ WebSocket over TLS
    ▼  Port 443
[nginx Reverse Proxy]
    │ proxy_pass
    ▼
[vpn-server]
    │ TCP
    ▼
[Target Websites/APIs]
```

## Project Structure

```
vpntunnel/
├── vpn.sh              # Management script (start/stop/status/restart/log)
├── server/
│   ├── main.go         # Server source code
│   ├── go.mod
│   └── config.json     # Server configuration (template)
└── client/
    ├── main.go         # Client source code
    ├── go.mod
    └── config.json     # Client configuration (template)
```

## Quick Start

### Server Setup

1. Build the server:
```bash
cd server
go build -o vpn-server .
```

2. Configure `server/config.json`:
```json
{
  "listen": ":8443",
  "cert_file": "",
  "key_file": "",
  "token": "your-secret-token-here",
  "path": "/api/v1/stream"
}
```

3. Run the server:
```bash
./vpn-server
```

### Client Setup

1. Build the client:
```bash
cd client
go build -o vpn-client .
```

2. Configure `client/config.json`:
```json
{
  "listen": "127.0.0.1:1080",
  "server_url": "wss://your-server.com/api/v1/stream",
  "token": "your-secret-token-here",
  "max_conns": 30
}
```

3. Run the client:
```bash
./vpn-client
```

### Using the Management Script (macOS)

```bash
./vpn.sh start    # Start client + enable system proxy
./vpn.sh stop     # Stop client + disable system proxy
./vpn.sh status   # Check status + show exit IP
./vpn.sh restart  # Restart client
./vpn.sh log      # View real-time logs
```

## Configuration

### Server Configuration

- `listen`: Server listening address (e.g., ":8443")
- `cert_file`: TLS certificate file path (leave empty if using nginx)
- `key_file`: TLS key file path (leave empty if using nginx)
- `token`: Authentication token
- `path`: WebSocket endpoint path

### Client Configuration

- `listen`: Local SOCKS5 proxy address
- `server_url`: Server WebSocket URL
- `token`: Authentication token (must match server)
- `max_conns`: Maximum concurrent connections

## Testing

Test the connection:
```bash
curl --proxy socks5://127.0.0.1:1080 http://httpbin.org/ip
```

## Security Notes

- Use strong authentication tokens
- Deploy behind TLS (HTTPS)
- Regularly rotate credentials
- Monitor server logs for suspicious activity

## License

MIT

## Documentation

See [CLAUDE.md](./CLAUDE.md) for detailed project documentation (in Chinese).
