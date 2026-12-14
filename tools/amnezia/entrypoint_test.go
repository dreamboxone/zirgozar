// SPDX-License-Identifier: AGPL-3.0-or-later
package main

import (
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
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
