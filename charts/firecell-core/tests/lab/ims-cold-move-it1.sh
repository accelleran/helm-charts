#!/bin/bash
# IT-1 (ims.ha.mode coldMove): IPsec (ESP transport, null encryption, as the P-CSCF's
# ims_ipsec_pcscf sets up for IMS-AKA, TS 33.203) on a P-CSCF host address that moved, on the
# address layout the chart uses on the server that also holds the IMS DNN UPF:
#   - the P-CSCF /32 on a macvlan child (ims0) of the LAN NIC, in the host network namespace;
#   - the UPF N6 address is a local address of the same namespace, so the route to the UE subnet
#     goes "via <edge N6 router> dev ims0 onlink" through a sibling macvlan (the router netns);
#   - the address then moves to another server (another namespace on the same LAN) and the UE
#     sets up new security associations there, as after its new registration.
#
# Everything runs in throwaway network namespaces on a dummy NIC with documentation addresses
# (198.51.100.0/24 LAN, 203.0.113.0/25 UE pool). It does not touch the host's own interfaces,
# routes or xfrm state, and it removes what it created on exit. It needs root, iproute2 and
# python3; arping (iputils or busybox) is used when present.
#
# What it shows: (1) the kernel refuses the plain "via <UPF N6>" route when that address is
# local, which is why the chart uses macvlan + onlink there; (2) ESP request and reply between
# the UE and the P-CSCF address on ims0 pass through the sibling router; (3) after the move, new
# SAs on the new holder work, with and without a gratuitous ARP, and the time until the first
# protected reply is printed. What it does not show: the Kamailio ims_ipsec_pcscf module itself
# and a handset's IMS-AKA (the phone cases in docs/ims-cold-move-tests.md).
#
# Usage: sudo tests/lab/ims-cold-move-it1.sh        exit 0 = every check passed
set -u
P=it1                                   # prefix of every object this test creates
LAN_PFX=198.51.100; UE_NET=203.0.113.0/25; UE=203.0.113.10
PCSCF=$LAN_PFX.167; UPF_N6=$LAN_PFX.164; ROUTER=$LAN_PFX.165
AUTH_A=0x$(printf '11%.0s' $(seq 20)); AUTH_B=0x$(printf '22%.0s' $(seq 20))
fails=0
ok()   { echo "PASS $*"; }
bad()  { echo "FAIL $*"; fails=$((fails + 1)); }
x()    { ip netns exec "$@"; }
cleanup() {
  for n in host hostb edge ue; do ip netns del "$P-$n" 2>/dev/null; done
  ip link del "$P-lan" 2>/dev/null
  true
}
trap cleanup EXIT
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 2; }
command -v python3 >/dev/null || { echo "needs python3"; exit 2; }
cleanup

# The LAN: a dummy NIC in a namespace of its own is the parent of every macvlan (bridge mode,
# so the siblings reach each other as on the real NIC). Each "server" gets macvlans of it.
ip netns add $P-host; ip netns add $P-hostb; ip netns add $P-edge; ip netns add $P-ue
ip link add $P-lan type dummy; ip link set $P-lan netns $P-host; x $P-host ip link set $P-lan up
mvl() { # mvl <name> <netns>: a bridge-mode macvlan of the LAN, moved into <netns>
  x $P-host ip link add "$1" link $P-lan type macvlan mode bridge
  [ "$2" = $P-host ] || x $P-host ip link set "$1" netns "$2"
  x "$2" ip link set "$1" up
}
for n in host hostb edge ue; do
  x $P-$n ip link set lo up
  x $P-$n sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0
done
# server b (host netns): the UPF N6 address and the P-CSCF macvlan ims0
mvl upfn6 $P-host; x $P-host ip addr add $UPF_N6/24 dev upfn6
mvl ims0 $P-host
# the edge N6 router (dn-edge): LAN side .165, UE pool behind a veth (stands in for the UPF path)
mvl dnedge0 $P-edge; x $P-edge ip addr add $ROUTER/24 dev dnedge0
x $P-edge sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.send_redirects=0
ip link add $P-ue0 netns $P-ue type veth peer name $P-uegw netns $P-edge
x $P-ue ip link set $P-ue0 up; x $P-edge ip link set $P-uegw up
x $P-ue ip addr add $UE/32 dev $P-ue0
x $P-edge ip addr add 192.0.2.1/32 dev $P-uegw
x $P-ue ip route add 192.0.2.1 dev $P-ue0; x $P-ue ip route add default via 192.0.2.1
x $P-edge ip route add $UE_NET dev $P-uegw

