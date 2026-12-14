#!/bin/sh
wget https://cdn.jsdelivr.net/gh/fluentmoheshwar/openwrt-scripts-hx21@main/scripts/led-speed.sh -O /usr/bin/led-speed.sh
chmod +x /usr/bin/led-speed.sh
wget https://cdn.jsdelivr.net/gh/fluentmoheshwar/openwrt-scripts-hx21@main/scripts/led-monitor.sh -O /usr/bin/led-monitor.sh
chmod +x /usr/bin/led-monitor.sh
wget https://cdn.jsdelivr.net/gh/fluentmoheshwar/openwrt-scripts-hx21@main/scripts/led-monitor -O /etc/init.d/led-monitor
chmod +x /etc/init.d/led-monitor
service led-monitor enable && service led-monitor start
/etc/init.d/led-monitor enable && /etc/init.d/led-monitor start
