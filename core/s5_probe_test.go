package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
)

type s5MockTransport func(*http.Request) (*http.Response, error)

func (f s5MockTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	return f(req)
}

func TestS5ExitMirrors(t *testing.T) {
	const expected = "203.0.113.42"
	for _, tc := range []struct {
		name string
		a, b string
		want bool
	}{
		{"agree", expected, expected + "\n", true},
		{"one offline", "", expected, true},
		{"disagree", expected, "198.51.100.2", false},
		{"first disagreement", "198.51.100.2", expected, false},
		{"unexpected ipv6", expected, "2001:db8::2", false},
		{"unavailable", "", "", false},
		{"malformed", "not an ip", "<html>redirect</html>", false},
		{"redirect", "redirect", "", false},
		{"oversize", strings.Repeat(" ", 80) + expected, "", false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			seen := map[string]bool{}
			transport := s5MockTransport(func(req *http.Request) (*http.Response, error) {
				host := req.URL.Host
				if req.Method != http.MethodGet || req.URL.Scheme != "https" ||
					req.URL.RequestURI() != "/" || (host != s5MirrorA && host != s5MirrorB) ||
					seen[host] || req.Header.Get("Authorization") != "" {
					t.Fatal("unexpected request")
				}
				seen[host] = true
				reply := tc.a
				if host == s5MirrorB {
					reply = tc.b
				}
				if reply == "" {
					return nil, errors.New("mirror offline")
				}
				res := &http.Response{
					StatusCode: http.StatusOK, Header: make(http.Header),
					Body: io.NopCloser(strings.NewReader(reply)),
				}
				if reply == "redirect" {
					res.StatusCode = http.StatusFound
					res.Header.Set("Location", "https://untrusted.invalid/")
				}
				return res, nil
			})
			got := probeS5Exit(context.Background(), transport, expected)
			if got != tc.want || (got && len(seen) != 2) {
				t.Fatalf("got %v, expected %v", got, tc.want)
			}
		})
	}
}

func TestS5ExitBindings(t *testing.T) {
	const group = "🔒 我的独享 · abcdef123456"
	const a, b = "🔒 独享 · 一", "🔒 独享 · 二"
	const ip = "203.0.113.42"
	encode := func(group, ip string, entries ...string) string {
		data, err := json.Marshal(s5ExitRequest{group, ip, entries})
		if err != nil {
			t.Fatal(err)
		}
		return string(data)
	}
	for _, bad := range []string{
		"", "{}", encode(group, ip, a), encode(group, ip, a, a),
		encode(group, ip, a, "DIRECT"), encode("GLOBAL", ip, a, b),
		encode(group, "127.0.0.1", a, b), encode(group, "10.0.0.1", a, b),
		encode(group, "https://untrusted.invalid", a, b),
	} {
		if _, ok := parseS5ExitRequest(bad); ok {
			t.Fatal("invalid binding accepted")
		}
	}
	r, ok := parseS5ExitRequest(encode(group, ip, a, b))
	if !ok || !r.acceptsChain([]string{a, group, "GLOBAL"}) || !r.acceptsChain([]string{b, group, "GLOBAL"}) {
		t.Fatal("valid fallback chain rejected")
	}
	for _, invalid := range [][]string{
		nil, {a}, {a, group}, {a, group, "Cloud"}, {"DIRECT", group, "GLOBAL"},
		{a, "other", "GLOBAL"}, {a, b, group, "GLOBAL"},
	} {
		if r.acceptsChain(invalid) {
			t.Fatal("invalid chain accepted")
		}
	}
}
