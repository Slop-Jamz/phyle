#!/bin/bash
# A web browser on the same network as a desktop Phyle whose firewall blocks
# incoming connections, as Windows does. Usage: <peer executable> [chromium|firefox] [silent] [get]
# get: the browser receives from the desktop peer instead.
# PEER_LIMIT=4000000 also checks that the browser keeps to that many bytes a second.
# silent: the browser never answers when asked for its address.
set -e
peer=$1; dir=$(mktemp -d); code="TEST-$((RANDOM % 9000 + 1000))"
if ! ip netns list | grep -q phone; then
  sudo ip netns add phone
  sudo ip link add home0 type veth peer name wifi0 netns phone
  sudo ip addr add 10.9.0.1/24 dev home0; sudo ip link set home0 up
  sudo ip netns exec phone ip addr add 10.9.0.2/24 dev wifi0
  sudo ip netns exec phone ip link set wifi0 up
  sudo ip netns exec phone ip link set lo up
  sudo ip netns exec phone ip route add default via 10.9.0.1
  sudo mkdir -p /etc/netns/phone; echo nameserver 8.8.8.8 | sudo tee /etc/netns/phone/resolv.conf > /dev/null
  sudo sysctl -qw net.ipv4.ip_forward=1
  sudo iptables -t nat -A POSTROUTING -s 10.9.0.0/24 ! -o home0 -j MASQUERADE
  sudo iptables -I FORWARD -i home0 -j ACCEPT; sudo iptables -I FORWARD -o home0 -j ACCEPT
  # Many systems cannot look up .local names; make sure this is one of them.
  grep '^hosts' /etc/nsswitch.conf
  sudo sed -i 's/^hosts:.*/hosts: files dns/' /etc/nsswitch.conf
  # The firewall: only replies get in, plus mDNS answers.
  sudo iptables -A INPUT -i home0 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
  sudo iptables -A INPUT -i home0 -p udp --sport 5353 -j ACCEPT
  sudo iptables -A INPUT -i home0 -j DROP
  # Many home routers do not loop traffic between two of their own devices
  # back in through the internet side. Only STUN and DNS may use UDP there.
  sudo iptables -I FORWARD -i home0 -p udp -m multiport ! --dports 53,19302 -j DROP
  sudo iptables -I OUTPUT ! -o home0 -p udp -m multiport ! --dports 53,19302 -j DROP
  sudo iptables -I OUTPUT -o lo -j ACCEPT
fi
[ "${3:-}" != silent ] || sudo iptables -I INPUT -i home0 -p udp --sport 5353 -j DROP
head -c 20000000 /dev/urandom > "$dir/photo.jpg"; mkdir "$dir/in"
if [ "$4" = get ]; then mode=share; from="$dir/photo.jpg"; to="$dir/in/photo.jpg"; else mode=receive; from="$dir/in"; to="$dir/photo.jpg"; fi
PEER_MODE=$mode PEER_CODE=$code PEER_PATH="$from" LIBGL_ALWAYS_SOFTWARE=1 timeout 200 xvfb-run -a "$peer" > "$dir/log" 2>&1 & pid=$!
sleep 6
chmod -R a+rwX "$dir"
timeout 150 sudo ip netns exec phone sudo -u "$USER" env HOME="$HOME" ~/pw/bin/python "$(dirname "$0")/e2e_browser_lan.py" "$code" "$to" "${2:-chromium}" $4 && ok=1 || ok=0
sleep 3 # the peer finishes writing its log
sudo iptables -L INPUT -v -n | grep home0
grep '^peer:' "$dir/log" | cut -c1-300 || true
took=$(sed -n 's/^peer: took \([0-9]*\) seconds/\1/p' "$dir/log")
if [ -n "${PEER_LIMIT:-}" ] && { [ "${took:-0}" -lt 4 ] || [ "$took" -gt 9 ]; }; then
  echo "FAIL ${2:-chromium} keeps to the receiving limit: 20 MB took ${took:-?} s, not 5"; exit 1
fi
[ -z "${PEER_LIMIT:-}" ] || echo "PASS ${2:-chromium} keeps to the receiving limit: 20 MB took $took s"
if [ $ok = 1 ] && cmp "$dir/photo.jpg" "$dir/in/photo.jpg"; then
  echo "PASS ${2:-chromium} ${3:-} ${4:+<}-> firewalled desktop on the same network"
else
  echo "FAIL ${2:-chromium} ${3:-} ${4:+<}-> firewalled desktop on the same network"; exit 1
fi
