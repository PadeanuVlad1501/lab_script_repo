#!/usr/bin/env bash
# CAPE lab - Windows 10 guest (cuckoo1), unattended installation.
# Called by setup.sh
# To use another ISO:  sudo ISO=/path/win10.iso bash setup.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo."; exit 1; }

VM=cuckoo1
IP=192.168.122.105
GW=192.168.122.1
CAPE=/opt/CAPEv2
IMG=/var/lib/libvirt/images
WORK=$IMG/cape-lab-cd
ISO=${ISO:-$IMG/win10-eval.iso}
ISO_URL='https://go.microsoft.com/fwlink/p/?LinkID=2208844&clcid=0x409&culture=en-us&country=US'
PY_URL='https://www.python.org/ftp/python/3.12.10/python-3.12.10-amd64.exe'
step() { echo; echo "=== $* ==="; }
agent_up() { curl -s -m 5 "http://$IP:8000/" >/dev/null 2>&1; }
wait_agent() {
  local i
  for i in $(seq 1 360); do
    agent_up && return 0
    (( i % 12 == 0 )) && echo "  still waiting for the agent ($((i / 6)) min)..."
    sleep 10
  done
  echo "The agent did not respond within 60 minutes. Check the screen in noVNC (port 6080)."; exit 1
}
vnc_on() {
  pkill -f 'websockify.*6080' || true
  nohup websockify --web /usr/share/novnc 127.0.0.1:6080 127.0.0.1:5900 >/var/log/cape-lab-novnc.log 2>&1 &
}

[[ -f $(dirname "$(readlink -f "$0")")/setup-network.sh ]] || { echo "setup-network.sh is missing."; exit 1; }
[[ -f /var/lib/cape-lab/cape.done ]] || { echo "Run setup-host.sh first."; exit 1; }
if virsh dominfo "$VM" >/dev/null 2>&1; then
  echo "An unfinished VM '$VM' already exists. Remove it, then run setup.sh again:"
  echo "  sudo virsh destroy $VM; sudo virsh undefine $VM --snapshots-metadata; sudo rm $IMG/$VM.qcow2"
  exit 1
fi

step "1/5 Download Windows 10 (evaluation) and Python"
if [[ ! -f $ISO ]]; then
  curl -fL --retry 3 -o "$ISO.part" "$ISO_URL"
  mv "$ISO.part" "$ISO"
fi
(( $(stat -c %s "$ISO") > 4000000000 )) || { echo "The ISO is too small, the download failed: $ISO"; exit 1; }
rm -rf "$WORK"; mkdir -p "$WORK"
curl -fL --retry 3 -o "$WORK/python.exe" "$PY_URL"
cp "$CAPE/agent/agent.py" "$WORK/agent.pyw"

step "2/5 Prepare the unattended installation"
cat > "$WORK/setup.ps1" <<PS
\$ErrorActionPreference = 'Continue'
Start-Transcript C:\\cape-setup.log
\$cd = \$PSScriptRoot
\$nic = Get-NetAdapter -Physical | Select-Object -First 1
New-NetIPAddress -InterfaceIndex \$nic.ifIndex -IPAddress $IP -PrefixLength 24 -DefaultGateway $GW
Set-DnsClientServerAddress -InterfaceIndex \$nic.ifIndex -ServerAddresses $GW
Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled False
Add-MpPreference -ExclusionPath 'C:\\'
Set-MpPreference -DisableRealtimeMonitoring \$true -MAPSReporting 0 -SubmitSamplesConsent 2
reg add HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate\\AU /v NoAutoUpdate /t REG_DWORD /d 1 /f
reg add HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Policies\\System /v EnableLUA /t REG_DWORD /d 0 /f
powercfg /change monitor-timeout-ac 0
powercfg /change standby-timeout-ac 0
Start-Process "\$cd\\python.exe" -ArgumentList '/quiet InstallAllUsers=1 PrependPath=1 TargetDir=C:\\Python312' -Wait
C:\\Python312\\python.exe -m pip install Pillow
New-Item -ItemType Directory -Force C:\\agent | Out-Null
Copy-Item "\$cd\\agent.pyw" C:\\agent\\agent.pyw
schtasks /create /tn CapeAgent /sc onlogon /rl highest /f /tr "C:\\Python312\\pythonw.exe C:\\agent\\agent.pyw"
Stop-Transcript
Restart-Computer -Force
PS

