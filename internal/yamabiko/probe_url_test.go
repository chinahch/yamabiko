// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package yamabiko

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/AFK-in-RL/tsubasa/relay"
	"github.com/AFK-in-RL/tsubasa/subscribe"
)

func TestProbeNodeURL(t *testing.T) {
	// Local HTTP 204 target recording requests to verify keep-alive reuse.
	var mu sync.Mutex
	var remoteAddrs []string
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		remoteAddrs = append(remoteAddrs, r.RemoteAddr)
		mu.Unlock()
		w.WriteHeader(http.StatusNoContent)
	}))
	defer ts.Close()

	// Local relay.Server with custom Dial permitting loopback for test isolation.
	pc, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 0})
	if err != nil {
		t.Fatalf("listen udp: %v", err)
	}
	defer pc.Close()

	const pw = "test-probe-password-12345"
	srvCfg := relay.Config{
		PSK:     pskFor(pw),
		MaxWire: 1452,
		Streams: true,
		Dial:    (&net.Dialer{}).DialContext,
	}
	srv := relay.NewServer(pc, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 9}, srvCfg)
	srvCtx, srvCancel := context.WithCancel(context.Background())
	defer srvCancel()
	go func() { _ = srv.Run(srvCtx) }()

	node := subscribe.Node{
		Name:      "TestNode",
		Server:    pc.LocalAddr().String(),
		Password:  pw,
		Transport: "udp",
	}
	cfg := fmt.Sprintf("tun-addr = \"10.9.0.2/24\"\nnodes = [%q]\n", node.URI())

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	rtt, err := ProbeNodeURL(ctx, cfg, "TestNode", ts.URL)
	if err != nil {
		t.Fatalf("ProbeNodeURL failed: %v", err)
	}
	if rtt < 1 {
		t.Fatalf("expected rtt >= 1ms, got %d", rtt)
	}
	mu.Lock()
	addrs := append([]string(nil), remoteAddrs...)
	mu.Unlock()
	if len(addrs) != 2 {
		t.Fatalf("expected 2 requests (warm-up + measured), got %d: %v", len(addrs), addrs)
	}
	if addrs[0] != addrs[1] {
		t.Fatalf("expected keep-alive TCP connection reuse, got %v", addrs)
	}
	t.Logf("ProbeNodeURL succeeded: %d ms (reused %s)", rtt, addrs[0])

	// Closed local port should return an error promptly.
	deadPC, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 0})
	if err != nil {
		t.Fatalf("listen dead udp: %v", err)
	}
	deadAddr := deadPC.LocalAddr().String()
	_ = deadPC.Close()

	deadNode := subscribe.Node{
		Name:      "DeadNode",
		Server:    deadAddr,
		Password:  pw,
		Transport: "udp",
	}
	deadCfg := fmt.Sprintf("tun-addr = \"10.9.0.2/24\"\nnodes = [%q]\n", deadNode.URI())
	deadCtx, deadCancel := context.WithTimeout(context.Background(), 800*time.Millisecond)
	defer deadCancel()
	if _, err := ProbeNodeURL(deadCtx, deadCfg, "DeadNode", ts.URL); err == nil {
		t.Fatal("expected error probing closed UDP port, got nil")
	}
}
