// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"bytes"
	"context"
	"crypto/x509"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strconv"
	"strings"
	"syscall"
	"testing"
)

func TestDirectDoHMarkedSocket(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	conn, err := markedDoHDialer().DialContext(context.Background(), "tcp4", listener.Addr().String())
	if errors.Is(err, syscall.EPERM) || errors.Is(err, syscall.EACCES) {
		t.Skip("socket marking requires network capability")
	}
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	raw, err := conn.(*net.TCPConn).SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	var mark int
	var markErr error
	if err := raw.Control(func(fd uintptr) {
		mark, markErr = syscall.GetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_MARK)
	}); err != nil {
		t.Fatal(err)
	}
	if markErr != nil || mark != 255 {
		t.Fatalf("socket mark = %d, error = %v", mark, markErr)
	}
}

func TestDirectDoHPinnedAuthenticatedExchange(t *testing.T) {
	query := bytes.Repeat([]byte{1}, 12)
	answer := bytes.Repeat([]byte{2}, 12)
	for _, mode := range []string{"success", "wrong-name", "untrusted", "redirect", "bad-status", "bad-type", "oversize", "short"} {
		t.Run(mode, func(t *testing.T) {
			server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				data, err := io.ReadAll(r.Body)
				if err != nil || !bytes.Equal(data, query) || r.Method != http.MethodPost || r.URL.Path != "/dns-query" ||
					r.Header.Get("Accept") != "application/dns-message" || r.Header.Get("Content-Type") != "application/dns-message" {
					t.Error("unexpected DNS request")
				}
				w.Header().Set("Content-Type", "application/dns-message")
				switch mode {
				case "redirect":
					http.Redirect(w, r, "https://other.example/dns-query", http.StatusTemporaryRedirect)
				case "bad-status":
					w.WriteHeader(http.StatusBadGateway)
				case "bad-type":
					w.Header().Set("Content-Type", "text/plain")
					w.Write(answer)
				case "oversize":
					w.Write(make([]byte, maxDoHMessage+1))
				case "short":
					w.Write([]byte{1})
				default:
					w.Write(answer)
				}
			}))
			defer server.Close()
			roots := x509.NewCertPool()
			if mode != "untrusted" {
				roots.AddCert(server.Certificate())
			}
			name := server.Certificate().DNSNames[0]
			if mode == "wrong-name" {
				name = "wrong.invalid"
			}
			pinned := netip.MustParseAddr("192.0.2.53")
			calls := 0
			dial := func(ctx context.Context, network, addr string) (net.Conn, error) {
				calls++
				if addr != "192.0.2.53:443" {
					t.Errorf("non-pinned dial: %s", addr)
				}
				var d net.Dialer
				return d.DialContext(ctx, network, server.Listener.Addr().String())
			}
			got, err := exchangeDirectDoH(context.Background(), pinned, name, query, dial, roots)
			if mode == "success" {
				if err != nil || !bytes.Equal(got, answer) {
					t.Fatalf("exchange failed: %v", err)
				}
			} else if err == nil {
				t.Fatal("invalid exchange accepted")
			}
			if calls != 1 {
				t.Fatalf("expected one fixed-address connection, got %d", calls)
			}
		})
	}
}

type dohBrokenIO struct{}

func (dohBrokenIO) Read([]byte) (int, error)  { return 0, io.ErrUnexpectedEOF }
func (dohBrokenIO) Write([]byte) (int, error) { return 0, io.ErrClosedPipe }

func TestDirectDoHCommandIO(t *testing.T) {
	query := bytes.Repeat([]byte{1}, 12)
	answer := bytes.Repeat([]byte{2}, 12)
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/dns-message")
		w.Write(answer)
	}))
	defer server.Close()
	roots := x509.NewCertPool()
	roots.AddCert(server.Certificate())
	name := server.Certificate().DNSNames[0]
	dial := func(ctx context.Context, network, addr string) (net.Conn, error) {
		if addr != "192.0.2.53:443" {
			return nil, errors.New("unexpected fixture address")
		}
		var d net.Dialer
		return d.DialContext(ctx, network, server.Listener.Addr().String())
	}
	var out, timing bytes.Buffer
	run := func(ip, host string, in io.Reader, body, elapsed io.Writer) error {
		return runDirectDoH(ip, host, in, body, elapsed, dial, roots)
	}
	if err := run("192.0.2.53", name, bytes.NewReader(query), &out, &timing); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(out.Bytes(), answer) {
		t.Fatal("binary DNS answer was not preserved")
	}
	if _, err := strconv.ParseFloat(strings.TrimSpace(timing.String()), 64); err != nil {
		t.Fatalf("invalid elapsed time: %v", err)
	}
	for _, fixture := range []struct {
		name, ip, host string
		in             io.Reader
		out, timing    io.Writer
	}{
		{"invalid address", "resolver.example", name, bytes.NewReader(query), io.Discard, io.Discard},
		{"invalid hostname", "192.0.2.53", "bad/name", bytes.NewReader(query), io.Discard, io.Discard},
		{"read failure", "192.0.2.53", name, dohBrokenIO{}, io.Discard, io.Discard},
		{"short query", "192.0.2.53", name, bytes.NewReader([]byte{1}), io.Discard, io.Discard},
		{"oversize query", "192.0.2.53", name, bytes.NewReader(make([]byte, maxDoHMessage+1)), io.Discard, io.Discard},
		{"answer write failure", "192.0.2.53", name, bytes.NewReader(query), dohBrokenIO{}, io.Discard},
		{"timing write failure", "192.0.2.53", name, bytes.NewReader(query), io.Discard, dohBrokenIO{}},
	} {
		t.Run(fixture.name, func(t *testing.T) {
			if err := run(fixture.ip, fixture.host, fixture.in, fixture.out, fixture.timing); err == nil {
				t.Fatal("invalid command exchange accepted")
			}
		})
	}
}
