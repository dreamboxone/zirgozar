// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 dreamboxone <https://t.me/routekernel1>
package main

import (
	"bytes"
	"compress/zlib"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha512"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"encoding/pem"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestProviderEnvelopeRequiresExplicitApproval(t *testing.T) {
	g := gateway{key: gatewayKey}
	_, err := g.post(context.Background(), "test", object{}, "amnezia-free", "ir")
	if err == nil || !strings.Contains(err.Error(), "explicit compatibility approval") {
		t.Fatalf("unapproved provider envelope was not rejected: %v", err)
	}
}

func TestProviderEnvelopeDeniedBeforeKeyParsing(t *testing.T) {
	for _, key := range [][]byte{nil, []byte("invalid key"), gatewayKey} {
		g := gateway{key: key}
		_, err := g.post(context.Background(), "test", object{}, "amnezia-free", "ir")
		if err == nil || !strings.Contains(err.Error(), "explicit compatibility approval") {
			t.Fatalf("default policy processed a provider key: %v", err)
		}
	}
}

func TestUnapprovedProvisioningLeavesNoAccount(t *testing.T) {
	cache := filepath.Join(t.TempDir(), "accounts")
	_, err := resolve(context.Background(), "amnezia://free?country=ir", cache, false, gateway{})
	if err == nil || !strings.Contains(err.Error(), "explicit compatibility approval") {
		t.Fatalf("unexpected provisioning result: %v", err)
	}
	entries, err := os.ReadDir(cache)
	if err != nil {
		t.Fatal(err)
	}
	for _, entry := range entries {
		if strings.HasSuffix(entry.Name(), ".json") {
			t.Fatalf("denied provisioning persisted account state: %s", entry.Name())
		}
	}
}

func vpn(m object, compressed bool) string {
	b, _ := json.Marshal(m)
	if compressed {
		var out bytes.Buffer
		w := zlib.NewWriter(&out)
		w.Write(b)
		w.Close()
		size := make([]byte, 4)
		binary.BigEndian.PutUint32(size, uint32(len(b)))
		b = append(size, out.Bytes()...)
	}
	return "vpn://" + base64.RawURLEncoding.EncodeToString(b)
}

func native(s string) object {
	last, _ := json.Marshal(object{"config": s})
	return object{"containers": []any{object{"container": "amnezia-awg", "amnezia-awg": object{"last_config": string(last)}}}}
}

const testProfile = "[Interface]\nPrivateKey = $WIREGUARD_CLIENT_PRIVATE_KEY\nAddress = 10.7.0.2/32\nJc = 4\nJmin = 40\nJmax = 70\nH1 = 100-200\nI1 = <b 0x12>\n[Peer]\nPublicKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\nEndpoint = 192.0.2.10:51820\nAllowedIPs = 0.0.0.0/0\n"

func TestDecode(t *testing.T) {
	for _, compressed := range []bool{false, true} {
		m, e := decodeLink(vpn(native(strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")), compressed))
		if e != nil {
			t.Fatal(e)
		}
		s, e := profile(m)
		if e != nil || !strings.Contains(s, "H1 = 100-200") {
			t.Fatalf("native parameters lost: %v", e)
		}
	}
	if _, e := decodeLink(vpn(object{"config_version": 1.0, "api_endpoint": "https://invalid.example/", "api_key": "secret"}, false)); e == nil || e.Error() != legacyError {
		t.Fatal("legacy API was not rejected")
	}
	if _, e := decodeLink("vpn://invalid!"); e == nil {
		t.Fatal("accepted corrupt base64")
	}
	var out bytes.Buffer
	out.Write([]byte{0, 0, 0, 1})
	w := zlib.NewWriter(&out)
	w.Write(bytes.Repeat([]byte{'a'}, maxDocument+1))
	w.Close()
	if _, e := decodeLink("vpn://" + base64.RawURLEncoding.EncodeToString(out.Bytes())); e == nil {
		t.Fatal("accepted oversized compressed data")
	}
}

func fakeGateway(t *testing.T, respond func(object) (int, object)) (*httptest.Server, []byte) {
	t.Helper()
	key, e := rsa.GenerateKey(rand.Reader, 2048)
	if e != nil {
		t.Fatal(e)
	}
	der, _ := x509.MarshalPKIXPublicKey(&key.PublicKey)
	pub := pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der})
	s := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var wire map[string]string
		if e := json.NewDecoder(r.Body).Decode(&wire); e != nil {
			t.Error(e)
			w.WriteHeader(500)
			return
		}
		sealed, _ := base64.StdEncoding.DecodeString(wire["key_payload"])
		plain, e := rsa.DecryptPKCS1v15(rand.Reader, key, sealed)
		if e != nil {
			t.Error(e)
			return
		}
		var keys map[string]string
		json.Unmarshal(plain, &keys)
		aesKey, _ := base64.StdEncoding.DecodeString(keys["aes_key"])
		iv, _ := base64.StdEncoding.DecodeString(keys["aes_iv"])
		if len(iv) != 32 {
			t.Error("wire IV length must be 32")
		}
		ct, _ := base64.StdEncoding.DecodeString(wire["api_payload"])
		plain, e = cbc(ct, aesKey, iv, true)
		if e != nil {
			t.Error(e)
			return
		}
		var payload object
		json.Unmarshal(plain, &payload)
		status, result := respond(payload)
		plain, _ = json.Marshal(result)
		ct, _ = cbc(plain, aesKey, iv, false)
		w.WriteHeader(status)
		w.Write(ct)
	}))
	t.Cleanup(s.Close)
	return s, pub
}

