// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"bytes"
	"errors"
	"io"
	"net"
	"net/netip"
	"syscall"
	"testing"
	"time"
)

func TestForwarderScope(t *testing.T) {
	for _, endpoint := range []string{"0.0.0.0:1053", "192.0.2.1:1080", "127.0.0.1:53", "localhost:1053", "127.0.0.1:99999"} {
		if localEndpoint(endpoint) {
			t.Fatal(endpoint)
		}
	}
	if runDevice("127.0.0.1:1070", "eth0", "127.0.0.1:1054") == nil {
		t.Fatal("accepted WAN device")
	}
	if runDNS("127.0.0.1:1053", "127.0.0.1:1053", "1.1.1.1:53") == nil {
		t.Fatal("accepted resolver loop")
	}
}

func TestDNSProxy(t *testing.T) {
	for _, mismatch := range []bool{false, true} {
		proxy, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer proxy.Close()
		query := []byte{0x32, 0x44, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 'a', 0, 0, 1, 0, 1}
		done := make(chan bool, 1)
		go func() {
			c, e := proxy.Accept()
			if e != nil {
				done <- false
				return
			}
			defer c.Close()
			c.SetDeadline(time.Now().Add(2 * time.Second))
			buf := make([]byte, 10)
			if _, e = io.ReadFull(c, buf[:3]); e != nil || !bytes.Equal(buf[:3], []byte{5, 1, 0}) {
				done <- false
				return
			}
			c.Write([]byte{5, 0})
			if _, e = io.ReadFull(c, buf); e != nil || !bytes.Equal(buf, []byte{5, 1, 0, 1, 192, 0, 2, 1, 0, 53}) {
				done <- false
				return
			}
			c.Write([]byte{5, 0, 0, 1, 127, 0, 0, 1, 0, 1})
			msg := dnsFrame(c)
			if !bytes.Equal(query, msg) {
				done <- false
				return
			}
			msg[2] |= 128
			if mismatch {
				msg[0]++
			}
			done <- writeDNS(c, msg) == nil
		}()
		r := dnsExchange(proxy.Addr().String(), netip.MustParseAddrPort("192.0.2.1:53"), query)
		if !<-done || (r == nil) != mismatch {
			t.Fatal("unexpected DNS relay response")
		}
	}
}

func TestDNSRelayTCPAndUDPTruncation(t *testing.T) {
	listen := func() net.Listener {
		t.Helper()
		tcp, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { tcp.Close() })
		return tcp
	}
	tcp, upstream := listen(), listen()
	udp, err := net.ListenPacket("udp4", tcp.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer udp.Close()
	query := []byte{0x32, 0x44, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 'a', 0, 0, 1, 0, 1}
	response := append(append([]byte(nil), query...), make([]byte, 512)...)
	response[2] |= 0x80
	destination := netip.MustParseAddrPort("192.0.2.1:53")
	done := make(chan error, 1)
	go func() { done <- serveDNS(tcp, udp, upstream.Addr().String(), destination) }()
	defer func() {
		udp.Close()
		tcp.Close()
		select {
		case err := <-done:
			if !errors.Is(err, net.ErrClosed) {
				t.Errorf("unexpected relay shutdown: %v", err)
			}
		case <-time.After(5 * time.Second):
			t.Error("DNS relay did not stop")
		}
	}()
	proxyDone := make(chan bool, 1)
	go func() {
		for i := 0; i < 2; i++ {
			conn, err := upstream.Accept()
			if err != nil {
				proxyDone <- false
				return
			}
			ok := func() bool {
				defer conn.Close()
				_ = conn.SetDeadline(time.Now().Add(5 * time.Second))
				var greeting [3]byte
				var request [10]byte
				if _, err := io.ReadFull(conn, greeting[:]); err != nil || greeting != [3]byte{5, 1, 0} {
					return false
				}
				if _, err := conn.Write([]byte{5, 0}); err != nil {
					return false
				}
				if _, err := io.ReadFull(conn, request[:]); err != nil || request != [10]byte{5, 1, 0, 1, 192, 0, 2, 1, 0, 53} {
					return false
				}
				if _, err := conn.Write(socksRequest(0, 0)); err != nil || !bytes.Equal(dnsFrame(conn), query) {
					return false
				}
				return writeDNS(conn, response) == nil
			}()
			if !ok {
				proxyDone <- false
				return
			}
		}
		proxyDone <- true
	}()
	connect := func(network string) net.Conn {
		t.Helper()
		client, err := net.DialTimeout(network, tcp.Addr().String(), time.Second)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { client.Close() })
		testDeadline(t, client)
		return client
	}
	datagrams := connect("udp4")
	sendBytes(t, datagrams, []byte{0})
	sendBytes(t, datagrams, query)
	truncated := append([]byte(nil), query...)
	truncated[2] |= 0x82
	requireBytes(t, datagrams, truncated)

	stream := connect("tcp4")
	if err := writeDNS(stream, query); err != nil {
		t.Fatal(err)
	}
	if actual := dnsFrame(stream); !bytes.Equal(actual, response) {
		t.Fatalf("TCP DNS response length = %d, want %d", len(actual), len(response))
	}
	if !<-proxyDone {
		t.Fatal("proxy did not receive both requests")
	}
}

