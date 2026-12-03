package main

import "testing"

func TestPickExitIf(t *testing.T) {
	has := func(names ...string) func(string) bool {
		return func(n string) bool {
			for _, x := range names {
				if x == n {
					return true
				}
			}
			return false
		}
	}
	mobile := "default dev ccinet0 scope link \n"
	wifi := "default via 192.168.43.1 dev wlan0-1 proto static metric 10 \ndefault dev ccinet0 metric 20\n"
	for _, c := range []struct {
		name, file, routes, prev string
		exists                   func(string) bool
		want                     string
	}{
		{"vpn up", "tun1\n", mobile, "ccinet0", has("tun1"), "tun1"},
		{"wireguard", "wgcli", wifi, "ccinet0", has("wgcli"), "wgcli"},
		{"file but device gone", "tun1\n", mobile, "tun1", has(), "ccinet0"},
		{"no file, mobile", "", mobile, "tun1", has("tun1"), "ccinet0"},
		{"no file, wifi wan first", "", wifi, "ccinet0", has(), "wlan0-1"},
		{"two names", "tun1 wgcli\n", mobile, "x", has("tun1", "wgcli"), "ccinet0"},
		{"bad name", "../etc\n", mobile, "x", func(string) bool { return true }, "ccinet0"},
		{"wildcard", "tun+\n", mobile, "x", func(string) bool { return true }, "ccinet0"},
		{"option name", "-j\n", mobile, "x", func(string) bool { return true }, "ccinet0"},
		{"no route, keep", "", "", "ccinet0", has(), "ccinet0"},
		{"no route, keep tunnel", "", "", "tun1", has(), "tun1"},
		{"route without dev", "", "default via 10.0.0.1\n", "eth0.1", has(), "eth0.1"},
	} {
		if got := pickExitIf(c.file, c.routes, c.prev, c.exists); got != c.want {
			t.Errorf("%s: got %q want %q", c.name, got, c.want)
		}
	}
}
