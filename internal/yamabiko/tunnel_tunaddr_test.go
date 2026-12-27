// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package yamabiko

import (
	"context"
	"net/netip"
	"sync/atomic"
	"testing"

	"github.com/AFK-in-RL/tsubasa/subscribe"
)

func TestNodeTunPrefix(t *testing.T) {
	base := netip.MustParsePrefix("10.9.0.102/24")
	nodes := []subscribe.Node{
		{Name: "primary", IP: "10.9.0.102/24"},
		{Name: "secondary", IP: "10.25.0.102/24"},
		{Name: "no-ip"},
		{Name: "bad-ip", IP: "not-a-prefix"},
		{Name: "network-ip", IP: "10.26.0.0/24"},
	}

	cases := []struct {
		name string
		want string
	}{
		{"primary", "10.9.0.102/24"},
		{"secondary", "10.25.0.102/24"},
		{"no-ip", "10.9.0.102/24"},
		{"bad-ip", "10.9.0.102/24"},
		{"network-ip", "10.9.0.102/24"},
		{"missing", "10.9.0.102/24"},
	}
	for _, tc := range cases {
		got := nodeTunPrefix(base, nodes, tc.name)
		if got.String() != tc.want {
			t.Errorf("nodeTunPrefix(%q) = %s, want %s", tc.name, got, tc.want)
		}
	}
}

func TestDynamicTunOwnPrefix(t *testing.T) {
	sr := newStreamRouter(nil, true, false)
	sr.setOwn(netip.MustParsePrefix("10.9.0.102/24"))
	if got := sr.ownPrefix(); got.String() != "10.9.0.0/24" {
		t.Fatalf("ownPrefix = %s, want 10.9.0.0/24", got)
	}

	sr.setOwn(netip.MustParsePrefix("10.25.0.102/24"))
	if got := sr.ownPrefix(); got.String() != "10.25.0.0/24" {
		t.Fatalf("updated ownPrefix = %s, want 10.25.0.0/24", got)
	}

	var ownDyn atomic.Pointer[netip.Prefix]
	p1 := netip.MustParsePrefix("10.9.0.0/24")
	ownDyn.Store(&p1)
	lo := linkOnly{own: p1, ownDyn: &ownDyn}

	pktBcast9 := make([]byte, 20)
	pktBcast9[0] = 0x45
	copy(pktBcast9[16:20], []byte{10, 9, 0, 255})
	if lo.RouteOutbound(pktBcast9) {
		t.Fatalf("expected 10.9.0.255 broadcast dropped")
	}

	p2 := netip.MustParsePrefix("10.25.0.0/24")
	ownDyn.Store(&p2)
	pktBcast25 := make([]byte, 20)
	pktBcast25[0] = 0x45
	copy(pktBcast25[16:20], []byte{10, 25, 0, 255})
	if lo.RouteOutbound(pktBcast25) {
		t.Fatalf("expected 10.25.0.255 broadcast dropped after switch")
	}
	if !lo.RouteOutbound(pktBcast9) {
		t.Fatalf("expected 10.9.0.255 allowed as non-link after switching to 10.25.0.0/24")
	}
}

func TestOriginatorSlotSwitch(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	slot, err := newOriginatorSlot(ctx, 1380, netip.MustParseAddr("10.9.0.102"), func([]byte) error { return nil })
	if err != nil {
		t.Fatalf("newOriginatorSlot: %v", err)
	}
	defer slot.Close()

	if err := slot.SetAddr(netip.MustParseAddr("10.9.0.102")); err != nil {
		t.Fatalf("same SetAddr: %v", err)
	}
	if err := slot.SetAddr(netip.MustParseAddr("10.25.0.102")); err != nil {
		t.Fatalf("switch SetAddr: %v", err)
	}
	if got := slot.addr.String(); got != "10.25.0.102" {
		t.Fatalf("slot.addr = %s, want 10.25.0.102", got)
	}
}
