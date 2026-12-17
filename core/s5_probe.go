package main

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/netip"
	"strings"
	"time"
)

const (
	s5MirrorA = "api.ipify.org"
	s5MirrorB = "checkip.amazonaws.com"
)

type s5ExitRequest struct {
	Group      string   `json:"group"`
	ExpectedIP string   `json:"expected_ip"`
	Entries    []string `json:"entries"`
}

// IPC supplies the authorized candidates, never a URL, port or outbound proxy.
func parseS5ExitRequest(data string) (r s5ExitRequest, ok bool) {
	if len(data) > 32*1024 || json.Unmarshal([]byte(data), &r) != nil ||
		!strings.HasPrefix(r.Group, "🔒 我的独享") || len(r.Entries) < 2 {
		return r, false
	}
	ip, err := netip.ParseAddr(r.ExpectedIP)
	if err != nil || !ip.Is4() || !ip.IsGlobalUnicast() || ip.IsPrivate() {
		return r, false
	}
	seen := make(map[string]bool)
	for _, name := range r.Entries {
		if !strings.HasPrefix(name, "🔒 独享 · ") || seen[name] {
			return r, false
		}
		seen[name] = true
	}
	return r, true
}

func (r s5ExitRequest) acceptsChain(chain []string) bool {
	if len(chain) != 3 || chain[1] != r.Group || chain[2] != "GLOBAL" {
		return false
	}
	for _, name := range r.Entries {
		if name == chain[0] {
			return true
		}
	}
	return false
}

// An unavailable mirror is tolerable. Every valid observation must agree.
// The transport is supplied by the core and cannot fall back to a direct dial.
func probeS5Exit(ctx context.Context, transport http.RoundTripper, expected string) bool {
	if transport == nil {
		return false
	}
	client := &http.Client{
		Transport: transport,
		Timeout:   5 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	defer client.CloseIdleConnections()
	matched := false
	for _, host := range []string{s5MirrorA, s5MirrorB} {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, "https://"+host+"/", nil)
		if err != nil {
			return false
		}
		req.Header.Set("Cache-Control", "no-cache, no-store")
		resp, err := client.Do(req)
		if err != nil {
			continue
		}
		data, readErr := io.ReadAll(io.LimitReader(resp.Body, 65))
		resp.Body.Close()
		if resp.StatusCode != http.StatusOK || readErr != nil || len(data) > 64 {
			continue
		}
		observed, err := netip.ParseAddr(strings.TrimSpace(string(data)))
		if err != nil {
			continue
		}
		if observed.String() != expected {
			return false
		}
		matched = true
	}
	return matched && ctx.Err() == nil
}
