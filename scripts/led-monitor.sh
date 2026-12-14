#!/bin/sh

WAN_PHYS_DEV="eth1"
LAN_PORTS="lan1 lan2 lan3"

LED_WAN_G="/sys/class/leds/green:wan"
LED_WAN_R="/sys/class/leds/red:wan"
LED_LAN="/sys/class/leds/green:lan"
LED_WLAN="/sys/class/leds/green:wlan"

PING_HOSTS="1.1.1.1 8.8.8.8 9.9.9.9 208.67.222.222 1.0.0.1"
WAN_INTERVAL=2
FAIL_THRESHOLD=2

enable_netdev_blink() {
    led="$1"
    dev="$2"
    [ -z "$dev" ] && return

    if ! grep -q '\[netdev\]' "$led/trigger" 2>/dev/null; then
        echo "netdev" > "$led/trigger" 2>/dev/null
    fi

    # Fallback to solid ON if kmod-ledtrig-netdev is unavailable
    if ! grep -q '\[netdev\]' "$led/trigger" 2>/dev/null; then
        echo "none" > "$led/trigger" 2>/dev/null
        echo 1 > "$led/brightness" 2>/dev/null
        return
    fi

    if [ "$(cat "$led/device_name" 2>/dev/null)" != "$dev" ]; then
        echo "$dev" > "$led/device_name" 2>/dev/null
    fi
    [ "$(cat "$led/link" 2>/dev/null)" != "1" ] && echo 1 > "$led/link" 2>/dev/null
    [ "$(cat "$led/tx" 2>/dev/null)" != "1" ] && echo 1 > "$led/tx" 2>/dev/null
    [ "$(cat "$led/rx" 2>/dev/null)" != "1" ] && echo 1 > "$led/rx" 2>/dev/null
}

disable_led() {
    led="$1"
    if ! grep -q '\[none\]' "$led/trigger" 2>/dev/null; then
        echo "none" > "$led/trigger" 2>/dev/null
    fi
    echo 0 > "$led/brightness" 2>/dev/null
}

set_solid_led() {
    led="$1"
    val="$2"
    if ! grep -q '\[none\]' "$led/trigger" 2>/dev/null; then
        echo "none" > "$led/trigger" 2>/dev/null
    fi
    echo "$val" > "$led/brightness" 2>/dev/null
}

set_wan_state() {
    state="$1"
    wan_dev="$2"
    case "$state" in
        up)
            set_solid_led "$LED_WAN_R" 0
            enable_netdev_blink "$LED_WAN_G" "${wan_dev:-$WAN_PHYS_DEV}"
            ;;
        down)
            disable_led "$LED_WAN_G"
            set_solid_led "$LED_WAN_R" 1
            ;;
        unplugged)
            disable_led "$LED_WAN_G"
            disable_led "$LED_WAN_R"
            ;;
    esac
}

LAN_STATS_DIR="/tmp/lan-stats.$$"
mkdir -p "$LAN_STATS_DIR"

update_lan_led() {
    first_up=""
    active_port=""
    cur_dev=$(cat "$LED_LAN/device_name" 2>/dev/null)
    cur_still_up=0

    for port in $LAN_PORTS; do
        if [ "$(cat "/sys/class/net/$port/carrier" 2>/dev/null)" = "1" ]; then
            [ -z "$first_up" ] && first_up="$port"
            [ "$port" = "$cur_dev" ] && cur_still_up=1

            rx=$(cat "/sys/class/net/$port/statistics/rx_packets" 2>/dev/null || echo 0)
            tx=$(cat "/sys/class/net/$port/statistics/tx_packets" 2>/dev/null || echo 0)
            now=$((rx + tx))
            prev=$(cat "$LAN_STATS_DIR/$port" 2>/dev/null || echo "$now")
            echo "$now" > "$LAN_STATS_DIR/$port"

            if [ "$now" != "$prev" ] && [ -z "$active_port" ]; then
                active_port="$port"
            fi
        else
            rm -f "$LAN_STATS_DIR/$port"
        fi
    done

    if [ -z "$first_up" ]; then
        disable_led "$LED_LAN"
    elif [ -n "$active_port" ]; then
        enable_netdev_blink "$LED_LAN" "$active_port"
    elif [ "$cur_still_up" -eq 1 ] && [ -n "$cur_dev" ]; then
        enable_netdev_blink "$LED_LAN" "$cur_dev"
    else
        enable_netdev_blink "$LED_LAN" "$first_up"
    fi
}

update_wlan_led() {
    wifi_up=0
    for phy_link in /sys/class/net/*/phy80211; do
        [ -e "$phy_link" ] || continue
        iface_dir="${phy_link%/phy80211}"
        case "${iface_dir##*/}" in *-sta*) continue ;; esac
        if [ "$(cat "$iface_dir/operstate" 2>/dev/null)" = "up" ] || [ "$(cat "$iface_dir/carrier" 2>/dev/null)" = "1" ]; then
            wifi_up=1
            break
        fi
    done
    set_solid_led "$LED_WLAN" "$wifi_up"
}

check_wan_parallel() {
    l3_dev="$1"
    tmp_dir="/tmp/wan-ping.$$"
    mkdir -p "$tmp_dir"
    total=0
    pids=""

    for host in $PING_HOSTS; do
        total=$((total + 1))
        (
            ping -I "$l3_dev" -c 1 -W 1 "$host" >/dev/null 2>&1 && touch "$tmp_dir/$host"
        ) &
        pids="$pids $!"
    done

    for pid in $pids; do
        wait "$pid" 2>/dev/null
    done

    success=$(ls -1 "$tmp_dir" 2>/dev/null | wc -l)
    rm -rf "$tmp_dir"

    needed=$(( (total / 2) + 1 ))
    [ "$success" -ge "$needed" ]
}

set_wan_state unplugged
update_lan_led
update_wlan_led

# Worker 1: Instant netlink listener for LAN, Wi-Fi, and WAN physical link events
ip monitor link | while read -r line; do
    update_lan_led
    update_wlan_led
done &
NETLINK_PID=$!

trap 'kill "$NETLINK_PID" 2>/dev/null; killall -q ip; rm -rf /tmp/wan-ping.* /tmp/lan-stats.*; exit 0' INT TERM EXIT

# Worker 2: Parallel L3 internet majority check + traffic-aware LAN LED
FAIL_COUNT=0
while true; do
    update_lan_led
    update_wlan_led

    # Whichever interface currently has the default route
    DEV=$(ip -4 route show default | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}')

    if [ -n "$DEV" ] && check_wan_parallel "$DEV"; then
        FAIL_COUNT=0
        set_wan_state up "$DEV"
    elif [ -z "$DEV" ] && [ "$(cat "/sys/class/net/$WAN_PHYS_DEV/carrier" 2>/dev/null)" != "1" ]; then
        FAIL_COUNT=0
        set_wan_state unplugged
    else
        FAIL_COUNT=$((FAIL_COUNT + 1))
        [ "$FAIL_COUNT" -ge "$FAIL_THRESHOLD" ] && set_wan_state down
    fi

    sleep "$WAN_INTERVAL"
done
