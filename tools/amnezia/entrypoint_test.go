// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"errors"
	"flag"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCertificateKeyTypes(t *testing.T) {
	for _, tc := range []struct {
		key any
		ok  bool
	}{
		{&ecdsa.PublicKey{Curve: elliptic.P256()}, true},
		{&ecdsa.PublicKey{Curve: elliptic.P224()}, true},
		{ed25519.PublicKey(make([]byte, ed25519.PublicKeySize)), true},
		{ed25519.PublicKey(make([]byte, 1)), false},
		{"not a public key", false},
	} {
		if acceptableCertificateKey(tc.key) != tc.ok {
			t.Fatalf("unexpected key-type policy for %T", tc.key)
		}
	}
}

// Exercise the successful CLI path without a provider or a real account.
// The test owns process-global flags and file handles; do not run in parallel.
func TestOfflineCLI(t *testing.T) {
	dir := t.TempDir()
	profile := strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
	input := filepath.Join(dir, "input")
	if err := os.WriteFile(input, []byte(vpn(native(profile), true)+"\n"), 0600); err != nil {
		t.Fatal(err)
	}
	in, err := os.Open(input)
	if err != nil {
		t.Fatal(err)
	}
	defer in.Close()
	out, err := os.CreateTemp(dir, "output-")
	if err != nil {
		t.Fatal(err)
	}
	defer out.Close()
	oldIn, oldOut, oldArgs, oldFlags := os.Stdin, os.Stdout, os.Args, flag.CommandLine
	defer func() {
		os.Stdin, os.Stdout, os.Args, flag.CommandLine = oldIn, oldOut, oldArgs, oldFlags
	}()
	os.Stdin, os.Stdout = in, out
	os.Args = []string{"zgz-amnezia", "-offline", "-cache", dir}
	flag.CommandLine = flag.NewFlagSet("zgz-amnezia", flag.ContinueOnError)
	t.Setenv("ZGZ_AMNEZIA_PROXY", "")
	main()
	data, err := os.ReadFile(out.Name())
	if err != nil || strings.TrimSpace(string(data)) != strings.TrimSpace(profile) {
		t.Fatalf("offline CLI did not return the expected fixture profile: %v", err)
	}
}

func TestReferenceAPIKeyCLI(t *testing.T) {
	root := t.TempDir()
	cache := filepath.Join(root, "amnezia")
	secretDir := filepath.Join(root, "secrets", "amnezia-office")
	if err := os.MkdirAll(secretDir, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(secretDir, "api-key"), []byte("fixture-secret\n"), 0600); err != nil {
		t.Fatal(err)
	}
	profile := strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
	m := native(profile)
	m["api_config"] = object{"service_type": "amnezia-premium"}
	m["auth_data"] = object{"api_key": "fixture-secret"}
	input := filepath.Join(root, "input")
	if err := os.WriteFile(input, []byte(vpn(m, true)+"\n"), 0600); err != nil {
		t.Fatal(err)
	}
	in, err := os.Open(input)
	if err != nil {
		t.Fatal(err)
	}
	defer in.Close()
	out, err := os.CreateTemp(root, "output-")
	if err != nil {
		t.Fatal(err)
	}
	defer out.Close()
	oldIn, oldOut, oldArgs := os.Stdin, os.Stdout, os.Args
	defer func() { os.Stdin, os.Stdout, os.Args = oldIn, oldOut, oldArgs }()
	os.Stdin, os.Stdout = in, out
	os.Args = []string{"zgz-amnezia", "reference-api-key", "office", cache}
	main()
	data, err := os.ReadFile(out.Name())
	if err != nil {
		t.Fatal(err)
	}
	converted, err := decodeLink(strings.TrimSpace(string(data)))
	if err != nil || text(obj(converted["auth_data"]), "api_key") != "" || text(obj(converted["auth_data"]), "api_key_ref") != "office" {
		t.Fatal("CLI output did not contain the credential reference")
	}
}

func TestCLIForwarderCheckAndTrace(t *testing.T) {
	oldArgs, oldErr := os.Args, os.Stderr
	defer func() {
		os.Args, os.Stderr = oldArgs, oldErr
	}()
	os.Args = []string{"zgz-amnezia", "dns-forward", "check"}
	main()
	output, err := os.CreateTemp(t.TempDir(), "trace-")
	if err != nil {
		t.Fatal(err)
	}
	defer output.Close()
	os.Stderr = output
	t.Setenv("ZGZ_AMNEZIA_TRACE", "")
	trace("fixture", errors.New("hidden"))
	t.Setenv("ZGZ_AMNEZIA_TRACE", "1")
	trace("fixture", nil)
	trace("fixture", errors.New("diagnostic"))
	data, err := os.ReadFile(output.Name())
	if err != nil || string(data) != "fixture: ok\nfixture: diagnostic\n" {
		t.Fatalf("unexpected trace output: %q, %v", data, err)
	}
}
