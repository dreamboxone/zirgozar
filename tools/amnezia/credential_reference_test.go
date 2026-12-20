// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestPremiumAPIKeyReferenceAndRotation(t *testing.T) {
	root := t.TempDir()
	cache := filepath.Join(root, "amnezia")
	secretDir := filepath.Join(root, "secrets", "amnezia-office")
	if err := os.MkdirAll(secretDir, 0700); err != nil {
		t.Fatal(err)
	}
	keyPath := filepath.Join(secretDir, "api-key")
	if err := os.WriteFile(keyPath, []byte("first-fixture\n"), 0600); err != nil {
		t.Fatal(err)
	}
	profileText := strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
	m := native(profileText)
	m["api_config"] = object{"service_type": "amnezia-premium", "service_protocol": "awg", "user_country_code": "ir",
		"public_key": object{"expires_at": time.Now().Add(-time.Hour).UTC().Format(time.RFC3339)}}
	m["auth_data"] = object{"api_key": "first-fixture"}
	link, err := referenceAPIKey(vpn(m, true), cache, "office")
	if err != nil {
		t.Fatalf("converting subscription: %v", err)
	}
	expected := "first-fixture"
	calls := 0
	server, key := fakeGateway(t, func(payload object) (int, object) {
		calls++
		auth := obj(payload["auth_data"])
		if text(auth, "api_key") != expected || auth["api_key_ref"] != nil {
			t.Error("incorrect authentication payload")
		}
		result := native(testProfile)
		result["auth_data"] = object{"api_key": expected, "api_key_ref": "provider-choice", "provider_field": "untrusted"}
		return 201, object{"http_status": 201, "config": vpn(result, false)}
	})
	g := gateway{allowEnvelope: true, client: server.Client(), key: key, endpoint: server.URL}
	for _, value := range []string{"first-fixture", "rotated-fixture"} {
		expected = value
		if err := os.WriteFile(keyPath, []byte(value+"\n"), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := resolve(context.Background(), link, cache, false, g); err != nil {
			t.Fatalf("reference refresh: %v", err)
		}
		path := accountPath(cache, link)
		data, err := os.ReadFile(path)
		if err != nil || strings.Contains(string(data), value) {
			t.Fatal("API key persisted in account document")
		}
		a, loaded, err := loadAccount(path)
		if err != nil || !loaded || text(obj(a.Config["auth_data"]), "api_key_ref") != "office" || obj(a.Config["auth_data"])["provider_field"] != nil {
			t.Fatal("credential reference was not retained")
		}
		a.Expires = time.Now().Add(-time.Hour).UTC().Format(time.RFC3339)
		if err := saveAccount(path, a); err != nil {
			t.Fatal(err)
		}
		if value == "first-fixture" {
			a.Config["auth_data"] = object{"api_key_ref": "other"}
			a.Expires = time.Now().Add(time.Hour).UTC().Format(time.RFC3339)
			if err := saveAccount(path, a); err != nil {
				t.Fatal(err)
			}
			if _, err := resolve(context.Background(), link, cache, true, g); err == nil || !strings.Contains(err.Error(), "does not match") || calls != 1 {
				t.Fatal("mismatched cached reference was accepted or sent to the gateway")
			}
			a.Config["auth_data"] = object{"api_key_ref": "office"}
			a.Expires = time.Now().Add(-time.Hour).UTC().Format(time.RFC3339)
			if err := saveAccount(path, a); err != nil {
				t.Fatal(err)
			}
		}
	}
	path := accountPath(cache, link)
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(keyPath); err != nil {
		t.Fatal(err)
	}
	if _, err := resolve(context.Background(), link, cache, false, g); err == nil {
		t.Fatal("missing file permitted a refresh")
	}
	after, err := os.ReadFile(path)
	if err != nil || !bytes.Equal(before, after) || calls != 2 {
		t.Fatal("missing file changed the saved account or contacted the gateway")
	}
}

