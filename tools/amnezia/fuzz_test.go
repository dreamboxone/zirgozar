// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"encoding/base64"
	"strings"
	"testing"
)

func FuzzDecodeLink(f *testing.F) {
	f.Add([]byte("vpn://invalid!"))
	f.Add([]byte("amnezia://free?country=ir"))
	f.Add([]byte(vpn(native(testProfile), true)))
	f.Add([]byte(vpn(native(strings.ReplaceAll(testProfile, "$WIREGUARD_CLIENT_PRIVATE_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")), false)))
	f.Fuzz(func(t *testing.T, data []byte) {
		if len(data) > 65536 {
			t.Skip()
		}
		for _, link := range []string{string(data), "vpn://" + base64.RawURLEncoding.EncodeToString(data)} {
			m, err := decodeLink(link)
			if err != nil {
				continue
			}
			if m == nil {
				t.Fatal("successful decode returned a nil object")
			}
			if text(m, "api_endpoint") != "" {
				t.Fatal("legacy API endpoint accepted")
			}
			if s, err := profile(m); err == nil {
				if !strings.Contains(s, "[Interface]") || !strings.Contains(s, "[Peer]") || !strings.Contains(s, "PrivateKey") || strings.Contains(s, "$WIREGUARD_CLIENT_PRIVATE_KEY") {
					t.Fatal("incomplete client profile accepted")
				}
			}
		}
	})
}
