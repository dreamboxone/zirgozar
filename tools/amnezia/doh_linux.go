// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"syscall"
	"time"
)

const maxDoHMessage = 65535

// Mark before connect, and fail closed if the mark cannot be applied.
func markedDoHDialer() *net.Dialer {
	return &net.Dialer{Timeout: 4 * time.Second, Control: func(_, _ string, raw syscall.RawConn) error {
		var markErr error
		if err := raw.Control(func(fd uintptr) {
			markErr = syscall.SetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_MARK, 255)
		}); err != nil {
			return err
		}
		return markErr
	}}
}

func exchangeDirectDoH(ctx context.Context, ip netip.Addr, name string, query []byte, dial func(context.Context, string, string) (net.Conn, error), roots *x509.CertPool) ([]byte, error) {
	if !ip.IsValid() || ip.Zone() != "" || name == "" || strings.ContainsAny(name, ":/[]@?#\\") || len(query) < 12 || len(query) > maxDoHMessage {
		return nil, errors.New("invalid DoH exchange")
	}
	hostPort := net.JoinHostPort(name, "443")
	pinned := net.JoinHostPort(ip.String(), "443")
	transport := &http.Transport{
		DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
			if address != hostPort {
				return nil, errors.New("unexpected DoH destination")
			}
			return dial(ctx, network, pinned)
		},
		TLSClientConfig: &tls.Config{
			MinVersion:       tls.VersionTLS12,
			ServerName:       name,
			RootCAs:          roots,
			VerifyConnection: verifyTLSKeySizes,
		},
		TLSHandshakeTimeout:    4 * time.Second,
		MaxResponseHeaderBytes: 16 * 1024,
		ForceAttemptHTTP2:      true,
		DisableKeepAlives:      true,
	}
	defer transport.CloseIdleConnections()
	client := &http.Client{
		Transport: transport,
		Timeout:   6 * time.Second,
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error {
			return errors.New("DoH redirects are not allowed")
		},
	}
	endpoint := url.URL{Scheme: "https", Host: name, Path: "/dns-query"}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint.String(), bytes.NewReader(query))
	if err != nil {
		return nil, err
	}
	request.Header.Set("Accept", "application/dns-message")
	request.Header.Set("Content-Type", "application/dns-message")
	response, err := client.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	mediaType, _, err := mime.ParseMediaType(response.Header.Get("Content-Type"))
	if err != nil || mediaType != "application/dns-message" || response.StatusCode != http.StatusOK {
		return nil, errors.New("invalid DoH response")
	}
	answer, err := io.ReadAll(io.LimitReader(response.Body, maxDoHMessage+1))
	if err != nil {
		return nil, err
	}
	if len(answer) < 12 || len(answer) > maxDoHMessage {
		return nil, errors.New("invalid DoH response size")
	}
	return answer, nil
}

// The shell validates the provider registry and parses the RFC 8484 wire
// response. stdout is binary; stderr contains only elapsed time on success.
func runDirectDoH(address, name string, input io.Reader, output, timing io.Writer, dial func(context.Context, string, string) (net.Conn, error), roots *x509.CertPool) error {
	ip, err := netip.ParseAddr(address)
	if err != nil {
		return err
	}
	query, err := io.ReadAll(io.LimitReader(input, maxDoHMessage+1))
	if err != nil {
		return err
	}
	start := time.Now()
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	answer, err := exchangeDirectDoH(ctx, ip, name, query, dial, roots)
	if err != nil {
		return err
	}
	if _, err := output.Write(answer); err != nil {
		return err
	}
	_, err = fmt.Fprintf(timing, "%.6f\n", time.Since(start).Seconds())
	return err
}