func TestCaptchaWhenSelectingSavedLink(t *testing.T) {
	t.Setenv("ZGZ_AMNEZIA_CHALLENGE", "")
	s, key := fakeGateway(t, func(p object) (int, object) {
		return 402, object{"http_status": 402, "captcha_id": "challenge-1", "captcha_image": "aW1hZ2U="}
	})
	g := gateway{allowEnvelope: true, client: s.Client(), key: key, endpoint: s.URL}
	_, err := resolve(context.Background(), "amnezia://free?country=ir", t.TempDir(), false, g)
	if err == nil || !strings.Contains(err.Error(), "Import the same link again from Configs") {
		t.Fatalf("expected renewal instructions outside the import dialog: %v", err)
	}
}

func TestCaptchaAccountAndCache(t *testing.T) {
	count := 0
	pubkey, installation := "", ""
	s, key := fakeGateway(t, func(p object) (int, object) {
		count++
		if count == 1 {
			pubkey = text(p, "public_key")
			installation = text(p, "installation_uuid")
			return 402, object{"http_status": 402, "captcha_id": "challenge-1", "captcha_image": "aW1hZ2U="}
		}
		if text(p, "public_key") != pubkey || text(p, "installation_uuid") != installation || text(p, "captcha_id") != "challenge-1" || text(p, "captcha_solution") != "AB12" {
			t.Error("CAPTCHA retry changed identity or lost answer")
		}
		m := native(testProfile)
		m["api_config"] = object{"service_type": "amnezia-free", "public_key": object{"expires_at": time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}}
		return 201, object{"http_status": 201, "config": vpn(m, true)}
	})
	g := gateway{allowEnvelope: true, client: s.Client(), key: key, endpoint: s.URL}
	cache := t.TempDir()
	challenge := filepath.Join(t.TempDir(), "challenge.json")
	t.Setenv("ZGZ_AMNEZIA_CHALLENGE", challenge)
	link := "amnezia://free?country=ir"
	if _, e := resolve(context.Background(), link, cache, false, g); e == nil || !strings.Contains(e.Error(), "verification code") {
		t.Fatalf("expected CAPTCHA: %v", e)
	}
	if b, e := os.ReadFile(challenge); e != nil || !bytes.Contains(b, []byte("aW1hZ2U=")) {
		t.Fatal("challenge missing")
	}
	t.Setenv("ZGZ_AMNEZIA_CAPTCHA_SOLUTION", " ab12 ")
	profile, e := resolve(context.Background(), link, cache, false, g)
	if e != nil {
		t.Fatal(e)
	}
	if strings.Contains(profile, "$WIREGUARD") || !strings.Contains(profile, "I1 = <b 0x12>") {
		t.Fatal("profile keys or AWG parameters corrupted")
	}
	cached, e := resolve(context.Background(), link, cache, true, g)
	if e != nil || cached != profile || count != 2 {
		t.Fatal("cached profile required network access")
	}
	files, _ := filepath.Glob(filepath.Join(cache, "*.json"))
	st, _ := os.Stat(files[0])
	if st.Mode().Perm() != 0600 {
		t.Fatal("account is not private")
	}
	var a account
	b, _ := os.ReadFile(files[0])
	json.Unmarshal(b, &a)
	a.Expires = time.Now().Add(-time.Hour).UTC().Format(time.RFC3339)
	saveAccount(files[0], a)
	if _, e := resolve(context.Background(), link, cache, true, g); e == nil {
		t.Fatal("used an expired profile")
	}
}

