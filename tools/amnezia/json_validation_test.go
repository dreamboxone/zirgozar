// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"encoding/base64"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestJSONRejectsAmbiguousAndExcessiveStructure(t *testing.T) {
	for _, data := range []string{
		`{"auth_data":{"api_key":"first","api_key":"second"}}`,
		`{"key":1,"\u006bey":2}`,
		`{"nested":[{"x":1,"x":2}]}`,
		`{} {}`, `{"x":`, "{\"x\":\"\xff\"}",
		strings.Repeat("[", 34) + "0" + strings.Repeat("]", 34),
		"[" + strings.Repeat("0,", 20000) + "0]",
	} {
		if validateJSON([]byte(data)) == nil {
			t.Fatal("accepted ambiguous, malformed or excessive JSON")
		}
	}
	if err := validateJSON([]byte(`{"one":{"key":1},"two":{"key":2},"text":"فارسی"}`)); err != nil {
		t.Fatal(err)
	}
}

func TestSubscriptionAndStoredAccountRejectDuplicateFields(t *testing.T) {
	data := []byte(`{"private_key":"first","private_key":"second"}`)
	if _, err := decodeLink("vpn://" + base64.RawURLEncoding.EncodeToString(data)); err == nil {
		t.Fatal("subscription accepted duplicate fields")
	}
	path := filepath.Join(t.TempDir(), "account.json")
	if err := os.WriteFile(path, data, 0600); err != nil {
		t.Fatal(err)
	}
	if _, loaded, err := loadAccount(path); err == nil || loaded {
		t.Fatal("stored account accepted duplicate fields")
	}
	dataAfter, err := os.ReadFile(path)
	if err != nil || string(dataAfter) != string(data) {
		t.Fatal("rejected account was modified")
	}
}

func TestNestedExportRejectsDuplicateConfiguration(t *testing.T) {
	m := native(testProfile)
	container := obj(m["containers"].([]any)[0])
	obj(container["amnezia-awg"])["last_config"] = `{"config":"first","config":"second"}`
	if _, err := profile(m); err == nil {
		t.Fatal("nested provider export accepted duplicate config fields")
	}
}
