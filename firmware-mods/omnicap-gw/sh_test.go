package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestShWaitsForXtablesLock(t *testing.T) {
	dir := t.TempDir()
	for _, n := range []string{"iptables", "ip6tables", "tc"} {
		if err := os.WriteFile(filepath.Join(dir, n), []byte("#!/bin/sh\necho \"$*\"\n"), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", dir)
	for name, want := range map[string]string{"iptables": "-w -S FORWARD\n", "ip6tables": "-w -S FORWARD\n", "tc": "-S FORWARD\n"} {
		if got, err := sh(name, "-S", "FORWARD"); err != nil || got != want {
			t.Errorf("%s: got %q, %v; want %q", name, got, err, want)
		}
	}
}

// A chain left half-filled by a failed setup must count as missing, so ensureFirewall re-applies it.
func TestChainsCompleteNeedsLastRule(t *testing.T) {
	dir := t.TempDir()
	// fake iptables/ip6tables: "-w -t <table> -S <chain>" prints the file <name>.<table>.<chain>
	for _, n := range []string{"iptables", "ip6tables"} {
		if err := os.WriteFile(filepath.Join(dir, n), []byte("#!/bin/sh\n/bin/cat \"$0.$3.$5\" 2>/dev/null\n"), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", dir)
	put := func(f, body string) {
		if err := os.WriteFile(filepath.Join(dir, f), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	put("iptables.filter.OCGW_FWD", "-A OCGW_FWD -o br-lan -j RETURN\n-A OCGW_FWD -j REJECT --reject-with icmp-port-unreachable\n")
	put("ip6tables.filter.OCGW_FWD", "-A OCGW_FWD -j REJECT --reject-with icmp6-adm-prohibited\n")
	put("iptables.nat.OCGW_NAT", "-A OCGW_NAT -p tcp -m tcp --dport 80 -j REDIRECT --to-ports 8002\n")
	put("iptables.filter.OCGW_IN", "-A OCGW_IN -j REJECT --reject-with icmp-port-unreachable\n")
	put("ip6tables.filter.OCGW_IN", "-A OCGW_IN -j REJECT --reject-with icmp6-port-unreachable\n")
	g := &Gateway{cfg: &Config{ListenPort: 8002}}
	if !g.chainsComplete() {
		t.Fatal("complete chains reported incomplete")
	}
	put("iptables.filter.OCGW_FWD", "-A OCGW_FWD -o br-lan -j RETURN\n") // setup stopped after the first rule
	if g.chainsComplete() {
		t.Fatal("half-filled OCGW_FWD reported complete")
	}
}

// A rebuild that fails halfway must leave the LAN closed (OCGW_DOWN in FORWARD), not open.
func TestSetupFirewallFailsClosed(t *testing.T) {
	dir := t.TempDir()
	log := filepath.Join(dir, "calls")
	// every tool logs its call; iptables fails on the auth RETURN of OCGW_FWD, as the xtables lock did
	fake := "#!/bin/sh\necho \"$(/usr/bin/basename $0) $*\" >> " + log + "\n" +
		"case \"$*\" in *'-A OCGW_FWD -m set --match-set ocgw_auth'*) exit 4;; *' -C '*) exit 1;; esac\n"
	for _, n := range []string{"iptables", "ip6tables", "ipset", "ebtables", "tc"} {
		if err := os.WriteFile(filepath.Join(dir, n), []byte(fake), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", dir)
	g := &Gateway{cfg: &Config{LanIf: "br-lan", RouterIP: "192.168.1.1", ListenPort: 8002}}
	if err := g.setupFirewall(); err == nil {
		t.Fatal("setup reported success")
	}
	b, _ := os.ReadFile(log)
	calls := string(b)
	if !strings.Contains(calls, "iptables -w -I FORWARD 1 -i br-lan -j OCGW_DOWN") {
		t.Error("LAN not blocked before the rebuild")
	}
	if strings.Contains(calls, "-D FORWARD -i br-lan -j OCGW_DOWN") {
		t.Error("block lifted although the setup failed")
	}
}