func TestEncryptedAPIError(t *testing.T) {
	s, key := fakeGateway(t, func(object) (int, object) { return 402, object{"http_status": 402, "message": "subscription expired"} })
	g := gateway{allowEnvelope: true, client: s.Client(), key: key, endpoint: s.URL}
	r, e := g.post(context.Background(), "v1/config", object{}, "amnezia-free", "ir")
	if e != nil || r["http_status"] != float64(402) {
		t.Fatalf("encrypted HTTP error lost: %v", e)
	}
}

func TestFallbackStorageAndRelay(t *testing.T) {
	server, key := fakeGateway(t, func(object) (int, object) { return 200, object{"http_status": 200} })
	direct := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(503) }))
	defer direct.Close()
	list, _ := json.Marshal([]string{server.URL})
	h := sha512.Sum512(key)
	encrypted, _ := cbc(list, h[:32], h[32:48], false)
	storage := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(base64.StdEncoding.EncodeToString(encrypted)))
	}))
	defer storage.Close()
	g := gateway{allowEnvelope: true, client: server.Client(), key: key, endpoint: direct.URL, stores: []string{storage.URL + "/"}}
	r, e := g.post(context.Background(), "v1/config", object{}, "amnezia-free", "ir")
	if e != nil || r["http_status"] != float64(200) {
		t.Fatalf("fallback failed: %v", e)
	}
}

func TestAPIRejectsPlainHTTP(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Error("API request reached a plain HTTP server")
	}))
	defer server.Close()
	if _, err := request(context.Background(), server.Client(), http.MethodPost, server.URL, []byte("{}")); err == nil {
		t.Fatal("accepted a plain HTTP API endpoint")
	}
}

func TestGatewayRejectsShortRSAKey(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 1024)
	if err != nil {
		t.Fatal(err)
	}
	der, err := x509.MarshalPKIXPublicKey(&key.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	g := gateway{allowEnvelope: true, key: pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der})}
	_, err = g.post(context.Background(), "v1/config", object{}, "amnezia-free", "ir")
	if err == nil || !strings.Contains(err.Error(), "at least 2048 bits") {
		t.Fatalf("short RSA key was not rejected: %v", err)
	}
}

func TestPaddingValidation(t *testing.T) {
	key := make([]byte, 32)
	iv := make([]byte, 32)
	ct, _ := cbc([]byte("hello"), key, iv, false)
	ct[len(ct)-1] ^= 1
	if _, e := cbc(ct, key, iv, true); e == nil {
		t.Fatal("accepted damaged ciphertext")
	}
}

func TestProviderExpiryFormat(t *testing.T) {
	stamp := time.Now().Add(time.Hour).UTC().Format("2006-01-02 15:04:05.999999+00:00")
	if !usable(account{Profile: "test", Expires: stamp}, time.Now()) {
		t.Fatal("provider SQL-style timestamp should be accepted")
	}
	if usable(account{Profile: "test", Expires: "invalid"}, time.Now()) {
		t.Fatal("invalid expiry must fail closed")
	}
}