# (1) the route of the P-CSCF on the server that holds the UPF N6 address. Informational: whether
# this kernel accepts a next hop that is a local address (the chart never uses one; such a route
# cannot reach the UPF's XDP program, which only sees packets that arrive on the N6 interface).
x $P-host ip addr add $PCSCF/32 dev ims0
if x $P-host ip route replace $UE_NET via $UPF_N6 2>/dev/null; then
  echo "INFO 1: this kernel accepts a route via the local $UPF_N6"
else
  echo "INFO 1: this kernel refuses a route via the local $UPF_N6"
fi
x $P-host ip route del $UE_NET 2>/dev/null
x $P-host ip route replace $UE_NET via $ROUTER dev ims0 onlink \
  && ok "1: route $UE_NET via $ROUTER dev ims0 onlink" || bad "1: onlink route refused"
# plain reachability first (ICMP is outside the IPsec policies), so a routing fault is not
# reported as an IPsec one
x $P-ue ping -c 2 -W 1 $PCSCF >/dev/null 2>&1 \
  && ok "1: UE reaches $PCSCF on ims0 through the router (no IPsec)" \
  || bad "1: UE does not reach $PCSCF on ims0 (routing)"

# sa <netns> <spi-out> <spi-in> <auth>: ESP transport SAs and policies for UDP 6100 between the UE
# and the P-CSCF address, null encryption, HMAC-SHA1 (as ims_ipsec_pcscf). <netns> is the UE or
# a P-CSCF holder; the directions follow.
sa() {
  local ns=$1 so=$2 si=$3 key=$4 me peer
  if [ "$ns" = $P-ue ]; then me=$UE; peer=$PCSCF; else me=$PCSCF; peer=$UE; fi
  x $ns ip xfrm state flush; x $ns ip xfrm policy flush
  x $ns ip xfrm state add src $me dst $peer proto esp spi $so mode transport \
    auth "hmac(sha1)" $key enc "ecb(cipher_null)" ""
  x $ns ip xfrm state add src $peer dst $me proto esp spi $si mode transport \
    auth "hmac(sha1)" $key enc "ecb(cipher_null)" ""
  if [ "$ns" = $P-ue ]; then
    x $ns ip xfrm policy add src $me dst $peer proto udp dport 6100 dir out \
      tmpl src $me dst $peer proto esp mode transport
    x $ns ip xfrm policy add src $peer dst $me proto udp sport 6100 dir in \
      tmpl src $peer dst $me proto esp mode transport
  else
    x $ns ip xfrm policy add src $peer dst $me proto udp dport 6100 dir in \
      tmpl src $peer dst $me proto esp mode transport
    x $ns ip xfrm policy add src $me dst $peer proto udp sport 6100 dir out \
      tmpl src $me dst $peer proto esp mode transport
  fi
}
ECHO='import socket,sys
s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.bind((sys.argv[1],6100)); s.settimeout(float(sys.argv[2]))
d,a=s.recvfrom(2048); s.sendto(b"echo:"+d,a)'
ASK='import socket,sys,time
s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.bind((sys.argv[1],5100)); s.settimeout(0.5)
t=time.time()
while time.time()-t<float(sys.argv[3]):
  s.sendto(b"REGISTER",(sys.argv[2],6100))
  try:
    d,_=s.recvfrom(2048)
    if d==b"echo:REGISTER": print("%.1f" % (time.time()-t)); sys.exit(0)
  except socket.timeout: pass
sys.exit(1)'
# esp_round <holder netns> <seconds>: one protected request/reply; prints the seconds it took
esp_round() {
  x $1 python3 -c "$ECHO" $PCSCF $(( $2 + 5 )) 2>/dev/null & local srv=$!
  sleep 0.3
  local t; t=$(x $P-ue python3 -c "$ASK" $UE $PCSCF $2); local rc=$?
  kill $srv 2>/dev/null; wait $srv 2>/dev/null
  echo "$t"; return $rc
}
esp_counted() { # the holder's inbound SA (UE -> P-CSCF) counted packets
  local n
  n=$(x $1 ip -s xfrm state list src $UE dst $PCSCF | sed -n 's/^[[:space:]]*[0-9]*(bytes), *\([0-9]*\)(packets).*/\1/p' | head -n 1)
  [ "${n:-0}" -gt 0 ]
}

