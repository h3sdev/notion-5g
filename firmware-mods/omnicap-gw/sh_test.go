package main

import (
	"os"
	"path/filepath"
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
