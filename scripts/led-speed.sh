#!/bin/sh
prev_wan=0
prev_lan=0

adjust() {
    led="/sys/class/leds/green:$1"
    dev=$(cat "$led/device_name" 2>/dev/null)
    [ -n "$dev" ] || return
    rx=$(cat "/sys/class/net/$dev/statistics/rx_packets" 2>/dev/null || echo 0)
    tx=$(cat "/sys/class/net/$dev/statistics/tx_packets" 2>/dev/null || echo 0)
    now=$((rx + tx))
    eval "prev=\$prev_$1; prev_$1=$now"
    pps=$((now - prev))

    if   [ "$pps" -lt 50 ];   then ms=300   # light: slow
    elif [ "$pps" -lt 500 ];  then ms=100
    elif [ "$pps" -lt 2000 ]; then ms=40
    else ms=20                              # heavy: fast
    fi

    [ "$(cat "$led/interval" 2>/dev/null)" != "$ms" ] && echo "$ms" > "$led/interval" 2>/dev/null
}

while true; do
    adjust wan
    adjust lan
    sleep 1
done
