#!/usr/bin/env bash
# CAPE lab - traffic capture and a fake C2 server (DNS + HTTP).
# Called by setup-guest.sh. Safe to run more than once.
# The guest still has no internet access: it can only reach this fake server.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo."; exit 1; }

CAPE=/opt/CAPEv2
GUEST=192.168.122.105
HOST_IP=192.168.122.1
DOMAIN=c2.cuckoo-lab.invalid
WWW=/opt/fake-c2/www

echo "[1/4] Enable packet capture"      # CAPE skips it by default when route = none
crudini --set "$CAPE/conf/routing.conf" routing enable_pcap yes
chown cape:cape "$CAPE/conf/routing.conf"

echo "[2/4] Fake DNS record: $DOMAIN -> $HOST_IP"
if ! virsh net-dumpxml default | grep -q "$DOMAIN"; then
  virsh net-update default add dns-host \
    "<host ip='$HOST_IP'><hostname>$DOMAIN</hostname></host>" --live --config
fi

echo "[3/4] Fake HTTP server"
mkdir -p "$WWW"
echo "ok" > "$WWW/checkin"
# CAPE drops host replies to the guest; let only DNS and HTTP replies through.
cat > /opt/fake-c2/allow.sh <<SH
#!/bin/sh
for r in "udp --sport 53" "tcp --sport 53" "tcp --sport 80"; do
  iptables -w -C OUTPUT -s $HOST_IP -d $GUEST -p \$r -j ACCEPT 2>/dev/null ||
  iptables -w -I OUTPUT 1 -s $HOST_IP -d $GUEST -p \$r -j ACCEPT
done
SH
cat > /etc/systemd/system/fake-c2.service <<UNIT
[Unit]
Description=CAPE lab fake C2 server
After=network.target libvirtd.service

[Service]
ExecStartPre=/bin/sh /opt/fake-c2/allow.sh
ExecStart=/usr/bin/python3 -u -m http.server 80 --bind $HOST_IP --directory $WWW
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable fake-c2
systemctl restart fake-c2

echo "[4/4] Restart CAPE and check"
systemctl restart cape cape-processor
sleep 5
curl -sf -m 5 --resolve "$DOMAIN:80:$HOST_IP" "http://$DOMAIN/checkin" >/dev/null && echo "HTTP: ok" || echo "HTTP: FAILED"
python3 - "$HOST_IP" "$DOMAIN" <<'PY'
import socket, sys
ip, name = sys.argv[1:]
q = b"\x12\x34\x01\x00\x00\x01" + b"\x00" * 6
q += b"".join(bytes([len(p)]) + p.encode() for p in name.split(".")) + b"\x00\x00\x01\x00\x01"
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(3)
try:
    s.sendto(q, (ip, 53))
    ok = s.recv(512)[-4:] == socket.inet_aton(ip)
except OSError:
    ok = False
print("DNS:  ok" if ok else "DNS:  FAILED")
PY
echo "cape: $(systemctl is-active cape || true)"
