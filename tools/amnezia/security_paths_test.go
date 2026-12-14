// SPDX-License-Identifier: AGPL-3.0-or-later
package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestInvalidImportInputs(t *testing.T) {
	for _, tc := range []struct {
		name, link, message string
	}{
		{"wrong-scheme", "https://example.invalid", "Invalid Amnezia link"},
		{"invalid-country", "amnezia://free?country=123", "two-letter"},
		{"empty-vpn", "vpn://", "Invalid Amnezia link"},
		{"invalid-json", "vpn://bm90LWpzb24", "Invalid Amnezia configuration"},
		{"null-json", "vpn://bnVsbA", "Invalid Amnezia configuration"},
		{"invalid-compression", "vpn://AAAAAHgAAAA", "Invalid compressed"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if _, err := decodeLink(tc.link); err == nil || !strings.Contains(err.Error(), tc.message) {
				t.Fatalf("expected %q, got %v", tc.message, err)
			}
		})
	}
	m, err := decodeLink("amnezia://free?country=IR")
	if err != nil || text(obj(m["api_config"]), "user_country_code") != "ir" {
		t.Fatalf("country normalization failed: %v", err)
	}
}

func TestProfileRejectsIncompleteExports(t *testing.T) {
	for _, value := range []object{
		{},
		{"containers": []any{"invalid", object{"amnezia-awg": object{"last_config": "not-json"}}}},
		native("[Interface]\nPrivateKey = sample\n"),
		native(testProfile),
	} {
		if _, err := profile(value); err == nil {
			t.Fatal("accepted incomplete client configuration")
		}
	}
	s := strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
	m := object{"containers": []any{object{"amnezia-awg2": object{"last_config": object{"config": s}}}}}
	if result, err := profile(m); err != nil || result != s {
		t.Fatalf("object-form client configuration lost: %v", err)
	}
	if result, err := resolve(context.Background(), vpn(native(s), false), t.TempDir(), true, gateway{}); err != nil || result != s {
		t.Fatalf("native offline import failed: %v", err)
	}
}

