# Starts (detached) a 30-minute log of WAN carrier, default route and mwan3 states every 3 s into /tmp/failwatch.log.
( trap "" HUP INT TERM
  for i in $(seq 1 900); do
    echo "$(date +%T) carrier=$(cat /sys/class/net/eth0.1/carrier 2>/dev/null) def=$(ip route show default | head -1 | awk '{print $5}') $(mwan3 status 2>/dev/null | grep -oE 'interface (wan|wan0) is [a-z]+' | awk '{print $2"="$4}' | tr '\n' ' ')"
    sleep 2
  done > /tmp/failwatch.log 2>&1 ) </dev/null >/dev/null 2>&1 &
sleep 4; tail -1 /tmp/failwatch.log
