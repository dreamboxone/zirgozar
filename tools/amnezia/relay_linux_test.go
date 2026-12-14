// SPDX-License-Identifier: AGPL-3.0-or-later
package main

import (
	"bytes"
	"io"
	"net"
	"net/netip"
	"testing"
	"time"
)

func TestForwarderScope(t *testing.T) {
	for _, endpoint := range []string{"0.0.0.0:1053", "192.0.2.1:1080", "127.0.0.1:53", "localhost:1053", "127.0.0.1:99999"} {
		if localEndpoint(endpoint) {
			t.Fatal(endpoint)
		}
	}
	if runDevice("127.0.0.1:1070", "eth0", "127.0.0.1:1054") == nil {
		t.Fatal("accepted WAN device")
	}
	if runDNS("127.0.0.1:1053", "127.0.0.1:1053", "1.1.1.1:53") == nil {
		t.Fatal("accepted resolver loop")
	}
}

func TestDNSProxy(t *testing.T) {
	for _, mismatch := range []bool{false, true} {
		proxy, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer proxy.Close()
		query := []byte{0x32, 0x44, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 'a', 0, 0, 1, 0, 1}
		done := make(chan bool, 1)
		go func() {
			c, e := proxy.Accept()
			if e != nil {
				done <- false
				return
			}
			defer c.Close()
			c.SetDeadline(time.Now().Add(2 * time.Second))
			buf := make([]byte, 10)
			if _, e = io.ReadFull(c, buf[:3]); e != nil || !bytes.Equal(buf[:3], []byte{5, 1, 0}) {
				done <- false
				return
			}
			c.Write([]byte{5, 0})
			if _, e = io.ReadFull(c, buf); e != nil || !bytes.Equal(buf, []byte{5, 1, 0, 1, 192, 0, 2, 1, 0, 53}) {
				done <- false
				return
			}
			c.Write([]byte{5, 0, 0, 1, 127, 0, 0, 1, 0, 1})
			msg := dnsFrame(c)
			if !bytes.Equal(query, msg) {
				done <- false
				return
			}
			msg[2] |= 128
			if mismatch {
				msg[0]++
			}
			done <- writeDNS(c, msg) == nil
		}()
		r := dnsExchange(proxy.Addr().String(), netip.MustParseAddrPort("192.0.2.1:53"), query)
		if !<-done || (r == nil) != mismatch {
			t.Fatal("unexpected DNS relay response")
		}
	}
}
