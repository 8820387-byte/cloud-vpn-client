package main

import (
	"context"
	"errors"
	"net"
	"net/url"
	"strings"

	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/transport/socks5"
)

// Only return a closed set of diagnostic codes over IPC. Never forward a
// server message, user-supplied identifier, endpoint or original error.
func personalProbeIssue(name string, err error) string {
	if !strings.HasPrefix(name, "自带 S5 · ") {
		return ""
	}
	var timeout net.Error
	var target *url.Error
	switch {
	case errors.Is(err, outbound.ErrPersonalSecure):
		return "secure"
	case errors.Is(err, outbound.ErrPersonalPlain):
		return "plain"
	case errors.Is(err, outbound.ErrPersonalTLS):
		return "tls"
	case errors.Is(err, context.DeadlineExceeded) || errors.As(err, &timeout) && timeout.Timeout():
		return "timeout"
	case errors.Is(err, outbound.ErrPersonalHello):
		if errors.Is(err, socks5.ErrAuth) || strings.Contains(err.Error(), "rejected username/password") || strings.Contains(err.Error(), "SOCKS need auth") {
			return "auth"
		}
		return "protocol"
	case errors.Is(err, outbound.ErrPersonalDial):
		return "dial"
	case errors.As(err, &target):
		return "target"
	default:
		return "unknown"
	}
}
