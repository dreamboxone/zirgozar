package main

import (
	"crypto/tls"
	"net/http"
	"testing"
)

func TestHTTPSForwardSecrecyPolicy(t *testing.T) {
	client, err := newHTTP("")
	if err != nil {
		t.Fatal(err)
	}

	transport, ok := client.Transport.(*http.Transport)
	if !ok {
		t.Fatal("Unexpected HTTP transport")
	}

	cfg := transport.TLSClientConfig
	if cfg == nil {
		t.Fatal("Missing TLS configuration")
	}

	if cfg.MinVersion < tls.VersionTLS12 {
		t.Fatal("Obsolete TLS versions are permitted")
	}

	if cfg.InsecureSkipVerify {
		t.Fatal("Certificate verification is disabled")
	}

	approved := map[uint16]bool{
		tls.TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256:         true,
		tls.TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384:         true,
		tls.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256:       true,
		tls.TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384:       true,
		tls.TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256:   true,
		tls.TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256: true,
	}

	if len(cfg.CipherSuites) == 0 {
		t.Fatal("Missing explicit TLS cipher policy")
	}

	for _, suite := range cfg.CipherSuites {
		if !approved[suite] {
			t.Fatalf("Unexpected TLS cipher suite: %x", suite)
		}
	}
}
