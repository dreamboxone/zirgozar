// SPDX-License-Identifier: AGPL-3.0-or-later
package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"testing"
	"time"
)

func testDeadline(t *testing.T, conn net.Conn) {
	t.Helper()
	if err := conn.SetDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatal(err)
	}
}

func sendBytes(t *testing.T, conn net.Conn, data []byte) {
	t.Helper()
	if _, err := conn.Write(data); err != nil {
		t.Fatal(err)
	}
}

func requireBytes(t *testing.T, conn net.Conn, expected []byte) {
	t.Helper()
	data := make([]byte, len(expected))
	if _, err := io.ReadFull(conn, data); err != nil || !bytes.Equal(data, expected) {
		t.Fatalf("read %x, expected %x: %v", data, expected, err)
	}
}

func deviceClient(t *testing.T, dial *net.Dialer) net.Conn {
	t.Helper()
	client, server := net.Pipe()
	done := make(chan struct{})
	go func() {
		defer close(done)
		defer server.Close()
		serveDevice(server, dial)
	}()
	t.Cleanup(func() {
		client.Close()
		select {
		case <-done:
		case <-time.After(5 * time.Second):
			t.Error("device handler did not exit after closing the client")
		}
	})
	testDeadline(t, client)
	return client
}

func socksRequest(command byte, port uint16) []byte {
	return binary.BigEndian.AppendUint16([]byte{5, command, 0, 1, 127, 0, 0, 1}, port)
}

func TestDeviceTCPRelaysAndReportsDialFailure(t *testing.T) {
	tcp, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer tcp.Close()
	go func() {
		conn, err := tcp.Accept()
		if err == nil {
			defer conn.Close()
			_ = conn.SetDeadline(time.Now().Add(5 * time.Second))
			_, _ = io.Copy(conn, conn)
		}
	}()
	port := uint16(tcp.Addr().(*net.TCPAddr).Port)
	proxy, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- serveDeviceListener(proxy, &net.Dialer{Timeout: time.Second}) }()
	defer func() {
		proxy.Close()
		if err := <-done; !errors.Is(err, net.ErrClosed) {
			t.Errorf("unexpected SOCKS listener shutdown: %v", err)
		}
	}()
	client, err := net.DialTimeout("tcp4", proxy.Addr().String(), time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	testDeadline(t, client)
	sendBytes(t, client, []byte{5, 2, 2, 0})
	requireBytes(t, client, []byte{5, 0})
	sendBytes(t, client, socksRequest(1, port))
	requireBytes(t, client, socksRequest(0, 0))
	sendBytes(t, client, []byte("loopback TCP"))
	requireBytes(t, client, []byte("loopback TCP"))
	client.Close()

	blocked := deviceClient(t, &net.Dialer{Timeout: time.Second, LocalAddr: &net.UDPAddr{}})
	sendBytes(t, blocked, []byte{5, 1, 0})
	requireBytes(t, blocked, []byte{5, 0})
	sendBytes(t, blocked, socksRequest(1, port))
	requireBytes(t, blocked, socksRequest(5, 0))
}

func TestDeviceUDPAssociationRelaysMultiplePackets(t *testing.T) {
	echo, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer echo.Close()
	testDeadline(t, echo)
	go func() {
		message := make([]byte, 128)
		for {
			n, addr, err := echo.ReadFromUDP(message)
			if err != nil {
				return
			}
			_, _ = echo.WriteToUDP(message[:n], addr)
		}
	}()
	control := deviceClient(t, &net.Dialer{Timeout: time.Second})
	sendBytes(t, control, []byte{5, 1, 0})
	requireBytes(t, control, []byte{5, 0})
	sendBytes(t, control, socksRequest(3, 0))
	var reply [10]byte
	if _, err := io.ReadFull(control, reply[:]); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(reply[:8], socksRequest(0, 0)[:8]) {
		t.Fatalf("unexpected UDP association reply: %x", reply)
	}
	client, err := net.DialUDP("udp4", nil, &net.UDPAddr{
		IP: net.IPv4(127, 0, 0, 1), Port: int(binary.BigEndian.Uint16(reply[8:])),
	})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	testDeadline(t, client)
	sendBytes(t, client, []byte{0, 0, 0}) // A short request must be ignored.
	port := uint16(echo.LocalAddr().(*net.UDPAddr).Port)
	for _, payload := range []string{"first", "second"} {
		request := append(socksRequest(0, port), payload...)
		request[0] = 0 // The UDP header starts with two reserved bytes.
		sendBytes(t, client, request)
		requireBytes(t, client, request)
	}
}

func TestDeviceRejectsUnsupportedGreeting(t *testing.T) {
	client := deviceClient(t, &net.Dialer{})
	sendBytes(t, client, []byte{5, 1, 2})
	requireBytes(t, client, []byte{5, 255})
	if _, err := client.Read(make([]byte, 1)); err != io.EOF {
		t.Fatalf("unsupported greeting did not close the client: %v", err)
	}
}

func TestDeviceRejectsUnsupportedRequests(t *testing.T) {
	for _, tt := range []struct {
		name  string
		parts [][]byte
	}{
		{"reserved byte", [][]byte{{5, 1, 1, 1}}},
		{"unsupported address type", [][]byte{{5, 1, 0, 4}}},
		{"empty domain", [][]byte{{5, 1, 0, 3}, {0}}},
		{"unsupported command", [][]byte{socksRequest(2, 443)}},
		{"zero TCP port", [][]byte{socksRequest(1, 0)}},
	} {
		t.Run(tt.name, func(t *testing.T) {
			client := deviceClient(t, &net.Dialer{})
			sendBytes(t, client, []byte{5, 1, 0})
			requireBytes(t, client, []byte{5, 0})
			for _, part := range tt.parts {
				sendBytes(t, client, part)
			}
			if _, err := client.Read(make([]byte, 1)); err != io.EOF {
				t.Fatalf("unsupported request did not close the client: %v", err)
			}
		})
	}
}
