# On the router: every 3 s for 4 min: default route dev, vpncli state/lan, phone flows leaving by cable/SIM outside the tunnel.
for i in $(seq 1 80); do
 E=$(ip -4 -br addr show eth0.1 | awk '{print $3}' | cut -d/ -f1); S=$(ip -4 -br addr show ccinet0 | awk '{print $3}' | cut -d/ -f1)
 st=$(sh /usr/sbin/vpncli.sh status | grep -E '^(state|lan)=' | cut -d= -f2 | tr '\n' /)
 lk=$(grep "src=192.168.1.208 " /proc/net/nf_conntrack | grep -v "dst=192.168.1.1 " | grep -cE "dst=(${E:-x}|${S:-x}) ")
 echo "$(date +%T) def=$(ip route show default | head -1 | awk '{print $5}') vpn=$st leak_flows=$lk rej=$(iptables -vnL VPNCLI_FWD | awk '/REJECT/{print $1}')"
 sleep 3
done > /tmp/vpnwan.log 2>&1
