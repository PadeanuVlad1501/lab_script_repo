#!/usr/bin/env bash
# CAPE lab - host setup (Ubuntu 24.04): KVM, CAPE and its configuration.
# Called by setup.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo."; exit 1; }

HOST_IP=192.168.122.1          # host address on the libvirt network
CAPE=/opt/CAPEv2
SRC=/opt/cape-installer
STATE=/var/lib/cape-lab
mkdir -p "$STATE"
exec > >(tee -a /var/log/cape-lab-setup.log) 2>&1
step() { echo; echo "=== $* ==="; }

step "1/5 Check virtualization"
grep -qE 'vmx|svm' /proc/cpuinfo || { echo "Nested virtualization is not available on this VM."; exit 1; }

step "2/5 Install packages (KVM, libvirt, noVNC)"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y qemu-system-x86 libvirt-daemon-system libvirt-clients libvirt-dev \
  pkg-config virtinst novnc websockify mingw-w64 genisoimage git crudini curl
systemctl enable --now libvirtd
virsh net-autostart default
virsh net-list --name | grep -qx default || virsh net-start default

step "3/5 Install CAPE (the longest step here)"
if [[ ! -f $STATE/cape.done ]]; then
  [[ -d $SRC ]] || git clone --depth 1 https://github.com/kevoreilly/CAPEv2.git "$SRC"
  (cd "$SRC/installer" && bash cape2.sh base "$HOST_IP")
  [[ -x $CAPE/.venv/bin/python ]] || { echo "CAPE was not installed correctly."; exit 1; }
  "$CAPE/.venv/bin/python" -c 'import libvirt' || { echo "libvirt-python is missing."; exit 1; }
  touch "$STATE/cape.done"
else
  echo "Already installed, skipping."
fi

step "4/5 Configure CAPE"
crudini --set "$CAPE/conf/cuckoo.conf" resultserver ip "$HOST_IP"
sed -i 's/^interface = .*/interface = virbr0/' "$CAPE/conf/auxiliary.conf"
crudini --set "$CAPE/conf/kvm.conf" cuckoo1 arch x64
crudini --set "$CAPE/conf/kvm.conf" cuckoo1 tags win10
# Let the web form accept uploads through Cloud Shell Web Preview
crudini --set "$CAPE/conf/web.conf" security csrf_trusted_origins "*.cloudshell.dev"
chown -R cape:cape "$CAPE/conf"

step "5/5 Status"
systemctl restart cape-rooter cape-processor cape-web || true
sleep 10
for s in libvirtd mongodb postgresql cape-rooter cape-processor cape-web cape; do
  printf '%-16s %s\n' "$s" "$(systemctl is-active "$s" || true)"
done
curl -s -o /dev/null -w 'Web interface: HTTP %{http_code}\n' http://127.0.0.1:8000/ || echo "The web interface is not responding."
echo "Note: the 'cape' service only starts once the Windows guest exists."
