package main

import (
	"context"
	"errors"
	"net"
	"net/http"
	"sync/atomic"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

// Caller holds runLock. Inspect the selector used by tunnel routing itself,
// not the flattened provider map, where a duplicate name could shadow it.
func (r s5ExitRequest) stoppedGlobal() *adapter.Proxy {
	if isRunning || currentConfig == nil || tunnel.Mode() != tunnel.Global {
		return nil
	}
	proxies := tunnel.Proxies()
	root, ok := proxies["GLOBAL"].(*adapter.Proxy)
	if !ok {
		return nil
	}
	selector, ok := root.ProxyAdapter.(*outboundgroup.Selector)
	if !ok || selector.Now() != r.Group {
		return nil
	}
	group, ok := selector.Unwrap(nil, false).(*adapter.Proxy)
	if !ok || group != proxies[r.Group] {
		return nil
	}
	fallback, ok := group.ProxyAdapter.(*outboundgroup.Fallback)
	if !ok {
		return nil
	}
	leaves := fallback.GetProxies(false)
	if len(leaves) != len(r.Entries) {
		return nil
	}
	allowed := make(map[string]bool, len(r.Entries))
	for _, name := range r.Entries {
		allowed[name] = true
	}
	for _, leaf := range leaves {
		if leaf == nil || !allowed[leaf.Name()] || leaf.Type() != constant.Hysteria2 || proxies[leaf.Name()] != leaf {
			return nil
		}
		delete(allowed, leaf.Name())
	}
	return root
}

func handleVerifyS5Exit(data string) bool {
	r, ok := parseS5ExitRequest(data)
	if !ok || !runLock.TryLock() {
		return false
	}
	root := r.stoppedGlobal()
	runLock.Unlock()
	if root == nil {
		return false
	}

	ctx, cancel := context.WithTimeout(context.Background(), 11*time.Second)
	defer cancel()
	var changed atomic.Bool
	errRoute := errors.New("exclusive route unavailable")
	transport := &http.Transport{
		DisableKeepAlives:      true,
		DisableCompression:     true,
		MaxResponseHeaderBytes: 8192,
		TLSHandshakeTimeout:    4 * time.Second,
		DialContext: func(_ context.Context, network, addr string) (net.Conn, error) {
			host, port, err := net.SplitHostPort(addr)
			if err != nil || network != "tcp" || port != "443" || (host != s5MirrorA && host != s5MirrorB) || !runLock.TryLock() {
				changed.Store(true)
				return nil, errRoute
			}
			defer runLock.Unlock()
			if ctx.Err() != nil || r.stoppedGlobal() != root {
				changed.Store(true)
				return nil, errRoute
			}
			// Open only the two verification sockets. Never start a listener,
			// TUN, or the OS proxy to check an unverified post-upgrade route.
			dialCtx, stop := context.WithTimeout(ctx, 4*time.Second)
			defer stop()
			conn, err := root.DialContext(dialCtx, &constant.Metadata{
				NetWork: constant.TCP, Type: constant.HTTPS, Host: host, DstPort: 443,
			})
			if err != nil {
				return nil, err
			}
			if !r.acceptsChain(conn.Chains()) {
				changed.Store(true)
				conn.Close()
				return nil, errRoute
			}
			return conn, nil
		},
	}
	if !probeS5Exit(ctx, transport, r.ExpectedIP) || changed.Load() || !runLock.TryLock() {
		return false
	}
	defer runLock.Unlock()
	return r.stoppedGlobal() == root
}
