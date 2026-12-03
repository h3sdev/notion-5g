package main

import (
	"log"
	"os"
	"strings"
)

// Upload shaping goes on the interface LAN traffic leaves through: the outbound VPN tunnel while vpncli
// routes the LAN through it (it writes the name to exitIfFile), else the main-table default route (mobile,
// Ethernet or Wi-Fi WAN). See firmware-mods/vpncli/DESIGN.md section 7.
const exitIfFile = "/var/run/vpncli.exitif"

// pickExitIf: file = content of exitIfFile, routes = `ip -4 route show default`, prev = interface in use.
func pickExitIf(file, routes, prev string, exists func(string) bool) string {
	if f := strings.Fields(file); len(f) == 1 && !strings.HasSuffix(f[0], "+") && validIface(f[0]) && exists(f[0]) {
		return f[0]
	}
	for _, l := range strings.Split(routes, "\n") {
		f := strings.Fields(l)
		if len(f) == 0 || f[0] != "default" {
			continue
		}
		for i := 1; i+1 < len(f); i++ {
			if f[i] == "dev" && !strings.HasSuffix(f[i+1], "+") && validIface(f[i+1]) {
				return f[i+1]
			}
		}
		break
	}
	return prev
}

func currentExitIf(prev string) string {
	file, _ := os.ReadFile(exitIfFile)
	routes, err := sh("ip", "-4", "route", "show", "default")
	if err != nil {
		routes = ""
	}
	return pickExitIf(string(file), routes, prev, func(n string) bool {
		_, err := os.Stat("/sys/class/net/" + n)
		return err == nil
	})
}

// syncExitIf moves the upload classes when the exit interface changed, or puts them back when it lost its
// HTB root (tun1/wgcli recreated under the same name). Every tick and on /admin/reapply.
func (g *Gateway) syncExitIf() {
	g.mu.Lock()
	defer g.mu.Unlock()
	old := g.cfg.WanIf
	dev := currentExitIf(old)
	var up []*Session
	for _, s := range g.sessions {
		if s.UpKbit > 0 {
			up = append(up, s)
		}
	}
	if dev == old && (len(up) == 0 || htbRoot(dev, false) != "") {
		return
	}
	log.Printf("upload shaping: %s -> %s (%d sessions)", old, dev, len(up))
	g.cfg.WanIf = dev
	for _, s := range up {
		upShaping(s, old, false) // old may be gone: errors ignored
		upShaping(s, dev, true)
	}
}