func TestSOCKSConnectReplyAddressTypes(t *testing.T) {
	destination := netip.MustParseAddrPort("192.0.2.1:53")
	for _, tt := range []struct {
		name string
		addr []byte
		ok   bool
	}{
		{"IPv6", append([]byte{4}, make([]byte, 18)...), true},
		{"domain", []byte{3, 1, 'a', 0, 0}, true},
		{"truncated domain length", []byte{3}, false},
		{"unknown address type", []byte{9}, false},
		{"truncated IPv4", []byte{1, 127, 0}, false},
	} {
		t.Run(tt.name, func(t *testing.T) {
			client, server := net.Pipe()
			defer client.Close()
			testDeadline(t, client)
			testDeadline(t, server)
			done := make(chan error, 1)
			go func() {
				defer server.Close()
				var greeting [3]byte
				var request [10]byte
				if _, err := io.ReadFull(server, greeting[:]); err != nil {
					done <- err
					return
				}
				if _, err := server.Write([]byte{5, 0}); err != nil {
					done <- err
					return
				}
				if _, err := io.ReadFull(server, request[:]); err != nil {
					done <- err
					return
				}
				_, err := server.Write(append([]byte{5, 0, 0}, tt.addr...))
				done <- err
			}()
			if ok := socksConnect(client, destination); ok != tt.ok {
				t.Errorf("socksConnect = %v, want %v", ok, tt.ok)
			}
			if err := <-done; err != nil {
				t.Fatal(err)
			}
		})
	}
}

func TestForwardersReportBusyTCPListener(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	address := listener.Addr().String()
	for name, run := range map[string]func() error{
		"SOCKS": func() error { return runDevice(address, "zgzwg", "127.0.0.1:5353") },
		"DNS":   func() error { return runDNS(address, "127.0.0.1:5353", "192.0.2.1:53") },
	} {
		if err := run(); !errors.Is(err, syscall.EADDRINUSE) {
			t.Errorf("%s busy listener error = %v, want address in use", name, err)
		}
	}
}

func TestDNSRejectsBusyUDPListener(t *testing.T) {
	udp, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer udp.Close()
	address := udp.LocalAddr().String()
	// Ensure the TCP port can be opened before testing the UDP error.
	tcp, err := net.Listen("tcp4", address)
	if err != nil {
		t.Skipf("fixture TCP port already occupied: %v", err)
	}
	tcp.Close()
	if err := runDNS(address, "127.0.0.1:5353", "192.0.2.1:53"); !errors.Is(err, syscall.EADDRINUSE) {
		t.Fatalf("busy UDP listener error = %v", err)
	}
	tcp, err = net.Listen("tcp4", address)
	if err != nil {
		t.Fatalf("TCP listener leaked after UDP failure: %v", err)
	}
	tcp.Close()
}

func TestDNSMalformedFrames(t *testing.T) {
	for _, raw := range [][]byte{nil, {0}, {0, 11}, {0, 12, 1}} {
		if got := dnsFrame(bytes.NewReader(raw)); got != nil {
			t.Fatalf("accepted malformed DNS frame: %x", raw)
		}
	}
	dst := netip.MustParseAddrPort("192.0.2.1:53")
	for _, raw := range [][]byte{nil, {0, 0, 128, 0, 0, 0, 0, 0, 0, 0, 0, 0}} {
		if got := dnsExchange("127.0.0.1:0", dst, raw); got != nil {
			t.Fatal("invalid DNS query was accepted")
		}
	}
	if err := runDevice("0.0.0.0:1070", "zgzwg", "127.0.0.1:5353"); err == nil {
		t.Fatal("accepted non-loopback listener")
	}
}

func TestSOCKSRejectsIncompleteHandshake(t *testing.T) {
	dst := netip.MustParseAddrPort("192.0.2.1:53")
	for _, response := range [][]byte{nil, {5, 255}, {4, 0}, {5, 0, 5, 1, 0, 1}, {5, 0, 5, 0, 1, 1}} {
		client, server := net.Pipe()
		testDeadline(t, client)
		testDeadline(t, server)
		done := make(chan struct{})
		go func() {
			defer close(done)
			defer server.Close()
			var greeting [3]byte
			if _, err := io.ReadFull(server, greeting[:]); err != nil || len(response) < 2 {
				return
			}
			if _, err := server.Write(response[:2]); err != nil || len(response) == 2 {
				return
			}
			var request [10]byte
			if _, err := io.ReadFull(server, request[:]); err != nil {
				return
			}
			_, _ = server.Write(response[2:])
		}()
		if socksConnect(client, dst) {
			t.Error("accepted incomplete or rejected SOCKS handshake")
		}
		client.Close()
		<-done
	}
	closed, peer := net.Pipe()
	peer.Close()
	defer closed.Close()
	if socksConnect(closed, dst) {
		t.Fatal("accepted closed SOCKS stream")
	}
}