func TestOfflineImportFailures(t *testing.T) {
	for _, tc := range []struct {
		link, message string
	}{
		{"bad", "Invalid Amnezia link"},
		{vpn(object{"api_config": object{"service_type": "unknown"}}, false), "Unsupported"},
		{vpn(object{"api_config": object{"service_type": "amnezia-free", "service_protocol": "other"}}, false), "Only AmneziaWG"},
		{vpn(object{"api_config": object{"service_type": "amnezia-premium"}}, false), "credentials are missing"},
		{"amnezia://free?country=ir", "refreshed online"},
	} {
		if _, err := resolve(context.Background(), tc.link, t.TempDir(), true, gateway{}); err == nil || !strings.Contains(err.Error(), tc.message) {
			t.Fatalf("expected %q, got %v", tc.message, err)
		}
	}
	link := "amnezia://free?country=ir"
	cache := t.TempDir()
	id := sha256.Sum256([]byte(link))
	path := filepath.Join(cache, hex.EncodeToString(id[:])+".json")
	if err := os.WriteFile(path, []byte("damaged"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := resolve(context.Background(), link, cache, true, gateway{}); err == nil || !strings.Contains(err.Error(), "damaged") {
		t.Fatalf("damaged account accepted: %v", err)
	}
	if err := saveAccount(path, account{PrivateKey: "!"}); err != nil {
		t.Fatal(err)
	}
	if _, err := resolve(context.Background(), link, cache, false, gateway{}); err == nil || !strings.Contains(err.Error(), "Invalid stored") {
		t.Fatalf("invalid key accepted: %v", err)
	}
	if err := saveAccount(path, account{PrivateKey: "YQ"}); err != nil {
		t.Fatal(err)
	}
	if _, err := resolve(context.Background(), link, cache, false, gateway{}); err == nil {
		t.Fatal("accepted a private key of the wrong length")
	}
}

func TestAccountStorageAndExpiry(t *testing.T) {
	now := time.Now()
	if usable(account{}, now) || !usable(account{Profile: "fixture"}, now) ||
		usable(account{Profile: "fixture", Expires: now.Add(time.Minute).Format(time.RFC3339)}, now) {
		t.Fatal("incorrect account expiry policy")
	}
	dir := t.TempDir()
	path := filepath.Join(dir, "account.json")
	if err := saveAccount(path, account{Profile: "first"}); err != nil {
		t.Fatal(err)
	}
	if err := saveAccount(path, account{Profile: "replacement"}); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil || info.Mode().Perm() != 0600 {
		t.Fatalf("account permissions: %v", err)
	}
	data, err := os.ReadFile(path)
	if err != nil || !bytes.Contains(data, []byte("replacement")) || bytes.Contains(data, []byte("first")) {
		t.Fatal("account replacement failed")
	}
	if err := saveAccount(filepath.Join(dir, "missing", "account.json"), account{}); err == nil {
		t.Fatal("missing parent accepted")
	}
	if err := saveAccount(path, account{Config: object{"invalid": make(chan int)}}); err == nil {
		t.Fatal("invalid account was serialized")
	}
	after, err := os.ReadFile(path)
	if err != nil || !bytes.Equal(data, after) {
		t.Fatal("failed save changed the existing account")
	}
}

func TestHTTPInputAndResponsePolicy(t *testing.T) {
	for _, proxy := range []string{"http://", "ftp://example.invalid", "http://%"} {
		if _, err := newHTTP(proxy); err == nil {
			t.Fatalf("accepted invalid proxy %q", proxy)
		}
	}
	for _, proxy := range []string{"http://localhost:8080", "socks5h://localhost:1080"} {
		client, err := newHTTP(proxy)
		if err != nil {
			t.Fatal(err)
		}
		r := httptest.NewRequest(http.MethodGet, "https://example.invalid", nil)
		u, err := client.Transport.(*http.Transport).Proxy(r)
		if err != nil || u.String() != proxy {
			t.Fatalf("proxy configuration mismatch: %v", err)
		}
		client.CloseIdleConnections()
	}
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/large":
			_, _ = w.Write(bytes.Repeat([]byte("x"), maxDocument+1))
		case "/redirect":
			w.Header().Set("Location", "https://example.invalid")
			w.WriteHeader(http.StatusFound)
		default:
			w.WriteHeader(http.StatusServiceUnavailable)
		}
	}))
	defer server.Close()
	client := server.Client()
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	for _, path := range []string{"/large", "/redirect", "/error"} {
		if _, err := request(context.Background(), client, http.MethodGet, server.URL+path, nil); err == nil {
			t.Fatalf("accepted invalid response at %s", path)
		}
	}
	for _, target := range []string{"https://user:password@example.invalid", "https://", "https://%"} {
		if _, err := request(context.Background(), client, http.MethodGet, target, nil); err == nil {
			t.Fatal("accepted invalid endpoint")
		}
	}
}

func TestCBCParameterRejection(t *testing.T) {
	key, iv := make([]byte, 32), make([]byte, 16)
	for _, tc := range []struct {
		data, key, iv []byte
	}{
		{[]byte("x"), []byte("invalid"), iv},
		{[]byte("x"), key, []byte("short")},
		{nil, key, iv},
		{[]byte("not a block"), key, iv},
	} {
		if _, err := cbc(tc.data, tc.key, tc.iv, true); err == nil {
			t.Fatal("accepted invalid encryption parameters")
		}
	}
}

func TestProviderErrorDoesNotReturnProfile(t *testing.T) {
	for _, tc := range []struct {
		result  object
		message string
	}{
		{object{"http_status": 403}, "status 403"},
		{object{"http_status": 200, "config": "invalid"}, "usable configuration"},
		{object{"http_status": 200, "config": vpn(object{}, false)}, "No complete"},
	} {
		server, key := fakeGateway(t, func(object) (int, object) { return 200, tc.result })
		g := gateway{allowEnvelope: true, client: server.Client(), key: key, endpoint: server.URL}
		result, err := resolve(context.Background(), "amnezia://free?country=ir", t.TempDir(), false, g)
		if result != "" || err == nil || !strings.Contains(err.Error(), tc.message) {
			t.Fatalf("unexpected provider result: %v", err)
		}
	}
}