func TestAPIKeyReferenceRejectsUnsafeInputs(t *testing.T) {
	root := t.TempDir()
	cache := filepath.Join(root, "amnezia")
	dir := filepath.Join(root, "secrets", "amnezia-office")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "api-key")
	if err := os.WriteFile(path, []byte("fixture"), 0600); err != nil {
		t.Fatal(err)
	}
	for _, ref := range []string{"", "../office", "x/y", strings.Repeat("a", 65)} {
		if _, err := resolveAPIKey(cache, ref); err == nil {
			t.Fatalf("unsafe reference accepted: %q", ref)
		}
	}
	if err := os.Chmod(path, 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := resolveAPIKey(cache, "office"); err == nil {
		t.Fatal("public credential accepted")
	}
	if err := os.Chmod(path, 0600); err != nil {
		t.Fatal(err)
	}
	for _, value := range []string{"", "line1\nline2", "bad\x00key", strings.Repeat("x", 4097)} {
		if err := os.WriteFile(path, []byte(value), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := resolveAPIKey(cache, "office"); err == nil {
			t.Fatal("malformed credential accepted")
		}
	}
	if err := os.Chmod(dir, 0755); err != nil {
		t.Fatal(err)
	}
	if _, err := resolveAPIKey(cache, "office"); err == nil {
		t.Fatal("public credential directory accepted")
	}
	if err := os.Chmod(dir, 0700); err != nil {
		t.Fatal(err)
	}
	linked := filepath.Join(root, "linked")
	if err := os.Link(path, linked); err != nil {
		t.Fatal(err)
	}
	if _, err := resolveAPIKey(cache, "office"); err == nil {
		t.Fatal("multiply linked credential accepted")
	}
	if err := os.Remove(linked); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(root, "missing"), path); err != nil {
		t.Fatal(err)
	}
	if _, err := resolveAPIKey(cache, "office"); err == nil {
		t.Fatal("linked credential accepted")
	}
}

func TestAPIKeyReferenceRejectsMixedSources(t *testing.T) {
	m := native(strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="))
	m["api_config"] = object{"service_type": "amnezia-premium", "service_protocol": "awg"}
	m["auth_data"] = object{"api_key": "fixture", "api_key_ref": "office"}
	if _, err := resolve(context.Background(), vpn(m, true), filepath.Join(t.TempDir(), "amnezia"), false, gateway{}); err == nil || !strings.Contains(err.Error(), "both inline and file-based") {
		t.Fatalf("mixed credentials not rejected: %v", err)
	}
}

func TestReferenceAPIKeyConversion(t *testing.T) {
	root := t.TempDir()
	cache := filepath.Join(root, "amnezia")
	dir := filepath.Join(root, "secrets", "amnezia-office")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "api-key")
	if err := os.WriteFile(path, []byte("fixture-secret\n"), 0600); err != nil {
		t.Fatal(err)
	}
	m := native(strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="))
	m["api_config"] = object{"service_type": "amnezia-premium"}
	m["auth_data"] = object{"api_key": "fixture-secret"}
	link := vpn(m, true) + "#Office"
	converted, err := referenceAPIKey(link, cache, "office")
	if err != nil || !strings.HasSuffix(converted, "#Office") {
		t.Fatalf("conversion failed: %v", err)
	}
	decoded, err := decodeLink(converted)
	if err != nil || text(obj(decoded["auth_data"]), "api_key") != "" || text(obj(decoded["auth_data"]), "api_key_ref") != "office" {
		t.Fatal("converted document did not replace the API key with its reference")
	}
	if _, err := referenceAPIKey(converted, cache, "office"); err == nil {
		t.Fatal("already converted input accepted")
	}
	if err := os.WriteFile(path, []byte("different"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := referenceAPIKey(link, cache, "office"); err == nil {
		t.Fatal("mismatched secret accepted")
	}
	if err := os.WriteFile(path, []byte("fixture-secret"), 0600); err != nil {
		t.Fatal(err)
	}
	m["other"] = []any{object{"nested": "prefix fixture-secret suffix"}}
	if _, err := referenceAPIKey(vpn(m, false), cache, "office"); err == nil {
		t.Fatal("duplicate credential in another field accepted")
	}
	delete(m, "other")
	if _, err := referenceAPIKey(vpn(m, false)+"#fixture%2Dsecret", cache, "office"); err == nil {
		t.Fatal("encoded credential in fragment accepted")
	}
}