# (2) ESP on the address on ims0, reply through the onlink route and the sibling router
sa $P-ue 0x1001 0x2001 $AUTH_A; sa $P-host 0x2001 0x1001 $AUTH_A
if t=$(esp_round $P-host 5); then
  ok "2: ESP request/reply with $PCSCF on ims0 via $ROUTER (${t} s)"
else
  bad "2: no protected reply from $PCSCF on ims0"
fi
esp_counted $P-host && ok "2: the P-CSCF side inbound SA counted packets" \
  || bad "2: inbound SA saw no packet (traffic not protected?)"

# (3) the move: the address leaves server b (stopped pod / lost server: the old SAs stay there,
# unused) and appears on server a (another namespace on the LAN) with new SAs, as after the UE's
# new registration. First without a gratuitous ARP (stale neighbour entry in the router), then
# moving back with one.
move_to() { # move_to <from netns> <to netns> <dev> <garp yes|no>
  x $1 ip addr del $PCSCF/32 dev ims0 2>/dev/null
  x $1 ip link set ims0 down 2>/dev/null
  x $2 ip link show $3 >/dev/null 2>&1 || mvl $3 $2
  x $2 ip addr add $PCSCF/32 dev $3
  x $2 ip route replace $UE_NET via $ROUTER dev $3 onlink
  if [ "$4" = yes ]; then
    if x $2 sh -c 'command -v arping' >/dev/null; then
      x $2 arping -U -c 3 -I $3 $PCSCF >/dev/null 2>&1 || x $2 arping -U -c 3 -I $3 -s $PCSCF $PCSCF >/dev/null 2>&1
    else
      echo "INFO no arping here: the gratuitous ARP case runs as the stale case"
    fi
  fi
}
x $P-edge ping -c1 -W1 $PCSCF >/dev/null 2>&1   # the router learns the ims0 MAC of server b
move_to $P-host $P-hostb ims0a no
sa $P-ue 0x1002 0x2002 $AUTH_B; sa $P-hostb 0x2002 0x1002 $AUTH_B
if t=$(esp_round $P-hostb 60); then
  ok "3a: after the move without a gratuitous ARP, first protected reply after ${t} s (stale neighbour entry in the router)"
else
  bad "3a: no protected reply from the new holder within 60 s"
fi
x $P-hostb ip addr del $PCSCF/32 dev ims0a
x $P-host ip link set ims0 up
x $P-host ip addr add $PCSCF/32 dev ims0
x $P-host ip route replace $UE_NET via $ROUTER dev ims0 onlink
how="without a gratuitous ARP (no arping on this host)"
if x $P-host sh -c 'command -v arping' >/dev/null; then
  x $P-host arping -U -c 3 -I ims0 $PCSCF >/dev/null 2>&1 || x $P-host arping -U -c 3 -I ims0 -s $PCSCF $PCSCF >/dev/null 2>&1
  how="with a gratuitous ARP"
fi
sa $P-ue 0x1003 0x2003 $AUTH_A; sa $P-host 0x2003 0x1003 $AUTH_A
if t=$(esp_round $P-host 60); then
  ok "3b: moved back $how, first protected reply after ${t} s"
else
  bad "3b: no protected reply after moving back"
fi
# (4) the old SAs of a UE that did not register again: the new holder has none, so a request
# protected with them is dropped there (the UE must register again; nothing answers it)
sa $P-ue 0x1009 0x2009 $AUTH_B; x $P-host ip xfrm state flush; x $P-host ip xfrm policy flush
sa $P-host 0x2003 0x1003 $AUTH_A
if esp_round $P-host 3 >/dev/null; then
  bad "4: a request with SAs the holder does not have got an answer"
else
  ok "4: a request with SAs the new holder does not have gets no answer (the UE must register again)"
fi

echo "IT-1: $fails failed check(s)"
[ $fails = 0 ]
