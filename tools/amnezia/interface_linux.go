// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"net/netip"
	"syscall"
	"time"
)

// Local SOCKS transport for a single VPN device. Binding every outgoing
// socket before connect also prevents fallback to WAN if the device vanishes.
func runDevice(listen, device, resolver string) error {
	switch device {
	case "zgzwg", "zgzovpn", "zgzl2tp", "zgzpptp", "zgzsstp", "zgzikev2":
	default:
		return fmt.Errorf("unknown VPN device")
	}
	if !localEndpoint(listen) || !localEndpoint(resolver) || resolver == listen {
		return fmt.Errorf("invalid listener")
	}
	// Resolve domain requests only through the isolated resolver, even
	// while the firewall is being reloaded.
	dns := &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
		var d net.Dialer
		return d.DialContext(ctx, network, resolver)
	}}
	dial := net.Dialer{Resolver: dns, Timeout: 12 * time.Second, Control: func(network, address string, c syscall.RawConn) error {
		var err error
		if e := c.Control(func(fd uintptr) {
			err = syscall.BindToDevice(int(fd), device)
			if err == nil {
				err = syscall.SetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_MARK, 255)
			}
		}); e != nil {
			return e
		}
		return err
	}}
	l, err := net.Listen("tcp4", listen)
	if err != nil {
		return err
	}
	defer l.Close()
	return serveDeviceListener(l, &dial)
}

func serveDeviceListener(l net.Listener, dial *net.Dialer) error {
	slots := make(chan struct{}, 256)
	for {
		c, e := l.Accept()
		if e != nil {
			return e
		}
		select {
		case slots <- struct{}{}:
		default:
			c.Close()
			continue
		}
		go func(client net.Conn) {
			defer func() { <-slots }()
			defer client.Close()
			serveDevice(client, dial)
		}(c)
	}
}

func serveDevice(c net.Conn, dial *net.Dialer) {
	c.SetDeadline(time.Now().Add(15 * time.Second))
	var h [4]byte
	if _, e := io.ReadFull(c, h[:2]); e != nil || h[0] != 5 {
		return
	}
	methods := make([]byte, h[1])
	if _, e := io.ReadFull(c, methods); e != nil {
		return
	}
	allowed := false
	for _, m := range methods {
		if m == 0 {
			allowed = true
		}
	}
	if !allowed {
		c.Write([]byte{5, 255})
		return
	}
	if _, e := c.Write([]byte{5, 0}); e != nil {
		return
	}
	if _, e := io.ReadFull(c, h[:]); e != nil || h[0] != 5 || h[2] != 0 {
		return
	}
	var host string
	switch h[3] {
	case 1:
		var addr [4]byte
		if _, e := io.ReadFull(c, addr[:]); e != nil {
			return
		}
		host = netip.AddrFrom4(addr).String()
	case 3:
		var n [1]byte
		if _, e := io.ReadFull(c, n[:]); e != nil || n[0] == 0 {
			return
		}
		b := make([]byte, n[0])
		if _, e := io.ReadFull(c, b); e != nil {
			return
		}
		host = string(b)
	default:
		return
	}
	var port uint16
	if binary.Read(c, binary.BigEndian, &port) != nil {
		return
	}
	reply := []byte{5, 0, 0, 1, 127, 0, 0, 1, 0, 0}
	if h[1] == 3 {
		deviceUDP(c, dial, reply)
		return
	}
	if h[1] != 1 || port == 0 {
		return
	}
	if _, e := netip.ParseAddr(host); e != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		ips, err := dial.Resolver.LookupNetIP(ctx, "ip4", host)
		cancel()
		if err != nil || len(ips) == 0 {
			return
		}
		host = ips[0].String()
	}
	out, err := dial.Dial("tcp4", net.JoinHostPort(host, fmt.Sprint(port)))
	if err != nil {
		reply[1] = 5
		c.Write(reply)
		return
	}
	defer out.Close()
	if _, err = c.Write(reply); err != nil {
		return
	}
	c.SetDeadline(time.Time{})
	go func() {
		io.Copy(out, c)
		out.(*net.TCPConn).CloseWrite()
	}()
	io.Copy(c, out)
}

// Limit aggregate UDP memory across all loopback clients on small routers.
var udpPeers = make(chan struct{}, 64)

func deviceUDP(control net.Conn, dial *net.Dialer, reply []byte) {
	local, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		return
	}
	defer local.Close()
	binary.BigEndian.PutUint16(reply[8:], uint16(local.LocalAddr().(*net.UDPAddr).Port))
	if _, err = control.Write(reply); err != nil {
		return
	}
	control.SetDeadline(time.Time{})
	go func() { io.Copy(io.Discard, control); local.Close() }()
	// Each association has its own source port and a bounded set of peers.
	peers := map[netip.AddrPort]net.Conn{}
	defer func() {
		for _, p := range peers {
			p.Close()
			<-udpPeers
		}
	}()
	var client netip.AddrPort
	buf := make([]byte, 65535)
	for {
		local.SetReadDeadline(time.Now().Add(2 * time.Minute))
		n, src, e := local.ReadFromUDPAddrPort(buf)
		if e != nil {
			return
		}
		if n < 10 || buf[0] != 0 || buf[1] != 0 || buf[2] != 0 || buf[3] != 1 || !src.Addr().IsLoopback() {
			continue
		}
		if !client.IsValid() {
			client = src
		}
		if src != client {
			continue
		}
		dst := netip.AddrPortFrom(netip.AddrFrom4([4]byte(buf[4:8])), binary.BigEndian.Uint16(buf[8:10]))
		p := peers[dst]
		if p == nil {
			if len(peers) >= 32 {
				continue
			}
			select {
			case udpPeers <- struct{}{}:
			default:
				continue
			}
			p, e = dial.Dial("udp4", dst.String())
			if e != nil {
				<-udpPeers
				continue
			}
			peers[dst] = p
			go func(remote net.Conn, header []byte, to netip.AddrPort) {
				data := make([]byte, 65535)
				copy(data, header)
				for {
					size, e := remote.Read(data[10:])
					if e != nil {
						return
					}
					if _, e = local.WriteToUDPAddrPort(data[:size+10], to); e != nil {
						return
					}
				}
			}(p, append([]byte(nil), buf[:10]...), client)
		}
		p.Write(buf[10:n])
	}
}