func TestHTTPMinimumCertificateKeySizes(t *testing.T) {
	strong, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	weak, err := rsa.GenerateKey(rand.Reader, 1024)
	if err != nil {
		t.Fatal(err)
	}

	for _, tc := range []struct {
		name      string
		caKey     *rsa.PrivateKey
		serverKey *rsa.PrivateKey
		accepted  bool
	}{
		{"strong-chain", strong, strong, true},
		{"weak-leaf", strong, weak, false},
		{"weak-root", weak, strong, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			now := time.Now()
			ca := &x509.Certificate{
				SerialNumber: big.NewInt(1), NotBefore: now.Add(-time.Hour), NotAfter: now.Add(time.Hour),
				IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign,
			}
			der, err := x509.CreateCertificate(rand.Reader, ca, ca, &tc.caKey.PublicKey, tc.caKey)
			if err != nil {
				t.Fatal(err)
			}
			root, err := x509.ParseCertificate(der)
			if err != nil {
				t.Fatal(err)
			}
			leaf := &x509.Certificate{
				SerialNumber: big.NewInt(2), NotBefore: ca.NotBefore, NotAfter: ca.NotAfter,
				IPAddresses: []net.IP{net.IPv4(127, 0, 0, 1), net.IPv6loopback},
				KeyUsage:    x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
			}
			der, err = x509.CreateCertificate(rand.Reader, leaf, root, &tc.serverKey.PublicKey, tc.caKey)
			if err != nil {
				t.Fatal(err)
			}

			server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				if !tc.accepted {
					t.Error("request reached a server with a weak certificate chain")
				}
				w.WriteHeader(http.StatusNoContent)
			}))
			server.TLS = &tls.Config{Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: tc.serverKey}}}
			server.StartTLS()
			defer server.Close()

			client, err := newHTTP("")
			if err != nil {
				t.Fatal(err)
			}
			defer client.CloseIdleConnections()
			roots := x509.NewCertPool()
			roots.AddCert(root)
			client.Transport.(*http.Transport).TLSClientConfig.RootCAs = roots
			resp, err := client.Get(server.URL)
			if resp != nil {
				resp.Body.Close()
			}
			if tc.accepted {
				if err != nil {
					t.Fatal(err)
				}
			} else if err == nil || !strings.Contains(err.Error(), "minimum key sizes") {
				t.Fatalf("expected rejection by the certificate key-size policy, got %v", err)
			}
		})
	}
}

func TestHTTPForwardSecrecyPolicy(t *testing.T) {
	for _, tc := range []struct {
		name     string
		version  uint16
		suite    uint16
		accepted bool
	}{
		{"tls12-ecdhe-aead", tls.VersionTLS12, tls.TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256, true},
		{"tls12-static-rsa", tls.VersionTLS12, tls.TLS_RSA_WITH_AES_128_GCM_SHA256, false},
		{"tls12-cbc", tls.VersionTLS12, tls.TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA256, false},
		{"tls11", tls.VersionTLS11, tls.TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA, false},
		{"tls13", tls.VersionTLS13, 0, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.WriteHeader(http.StatusNoContent)
			}))
			server.TLS = &tls.Config{MinVersion: tc.version, MaxVersion: tc.version}
			if tc.suite != 0 {
				server.TLS.CipherSuites = []uint16{tc.suite}
			}
			server.StartTLS()
			defer server.Close()
			client, err := newHTTP("")
			if err != nil {
				t.Fatal(err)
			}
			defer client.CloseIdleConnections()
			// Trust the fixture certificate without disabling verification.
			client.Transport.(*http.Transport).TLSClientConfig.RootCAs =
				server.Client().Transport.(*http.Transport).TLSClientConfig.RootCAs
			resp, err := client.Get(server.URL)
			if resp != nil {
				defer resp.Body.Close()
			}
			if (err == nil) != tc.accepted {
				t.Fatalf("accepted=%v, expected=%v: %v", err == nil, tc.accepted, err)
			}
		})
	}
}

func TestPremiumExportAndRefresh(t *testing.T) {
	profileText := strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
	m := native(profileText)
	m["api_config"] = object{"service_type": "amnezia-premium", "service_protocol": "awg", "user_country_code": "ir",
		"public_key": object{"expires_at": time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}}
	m["auth_data"] = object{"api_key": "fixture-only"}
	link := vpn(m, true)
	dir := t.TempDir()
	got, err := resolve(context.Background(), link, dir, true, gateway{})
	if err != nil || got != profileText {
		t.Fatalf("offline premium export failed: %v", err)
	}
	path := accountPath(dir, link)
	a, loaded, err := loadAccount(path)
	if err != nil || !loaded || a.PrivateKey != "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" {
		t.Fatalf("export identity was not retained: %v", err)
	}
	a.Expires = time.Now().Add(-time.Hour).UTC().Format(time.RFC3339)
	a.Config["api_config"].(map[string]any)["server_country_code"] = "fi"
	if err := saveAccount(path, a); err != nil {
		t.Fatal(err)
	}
	t.Setenv("ZGZ_AMNEZIA_CAPTCHA_SOLUTION", "")
	server, key := fakeGateway(t, func(payload object) (int, object) {
		if text(payload, "service_type") != "amnezia-premium" || text(payload, "server_country_code") != "fi" ||
			text(obj(payload["auth_data"]), "api_key") != "fixture-only" {
			t.Error("refresh lost service selection or fixture authentication")
		}
		result := native(testProfile)
		result["server_country_code"] = "se"
		return 201, object{"http_status": 201, "config": vpn(result, false)}
	})
	g := gateway{allowEnvelope: true, client: server.Client(), key: key, endpoint: server.URL}
	got, err = resolve(context.Background(), link, dir, false, g)
	if err != nil || !strings.HasPrefix(got, "# AmneziaWG\n") || !strings.Contains(got, profileText) {
		t.Fatalf("premium renewal failed: %v", err)
	}
	renewed, loaded, err := loadAccount(path)
	if err != nil || !loaded || renewed.PrivateKey != a.PrivateKey ||
		text(obj(renewed.Config["auth_data"]), "api_key") != "fixture-only" ||
		text(obj(renewed.Config["api_config"]), "server_country_code") != "se" {
		t.Fatalf("renewal lost cached identity or metadata: %v", err)
	}
	if cached, err := resolve(context.Background(), link, dir, true, gateway{}); err != nil || cached != got {
		t.Fatalf("renewed profile required online access: %v", err)
	}
}

