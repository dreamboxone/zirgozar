// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"time"
)

func localEndpoint(s string) bool {
	a, err := netip.ParseAddrPort(s)
	return err == nil && a.Addr() == netip.MustParseAddr("127.0.0.1") && a.Port() >= 1024
}

// Supply the isolated dnsmasq with a loopback-only upstream. Each query
// gets its own stream so IDs cannot collide across clients.
func runDNS(listen, proxy, remote string) error {
	dst, err := netip.ParseAddrPort(remote)
	if err != nil || !dst.Addr().Is4() || dst.Port() == 0 || !localEndpoint(listen) || !localEndpoint(proxy) || proxy == listen {
		return errors.New("invalid DNS endpoints")
	}
	tcp, err := net.Listen("tcp4", listen)
	if err != nil {
		return err
	}
	defer tcp.Close()
	udp, err := net.ListenPacket("udp4", listen)
	if err != nil {
		return err
	}
	defer udp.Close()
	return serveDNS(tcp, udp, proxy, dst)
}

func serveDNS(tcp net.Listener, udp net.PacketConn, proxy string, dst netip.AddrPort) error {
	slots := make(chan struct{}, 64)
	go func() {
		defer tcp.Close()
		buf := make([]byte, 4097)
		for {
			n, from, err := udp.ReadFrom(buf)
			if err != nil {
				return
			}
			if n < 12 || n > 4096 {
				continue
			}
			select {
			case slots <- struct{}{}:
			default:
				continue
			}
			go func(q []byte, client net.Addr) {
				defer func() { <-slots }()
				if reply := dnsExchange(proxy, dst, q); reply != nil {
					if len(reply) > 512 {
						// Signal truncation and let dnsmasq retry over TCP.
						reply = append([]byte(nil), q...)
						reply[2] |= 0x82
					}
					udp.WriteTo(reply, client)
				}
			}(append([]byte(nil), buf[:n]...), from)
		}
	}()
	for {
		c, err := tcp.Accept()
		if err != nil {
			return err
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
			for {
				client.SetDeadline(time.Now().Add(12 * time.Second))
				q := dnsFrame(client)
				if q == nil {
					return
				}
				r := dnsExchange(proxy, dst, q)
				if r == nil || writeDNS(client, r) != nil {
					return
				}
			}
		}(c)
	}
}

func dnsFrame(r io.Reader) []byte {
	var header [2]byte
	if _, e := io.ReadFull(r, header[:]); e != nil {
		return nil
	}
	n := binary.BigEndian.Uint16(header[:])
	if n < 12 {
		return nil
	}
	b := make([]byte, n)
	if _, e := io.ReadFull(r, b); e != nil {
		return nil
	}
	return b
}
func writeDNS(w io.Writer, b []byte) error {
	_, err := w.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(b))), b...))
	return err
}
func dnsExchange(proxy string, dst netip.AddrPort, q []byte) []byte {
	if len(q) < 12 || q[2]&0x80 != 0 {
		return nil
	}
	c, err := net.DialTimeout("tcp4", proxy, 2*time.Second)
	if err != nil {
		return nil
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(7 * time.Second))
	if !socksConnect(c, dst) || writeDNS(c, q) != nil {
		return nil
	}
	r := dnsFrame(c)
	if len(r) < 12 || r[2]&0x80 == 0 || r[0] != q[0] || r[1] != q[1] {
		return nil
	}
	return r
}
func socksConnect(c net.Conn, dst netip.AddrPort) bool {
	var b [4]byte
	if _, e := c.Write([]byte{5, 1, 0}); e != nil {
		return false
	}
	if _, e := io.ReadFull(c, b[:2]); e != nil || b[0] != 5 || b[1] != 0 {
		return false
	}
	cmd := append([]byte{5, 1, 0, 1}, dst.Addr().AsSlice()...)
	if _, e := c.Write(binary.BigEndian.AppendUint16(cmd, dst.Port())); e != nil {
		return false
	}
	if _, e := io.ReadFull(c, b[:]); e != nil || b[0] != 5 || b[1] != 0 || b[2] != 0 {
		return false
	}
	var n int
	switch b[3] {
	case 1:
		n = 4
	case 4:
		n = 16
	case 3:
		if _, e := io.ReadFull(c, b[:1]); e != nil {
			return false
		}
		n = int(b[0])
	default:
		return false
	}
	_, e := io.CopyN(io.Discard, c, int64(n+2))
	return e == nil
}
