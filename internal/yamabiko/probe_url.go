// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package yamabiko

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/AFK-in-RL/tsubasa/conf"
	"github.com/AFK-in-RL/tsubasa/relay"
)

// DefaultURLTestTarget is the Cloudflare 204 endpoint used for true end-to-end
// proxy latency tests (matching Shadowrocket / Mihomo URL-Test semantics).
const DefaultURLTestTarget = "http://cp.cloudflare.com/generate_204"

// probePacketIO is a minimal relay.PacketIO implementation that carries no TUN
// packets so a short-lived relay.Client can open TCP streams for URL probing.
type probePacketIO struct {
	once sync.Once
	done chan struct{}
}

func newProbePacketIO() *probePacketIO {
	return &probePacketIO{done: make(chan struct{})}
}

func (p *probePacketIO) ReadPacket() ([]byte, error) {
	<-p.done
	return nil, relay.ErrNoPacket
}

func (p *probePacketIO) WakeRead() {
	p.once.Do(func() { close(p.done) })
}

func (p *probePacketIO) WritePacket([]byte) error { return nil }

func (p *probePacketIO) Close() error {
	p.WakeRead()
	return nil
}

// ProbeNodeURL measures real end-to-end HTTP latency (default
// DefaultURLTestTarget) through the named node in configText, opening a
// temporary Tsubasa stream session so any landing/exit proxy latency is
// included in the measured RTT.
func ProbeNodeURL(ctx context.Context, configText, nodeName, rawURL string) (int64, error) {
	d, err := conf.Parse([]byte(configText))
	if err != nil {
		return 0, fmt.Errorf("parse config: %w", err)
	}
	targets, valid, err := checkTargets(d)
	if err != nil {
		return 0, err
	}
	overUDP(targets)

	idx := -1
	for i, n := range targets {
		if valid[i] && n.Name == nodeName {
			idx = i
			break
		}
	}
	if idx < 0 {
		return 0, fmt.Errorf("unknown node %q", nodeName)
	}
	n := targets[idx]

	testURL := strings.TrimSpace(rawURL)
	if testURL == "" {
		testURL = DefaultURLTestTarget
	}
	parsed, err := url.Parse(testURL)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") || parsed.Host == "" {
		return 0, fmt.Errorf("invalid test URL %q", testURL)
	}
	port := parsed.Port()
	if port == "" {
		if parsed.Scheme == "https" {
			port = "443"
		} else {
			port = "80"
		}
	}
	targetAddr := net.JoinHostPort(parsed.Hostname(), port)

	host, srvPortStr, err := net.SplitHostPort(n.Server)
	if err != nil {
		return 0, fmt.Errorf("invalid server %q: %w", n.Server, err)
	}
	srvPort, err := net.LookupPort("udp", srvPortStr)
	if err != nil {
		return 0, fmt.Errorf("invalid server port %q: %w", srvPortStr, err)
	}
	var srvIP netip.Addr
	if ip, parseErr := netip.ParseAddr(host); parseErr == nil {
		srvIP = ip.Unmap()
	} else {
		ips, lookupErr := lookupServer(ctx, host)
		if lookupErr != nil || len(ips) == 0 {
			return 0, fmt.Errorf("resolve %q: %w", host, lookupErr)
		}
		srvIP = first4(ips)
	}
	udpAddr := &net.UDPAddr{IP: srvIP.AsSlice(), Port: srvPort}

	password := n.Password
	if password == "" {
		password = configPassword(d)
	}
	if password == "" {
		return 0, errors.New("node has no password")
	}

	var hellos relay.Hellos
	var sites relay.Sites
	pcfg := relay.Config{
		PSK:              pskFor(password),
		MaxWire:          1452,
		Obfs:             n.Obfs,
		ObfsPrefix:       n.ObfsPrefix,
		Control:          probeControl,
		Hellos:           &hellos,
		Sites:            &sites,
		Also:             n.Ways(),
		Transport:        relayTransportForYamabiko(n.Transport),
		StreamSendBuffer: 64 * 1024,
		StreamSendTotal:  256 * 1024,
	}
	if n.Look != "" {
		pcfg.Look = n.Look
		pcfg.LookName = n.SNI
		pcfg.Obfs = false
		pcfg.TwoKeys = n.Hello == "browser"
	}
	baseTunPrefix, _ := tunAddrs(d)
	nodePfx := nodeTunPrefix(baseTunPrefix, targets, n.Name)
	if nodePfx.IsValid() {
		pcfg.Inner = []netip.Prefix{netip.PrefixFrom(nodePfx.Addr(), nodePfx.Addr().BitLen())}
	}

	app := newProbePacketIO()
	var cli *relay.Client
	if n.Via != "" {
		hop, inner := pcfg, pcfg
		hop.PSK = pskFor(n.Via)
		inner.MaxWire, _ = relay.CarriedSizes(pcfg.MostUp())
		cli = relay.NewCarriedClientVia(app, []*net.UDPAddr{udpAddr}, hop, inner, 0)
	} else {
		cli = relay.NewPacketClient(app, []*net.UDPAddr{udpAddr}, pcfg, 0)
	}

	var transport *http.Transport
	runCtx, cancel := context.WithCancel(ctx)
	defer func() {
		if transport != nil {
			transport.CloseIdleConnections()
		}
		cancel()
		_ = app.Close()
		cli.Wait()
	}()

	if err := cli.Start(runCtx); err != nil {
		return 0, err
	}
	if !cli.StreamsAvailable() {
		return 0, errors.New("server does not support streams for URL test")
	}

	transport = &http.Transport{
		DisableKeepAlives:   false,
		MaxIdleConns:        2,
		MaxIdleConnsPerHost: 2,
		ForceAttemptHTTP2:   false,
		DialContext: func(dctx context.Context, network, addr string) (net.Conn, error) {
			return cli.OpenStream(targetAddr)
		},
	}
	httpClient := &http.Client{Transport: transport}

	// Request #1: warm up DNS, TCP handshake, and any landing proxy handshake
	// so the measured RTT below matches NekoBox/Shadowrocket/Mihomo keep-alive RTT.
	req1, err := http.NewRequestWithContext(runCtx, http.MethodGet, testURL, nil)
	if err != nil {
		return 0, err
	}
	req1.Header.Set("User-Agent", "Yamabiko/1.0")
	req1.Header.Set("Connection", "keep-alive")
	resp1, err := httpClient.Do(req1)
	if err != nil {
		return 0, err
	}
	_, _ = io.Copy(io.Discard, resp1.Body)
	_ = resp1.Body.Close()
	if resp1.StatusCode < 200 || resp1.StatusCode >= 400 {
		return 0, fmt.Errorf("unexpected HTTP status %d", resp1.StatusCode)
	}

	// Request #2: measure true 1x end-to-end RTT over the reused TCP connection.
	req2, err := http.NewRequestWithContext(runCtx, http.MethodGet, testURL, nil)
	if err != nil {
		return 0, err
	}
	req2.Header.Set("User-Agent", "Yamabiko/1.0")

	t0 := time.Now()
	resp2, err := httpClient.Do(req2)
	if err != nil {
		return 0, err
	}
	_, _ = io.Copy(io.Discard, resp2.Body)
	_ = resp2.Body.Close()

	if resp2.StatusCode < 200 || resp2.StatusCode >= 400 {
		return 0, fmt.Errorf("unexpected HTTP status %d", resp2.StatusCode)
	}
	rtt := time.Since(t0).Milliseconds()
	if rtt < 1 {
		rtt = 1
	}
	return rtt, nil
}
