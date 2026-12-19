package main

import (
	"context"
	"encoding/json"
	"testing"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/tunnel"
)

type testS5Members struct {
	provider.ProxyProvider
	members []constant.Proxy
}

func (p testS5Members) Version() uint32           { return 1 }
func (p testS5Members) Proxies() []constant.Proxy { return p.members }
func (p testS5Members) Touch()                    {}

type testS5Leaf struct {
	*outbound.Base
	probes chan<- string
}

func (p testS5Leaf) DialContext(_ context.Context, m *constant.Metadata) (constant.Conn, error) {
	p.probes <- m.RemoteAddress()
	return nil, constant.ErrNotSupport
}

// Exercise the actual Mihomo selector and fallback while replacing every
// possible outbound with a non-network adapter, including the ordinary node.
func TestS5StoppedRoute(t *testing.T) {
	prevMode, prevConfig, prevRunning := tunnel.Mode(), currentConfig, isRunning
	prevProxies, prevProviders := tunnel.Proxies(), tunnel.Providers()
	defer func() {
		tunnel.SetMode(prevMode)
		tunnel.UpdateProxies(prevProxies, prevProviders)
		currentConfig, isRunning = prevConfig, prevRunning
	}()

	probes := make(chan string, 16)
	leaf := func(name string) constant.Proxy {
		return adapter.NewProxy(testS5Leaf{
			outbound.NewBase(outbound.BaseOption{Name: name, Type: constant.Hysteria2}), probes,
		})
	}
	a, b, ordinary := leaf("🔒 独享 · 一"), leaf("🔒 独享 · 二"), leaf("ordinary")
	members := func(nodes ...constant.Proxy) []provider.ProxyProvider {
		return []provider.ProxyProvider{testS5Members{members: nodes}}
	}
	fallback, err := outboundgroup.NewFallback(
		outboundgroup.GroupCommonOption{Name: "🔒 我的独享"}, outboundgroup.FallbackOption{}, nil, members(a, b))
	if err != nil {
		t.Fatal(err)
	}
	group := adapter.NewProxy(fallback)
	global, err := outboundgroup.NewSelector(outboundgroup.GroupCommonOption{Name: "GLOBAL"}, outboundgroup.SelectorOption{}, nil, members(ordinary, group))
	if err != nil {
		t.Fatal(err)
	}
	root := adapter.NewProxy(global)
	proxies := map[string]constant.Proxy{
		"GLOBAL": root, group.Name(): group, a.Name(): a, b.Name(): b, ordinary.Name(): ordinary,
	}
	tunnel.UpdateProxies(proxies, nil)
	tunnel.SetMode(tunnel.Global)
	currentConfig, isRunning = &config.Config{}, false
	r := s5ExitRequest{group.Name(), "203.0.113.42", []string{a.Name(), b.Name()}}
	data, err := json.Marshal(r)
	if err != nil {
		t.Fatal(err)
	}
	reject := func(reason string) {
		t.Helper()
		if handleVerifyS5Exit(string(data)) || len(probes) != 0 {
			t.Fatalf("unsafe route probed: %s", reason)
		}
	}
	reject("ordinary selection")
	global.ForceSet(group.Name())
	isRunning = true
	reject("listeners running")
	isRunning = false
	tunnel.SetMode(tunnel.Rule)
	reject("wrong mode")
	tunnel.SetMode(tunnel.Global)
	proxies[b.Name()] = leaf(b.Name())
	reject("shadowed member")
	proxies[b.Name()] = b

	if r.stoppedGlobal() != root || handleVerifyS5Exit(string(data)) {
		t.Fatal("route must resolve but unavailable mirrors cannot verify")
	}
	if len(probes) != 2 || <-probes != s5MirrorA+":443" || <-probes != s5MirrorB+":443" {
		t.Fatal("probes did not reach the selected fallback")
	}
}