func TestGatewayMalformedKeyAndFallbackLists(t *testing.T) {
	for _, key := range [][]byte{nil, pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: []byte("invalid")})} {
		if _, err := (gateway{allowEnvelope: true, key: key}).post(context.Background(), "v1/config", object{}, "amnezia-free", "ir"); err == nil {
			t.Fatal("malformed gateway key accepted")
		}
	}
	ec, err := x509.MarshalPKIXPublicKey(ed25519.PublicKey(make([]byte, ed25519.PublicKeySize)))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := (gateway{allowEnvelope: true, key: pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: ec})}).post(context.Background(), "v1/config", object{}, "amnezia-free", "ir"); err == nil {
		t.Fatal("non-RSA gateway key accepted")
	}
	server, key := fakeGateway(t, func(object) (int, object) { return 200, object{"http_status": 200} })
	direct := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte("not an encrypted response"))
	}))
	defer direct.Close()
	h := sha512.Sum512(key)
	seal := func(value string) string {
		b, err := cbc([]byte(value), h[:32], h[32:48], false)
		if err != nil {
			t.Fatal(err)
		}
		return base64.StdEncoding.EncodeToString(b)
	}
	relays, err := json.Marshal([]string{"http://example.invalid", "https://user:fixture@example.invalid", "https://", direct.URL, direct.URL, server.URL})
	if err != nil {
		t.Fatal(err)
	}
	badJSON := seal("{invalid")
	goodJSON := seal(string(relays))
	store := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case strings.HasPrefix(r.URL.Path, "/bad-base64/"):
			_, _ = w.Write([]byte("!"))
		case strings.HasPrefix(r.URL.Path, "/bad-cipher/"):
			_, _ = w.Write([]byte("YQ=="))
		case strings.HasPrefix(r.URL.Path, "/bad-json/"):
			_, _ = w.Write([]byte(badJSON))
		default:
			_, _ = w.Write([]byte(goodJSON))
		}
	}))
	defer store.Close()
	g := gateway{allowEnvelope: true, client: server.Client(), key: key, endpoint: direct.URL,
		stores: []string{store.URL + "/bad-base64/", store.URL + "/bad-cipher/", store.URL + "/bad-json/", store.URL + "/valid/"}}
	result, err := g.post(context.Background(), "v1/config", object{}, "amnezia-free", "ir")
	if err != nil || result["http_status"] != float64(200) {
		t.Fatalf("valid local fallback not reached after malformed lists: %v", err)
	}
	g.stores = g.stores[:3]
	if _, err := g.post(context.Background(), "v1/config", object{}, "amnezia-free", "ir"); err == nil || !strings.Contains(err.Error(), "unreachable") {
		t.Fatalf("malformed-only fallbacks did not fail closed: %v", err)
	}
}

func TestOnlineProvisioningRejectsImplicitSystemDNS(t *testing.T) {
	t.Setenv("ZGZ_AMNEZIA_SYSTEM_DNS", "")
	client, err := newHTTP("")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	transport := client.Transport.(*http.Transport)
	conn, err := transport.DialContext(ctx, "tcp", "bootstrap-encrypted-dns.invalid:443")
	if conn != nil {
		conn.Close()
		t.Fatal("unexpected connection without a secure resolver")
	}
	if err == nil || !strings.Contains(err.Error(), "Encrypted DNS proxy required") {
		t.Fatalf("expected fail-closed DNS policy, got %v", err)
	}
}
