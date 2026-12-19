package main

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"testing"

	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/transport/socks5"
)

func TestPersonalProbeIssue(t *testing.T) {
	const name = "自带 S5 · 路径 1"
	for _, tc := range []struct {
		err  error
		code string
	}{
		{outbound.ErrPersonalSecure, "secure"},
		{outbound.ErrPersonalPlain, "plain"},
		{fmt.Errorf("%w: %w", outbound.ErrPersonalHello, socks5.ErrAuth), "auth"},
		{fmt.Errorf("%w: rejected username/password", outbound.ErrPersonalHello), "auth"},
		{fmt.Errorf("%w: EOF", outbound.ErrPersonalHello), "protocol"},
		{fmt.Errorf("%w: secret", outbound.ErrPersonalTLS), "tls"},
		{outbound.ErrPersonalDial, "dial"},
		{&url.Error{Op: "GET", URL: "private", Err: errors.New("failure")}, "target"},
		{context.DeadlineExceeded, "timeout"},
		{errors.New("do not disclose"), "unknown"},
	} {
		if personalProbeIssue(name, tc.err) != tc.code || personalProbeIssue("regular", tc.err) != "" {
			t.Fatalf("classification %q", tc.code)
		}
	}
}