C='processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"'
cat > "$WORK/autounattend.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
 <settings pass="windowsPE">
  <component name="Microsoft-Windows-International-Core-WinPE" $C>
   <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>
   <InputLocale>en-US</InputLocale><SystemLocale>en-US</SystemLocale><UILanguage>en-US</UILanguage><UserLocale>en-US</UserLocale>
  </component>
  <component name="Microsoft-Windows-Setup" $C>
   <DiskConfiguration><Disk wcm:action="add"><DiskID>0</DiskID><WillWipeDisk>true</WillWipeDisk>
    <CreatePartitions><CreatePartition wcm:action="add"><Order>1</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition></CreatePartitions>
    <ModifyPartitions><ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>NTFS</Format><Active>true</Active><Letter>C</Letter></ModifyPartition></ModifyPartitions>
   </Disk></DiskConfiguration>
   <ImageInstall><OSImage>
    <InstallFrom><MetaData wcm:action="add"><Key>/IMAGE/INDEX</Key><Value>1</Value></MetaData></InstallFrom>
    <InstallTo><DiskID>0</DiskID><PartitionID>1</PartitionID></InstallTo>
   </OSImage></ImageInstall>
   <UserData><AcceptEula>true</AcceptEula></UserData>
  </component>
 </settings>
 <settings pass="oobeSystem">
  <component name="Microsoft-Windows-International-Core" $C>
   <InputLocale>en-US</InputLocale><SystemLocale>en-US</SystemLocale><UILanguage>en-US</UILanguage><UserLocale>en-US</UserLocale>
  </component>
  <component name="Microsoft-Windows-Shell-Setup" $C>
   <OOBE><HideEULAPage>true</HideEULAPage><HideOnlineAccountScreens>true</HideOnlineAccountScreens><HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE><ProtectYourPC>3</ProtectYourPC></OOBE>
   <UserAccounts><LocalAccounts><LocalAccount wcm:action="add"><Name>cape</Name><Group>Administrators</Group>
    <Password><Value>cape</Value><PlainText>true</PlainText></Password></LocalAccount></LocalAccounts></UserAccounts>
   <AutoLogon><Enabled>true</Enabled><Username>cape</Username><LogonCount>9999</LogonCount>
    <Password><Value>cape</Value><PlainText>true</PlainText></Password></AutoLogon>
   <FirstLogonCommands><SynchronousCommand wcm:action="add"><Order>1</Order>
    <CommandLine>cmd /c for %d in (D E F G) do if exist %d:\\setup.ps1 powershell -ExecutionPolicy Bypass -File %d:\\setup.ps1</CommandLine>
   </SynchronousCommand></FirstLogonCommands>
  </component>
 </settings>
</unattend>
XML
genisoimage -quiet -J -r -o "$IMG/cape-lab-cd.iso" "$WORK"

step "3/5 Install Windows (watch it in noVNC, port 6080)"
systemctl stop cape   # CAPE shuts down any running guest when it starts, even one being installed
virsh net-list --name | grep -qx default || virsh net-start default
virt-install --name "$VM" --osinfo win10 --memory 6144 --vcpus 2 --cpu host-passthrough \
  --disk path="$IMG/$VM.qcow2",size=50,format=qcow2,bus=sata \
  --cdrom "$ISO" --disk path="$IMG/cape-lab-cd.iso",device=cdrom \
  --network network=default,model=e1000e \
  --graphics vnc,listen=127.0.0.1,port=5900 --noautoconsole
vnc_on
# start the VM again if it stays off after an installer reboot
( while ! agent_up; do
    [[ $(virsh domstate "$VM" 2>/dev/null) == "shut off" ]] && virsh start "$VM" >/dev/null
    sleep 15
  done ) &
KEEP=$!
trap 'kill $KEEP 2>/dev/null || true' EXIT
wait_agent
kill $KEEP 2>/dev/null || true
echo "The agent is up. Waiting 3 more minutes for Windows to settle."
sleep 180

step "4/5 Isolate the network (no internet for the guest)"
virsh shutdown "$VM"
for i in $(seq 1 60); do [[ $(virsh domstate "$VM") == "shut off" ]] && break; sleep 5; done
[[ $(virsh domstate "$VM") == "shut off" ]] || virsh destroy "$VM"
virsh net-dumpxml default --inactive | sed "/<forward[^>]*\/>/d; /<forward/,/<\/forward>/d" > /tmp/net-isolated.xml
grep -q '<forward' /tmp/net-isolated.xml && { echo "The network still forwards traffic."; exit 1; }
virsh net-destroy default
virsh net-define /tmp/net-isolated.xml
virsh net-start default
virsh start "$VM"
wait_agent
sleep 120

step "5/5 Take the snapshot and start CAPE"
virsh snapshot-create-as "$VM" clean "clean state, agent running"
virsh destroy "$VM"
crudini --set "$CAPE/conf/kvm.conf" cuckoo1 snapshot clean
crudini --set "$CAPE/conf/kvm.conf" cuckoo1 ip "$IP"
chown -R cape:cape "$CAPE/conf"
systemctl restart cape-rooter cape cape-processor cape-web
bash "$(dirname "$(readlink -f "$0")")/setup-network.sh"
sleep 20
printf 'cape: %s\n' "$(systemctl is-active cape || true)"
