#!/bin/bash
# Keep in sync with NoCloudBootstrap.ckadHeadlessBootstrapSh in GuestSetupSheet.swift
set -euo pipefail
exec > >(tee -a /var/log/lab-bootstrap-k8s.log) 2>&1

K8S_MINOR="1.31"
CNI_URL="https://github.com/flannel-io/flannel/releases/download/v0.26.4/kube-flannel.yml"

# ===========================================================================
# Phase 1 — System setup
# All UX fixes live here so they are baked in even if Kubernetes fails later.
# ===========================================================================

swapoff -a || true
sed -i '/ swap / s/^/#/' /etc/fstab 2>/dev/null || true

# Remove EFI partition from fstab early — VZ uses direct kernel boot, no UEFI.
sed -i '/\bUEFI\b\|\/boot\/efi/Id' /etc/fstab

# Allow apt to work even if the VM clock lags the release file timestamps
# (QEMU direct-kernel-boot may initialise the RTC slightly behind real time).
echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99-k8s-exam-time

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  apt-transport-https ca-certificates curl gnupg openssl

# ---------------------------------------------------------------------------
# 1x. Kernel extra modules — install NOW while kernel version matches disk.
# The Ubuntu 22.04.5 cloud image boots with the HWE (6.8) kernel. The base
# kernel image does NOT include netfilter/iptables modules; they live in the
# linux-modules-extra package.  Installing here (build-time, same running
# kernel) guarantees the module vermagic matches the vmlinuz that gets
# extracted for VZ use.  Without this, ip_tables / nf_conntrack / br_netfilter
# all fail to load at runtime → kube-proxy / flannel broken.
# ---------------------------------------------------------------------------
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  linux-modules-extra-$(uname -r) || true

# Persist required modules so they load on every VZ boot.
cat >/etc/modules-load.d/k8s.conf <<'EOF'
overlay
br_netfilter
nf_conntrack
ip_tables
EOF

# Load them immediately so later sysctl / containerd steps work.
for _mod in overlay br_netfilter nf_conntrack ip_tables; do
    modprobe "$_mod" 2>/dev/null || true
done

# ---------------------------------------------------------------------------
# 1a. Serial auto-login on hvc0
# agetty --autologin on hvc0 calls `login -f ubuntu` which fails PAM account
# checks on Ubuntu cloud image (locked root session, nologin guards, etc.).
# Bypass entirely: su --login ubuntu run as root never needs a password and
# directly starts a proper login shell that sources all profile files.
# Drop-in keeps template Type=idle, BindsTo, TTYPath=/dev/hvc0, etc.
# ---------------------------------------------------------------------------
install -d /etc/systemd/system/serial-getty@hvc0.service.d
cat > /etc/systemd/system/serial-getty@hvc0.service.d/autologin.conf << 'EOF'
[Service]
ExecStart=
ExecStart=-/bin/su --login ubuntu
StandardInput=tty
StandardOutput=tty
StandardError=tty
EOF
# Remove any stale full-unit override written by a previous build.
rm -f /etc/systemd/system/serial-getty@hvc0.service 2>/dev/null || true

# ---------------------------------------------------------------------------
# 1b. KUBECONFIG — set in every env layer so no shell type is missed.
# ---------------------------------------------------------------------------
mkdir -p /home/ubuntu/.kube
# admin.conf is copied after kubeadm init below; create a placeholder now so
# the env vars point to the right path on first login.
chown ubuntu:ubuntu /home/ubuntu/.kube 2>/dev/null || true

if ! grep -q 'k8s-exam-simulator KUBECONFIG' /home/ubuntu/.profile 2>/dev/null; then
  printf '\n# k8s-exam-simulator KUBECONFIG\nexport KUBECONFIG=$HOME/.kube/config\n' >> /home/ubuntu/.profile
fi
chown ubuntu:ubuntu /home/ubuntu/.profile

if ! grep -q 'k8s-exam-simulator KUBECONFIG' /home/ubuntu/.bashrc 2>/dev/null; then
  printf '\n# k8s-exam-simulator KUBECONFIG\nexport KUBECONFIG=$HOME/.kube/config\n' >> /home/ubuntu/.bashrc
fi
chown ubuntu:ubuntu /home/ubuntu/.bashrc

# .bash_profile takes precedence over .profile for bash login shells.
if [ ! -f /home/ubuntu/.bash_profile ]; then
  printf '%s\n' \
    '# k8s-exam-simulator — sources .profile which in turn sources .bashrc' \
    'if [ -f "$HOME/.profile" ]; then . "$HOME/.profile"; fi' \
    > /home/ubuntu/.bash_profile
fi
chown ubuntu:ubuntu /home/ubuntu/.bash_profile

install -d /etc/profile.d
printf '%s\n' 'export KUBECONFIG=/home/ubuntu/.kube/config' >/etc/profile.d/k8s-exam-kubeconfig.sh
chmod 644 /etc/profile.d/k8s-exam-kubeconfig.sh

if ! grep -q '^KUBECONFIG=/home/ubuntu/.kube/config$' /etc/environment 2>/dev/null; then
  echo 'KUBECONFIG=/home/ubuntu/.kube/config' >> /etc/environment
fi

install -d /etc/X11/Xsession.d
printf '%s\n' '# k8s-exam-simulator' 'export KUBECONFIG=/home/ubuntu/.kube/config' \
  >/etc/X11/Xsession.d/45k8s-exam-kubeconfig
chmod 644 /etc/X11/Xsession.d/45k8s-exam-kubeconfig

install -d /home/ubuntu/.config/environment.d
printf '%s\n' 'KUBECONFIG=/home/ubuntu/.kube/config' >/home/ubuntu/.config/environment.d/k8s-exam.conf
chown -R ubuntu:ubuntu /home/ubuntu/.config/environment.d

if ! grep -q 'k8s-exam-simulator KUBECONFIG' /etc/security/pam_env.conf 2>/dev/null; then
  printf '\n# k8s-exam-simulator KUBECONFIG\nKUBECONFIG DEFAULT=/home/ubuntu/.kube/config\n' \
    >>/etc/security/pam_env.conf
fi

# ---------------------------------------------------------------------------
# 1c. k wrapper + alias
# ---------------------------------------------------------------------------
cat >/usr/local/bin/k <<'KW'
#!/bin/sh
export KUBECONFIG=/home/ubuntu/.kube/config
exec /usr/bin/kubectl "$@"
KW
chmod 0755 /usr/local/bin/k

# Alias in .bashrc (login shells source .profile which sources .bashrc).
if ! grep -q "^alias k=kubectl" /home/ubuntu/.bashrc 2>/dev/null; then
  printf '\n# k8s-exam-simulator\nalias k=kubectl\n' >> /home/ubuntu/.bashrc
fi
chown ubuntu:ubuntu /home/ubuntu/.bashrc

# .bash_aliases is sourced by Ubuntu's default .bashrc — belt-and-suspenders.
if ! grep -q "^alias k=kubectl" /home/ubuntu/.bash_aliases 2>/dev/null; then
  printf '# k8s-exam-simulator\nalias k=kubectl\n' >> /home/ubuntu/.bash_aliases
fi
chown ubuntu:ubuntu /home/ubuntu/.bash_aliases

# Serial + readline: avoid bracketed-paste escape codes echoed on the console.
cat >> /home/ubuntu/.inputrc << 'EOFRC'
set enable-bracketed-paste off
EOFRC
chown ubuntu:ubuntu /home/ubuntu/.inputrc

# ---------------------------------------------------------------------------
# 1d. Outbound DNS — public fallback + per-boot refresh for VZ NAT.
# ---------------------------------------------------------------------------
install -d /etc/systemd/resolved.conf.d
cat >/etc/systemd/resolved.conf.d/90-k8s-exam-fallback-dns.conf <<'EOF'
[Resolve]
DNS=8.8.8.8 1.1.1.1
EOF
systemctl try-restart systemd-resolved 2>/dev/null || true

cat >/etc/netplan/99-k8s-exam-dns.yaml <<'NP'
network:
  version: 2
  ethernets:
    enp0s1:
      dhcp4: true
      dhcp4-overrides:
        use-dns: false
      nameservers:
        addresses: [8.8.8.8, 1.1.1.1]
NP
chmod 600 /etc/netplan/99-k8s-exam-dns.yaml
netplan generate 2>/dev/null || true
netplan apply 2>/dev/null || true

cat >/usr/local/sbin/k8s-exam-net-refresh.sh <<'EOS'
#!/bin/bash
set -uo pipefail

apply_resolvectl_dns() {
  local DEV="$1"
  [ -z "$DEV" ] && return 0
  command -v resolvectl >/dev/null 2>&1 && resolvectl dns "$DEV" 8.8.8.8 1.1.1.1 2>/dev/null || true
}

apply_nm_dns() {
  local DEV="$1"
  [ -z "$DEV" ] && return 0
  apply_resolvectl_dns "$DEV"
  command -v nmcli >/dev/null 2>&1 || return 0
  systemctl is-active --quiet NetworkManager 2>/dev/null || return 0
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    con_dev="${line%%:*}"
    con_name="${line#*:}"
    [ "$con_dev" = "$DEV" ] || continue
    nmcli con mod "$con_name" ipv4.ignore-auto-dns yes ipv4.dns "8.8.8.8 1.1.1.1" 2>/dev/null || true
    nmcli con up "$con_name" 2>/dev/null || true
    break
  done < <(nmcli -t -f DEVICE,NAME con show --active 2>/dev/null || true)
}

sleep 2
command -v netplan >/dev/null 2>&1 && netplan apply 2>/dev/null || true
DEV=$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}' || true)
if [ -z "${DEV:-}" ]; then
  DEV=$(ip -o link show 2>/dev/null | awk -F': ' '$2!="lo"{n=$2; sub(/@.*/,"",n); print n; exit}' || true)
fi
[ -z "${DEV:-}" ] && exit 0
apply_resolvectl_dns "$DEV"
apply_nm_dns "$DEV"

if ! ping -c1 -W3 8.8.8.8 >/dev/null 2>&1; then
  command -v netplan >/dev/null 2>&1 && netplan apply 2>/dev/null || true
  systemctl try-restart systemd-networkd 2>/dev/null || true
  sleep 3
  if command -v nmcli >/dev/null 2>&1 && systemctl is-active --quiet NetworkManager 2>/dev/null; then
    nmcli networking off || true
    sleep 2
    nmcli networking on || true
    sleep 5
  fi
  DEV=$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}' || true)
  [ -n "${DEV:-}" ] && apply_resolvectl_dns "$DEV"
  [ -n "${DEV:-}" ] && apply_nm_dns "$DEV"
fi
exit 0
EOS
chmod 0755 /usr/local/sbin/k8s-exam-net-refresh.sh

cat >/etc/systemd/system/k8s-exam-net-refresh.service <<'EOF'
[Unit]
Description=k8s-exam-simulator DNS refresh (netplan + VZ NAT)
After=systemd-networkd.service systemd-resolved.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/k8s-exam-net-refresh.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

# ---------------------------------------------------------------------------
# 1e. XFCE + LightDM desktop
# ---------------------------------------------------------------------------
echo "Installing XFCE + LightDM..."
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  xfce4 xfce4-terminal xfce4-whiskermenu-plugin \
  lightdm lightdm-gtk-greeter \
  firefox \
  dbus-x11 at-spi2-core

DEBIAN_FRONTEND=noninteractive apt-get install -y -qq lightdm-gtk-greeter 2>/dev/null || true

install -d /etc/lightdm/lightdm.conf.d
printf '%s\n' \
  '[Seat:*]' \
  'greeter-session=lightdm-gtk-greeter' \
  'greeter-show-manual-login=false' \
  'autologin-user=ubuntu' \
  'autologin-user-timeout=0' \
  'autologin-session=xfce' \
  'user-session=xfce' \
  >/etc/lightdm/lightdm.conf.d/zz-k8s-exam-autologin.conf
printf '%s\n' \
  '[Seat:seat0]' \
  'greeter-session=lightdm-gtk-greeter' \
  'greeter-show-manual-login=false' \
  'autologin-user=ubuntu' \
  'autologin-user-timeout=0' \
  'autologin-session=xfce' \
  'user-session=xfce' \
  >>/etc/lightdm/lightdm.conf.d/zz-k8s-exam-autologin.conf
rm -f /etc/lightdm/lightdm.conf.d/99-k8s-exam-autologin.conf 2>/dev/null || true

echo '/usr/sbin/lightdm' >/etc/X11/default-display-manager
echo "lightdm lightdm/shared/default-x-display-manager select /usr/sbin/lightdm" | debconf-set-selections || true

systemctl disable gdm3.service 2>/dev/null || true
systemctl stop gdm3.service 2>/dev/null || true
systemctl mask gdm3.service 2>/dev/null || true

systemctl enable lightdm.service
DEBIAN_FRONTEND=noninteractive dpkg-reconfigure -f noninteractive lightdm 2>/dev/null || true
systemctl set-default graphical.target 2>/dev/null || true

install -d /var/lib/AccountsService/users
printf '%s\n' '[User]' 'Session=xfce' 'XSession=xfce' 'SystemAccount=false' \
  >/var/lib/AccountsService/users/ubuntu
chmod 644 /var/lib/AccountsService/users/ubuntu
systemctl restart accounts-daemon 2>/dev/null || true

if command -v xfce4-session >/dev/null 2>&1; then
  update-alternatives --install /usr/bin/x-session-manager x-session-manager /usr/bin/xfce4-session 60 2>/dev/null || true
  update-alternatives --set x-session-manager /usr/bin/xfce4-session 2>/dev/null || true
fi

# Firefox docs launcher
cat >/usr/local/bin/k8s-exam-open-firefox-docs <<'FFX'
#!/bin/sh
sleep 4
URL=https://kubernetes.io/docs/
if [ -x /snap/bin/firefox ]; then exec /snap/bin/firefox --new-window "$URL"; fi
if command -v firefox >/dev/null 2>&1; then exec firefox --new-window "$URL"; fi
exit 0
FFX
chmod 0755 /usr/local/bin/k8s-exam-open-firefox-docs

install -d /home/ubuntu/.config/autostart /etc/xdg/autostart
for d in /home/ubuntu/.config/autostart /etc/xdg/autostart; do
  printf '%s\n' \
    '[Desktop Entry]' \
    'Type=Application' \
    'Version=1.0' \
    'Name=Terminal' \
    'Comment=k8s-exam-simulator' \
    'Exec=xfce4-terminal' \
    'Terminal=false' \
    'StartupNotify=false' \
    'OnlyShowIn=XFCE;' \
    'X-GNOME-Autostart-enabled=true' \
    >"$d/k8s-exam-terminal.desktop"
  printf '%s\n' \
    '[Desktop Entry]' \
    'Type=Application' \
    'Version=1.0' \
    'Name=Kubernetes documentation' \
    'Comment=kubernetes.io/docs' \
    'Exec=/usr/local/bin/k8s-exam-open-firefox-docs' \
    'Terminal=false' \
    'StartupNotify=false' \
    'OnlyShowIn=XFCE;' \
    'X-GNOME-Autostart-enabled=true' \
    >"$d/k8s-exam-firefox-docs.desktop"
done
chown -R ubuntu:ubuntu /home/ubuntu/.config
chmod 644 /etc/xdg/autostart/k8s-exam-terminal.desktop /etc/xdg/autostart/k8s-exam-firefox-docs.desktop

# systemd-timesyncd's seccomp profile triggers rare kernel panics on 6.8 HWE under Apple VZ.
# Replace it with chrony, which uses a different (safe) seccomp configuration.
systemctl stop systemd-timesyncd.service 2>/dev/null || true
systemctl disable systemd-timesyncd.service 2>/dev/null || true
systemctl mask systemd-timesyncd.service 2>/dev/null || true
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq chrony
systemctl enable chrony
systemctl start chrony 2>/dev/null || true

# Apply all systemd changes from Phase 1 before Kubernetes.
systemctl daemon-reload
systemctl enable serial-getty@hvc0.service
systemctl enable k8s-exam-net-refresh.service
systemctl restart serial-getty@hvc0.service 2>/dev/null || true

echo "=== Phase 1 complete ==="

# ===========================================================================
# Phase 2 — Kubernetes
# Failures here do NOT affect the 5 UX issues above.
# ===========================================================================

install -d /etc/apt/keyrings
curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${K8S_MINOR}/deb/Release.key" \
  | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${K8S_MINOR}/deb/ /" \
  > /etc/apt/sources.list.d/kubernetes.list

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq containerd
mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl enable --now containerd

DEBIAN_FRONTEND=noninteractive apt-get install -y -qq conntrack kubelet kubeadm kubectl
apt-mark hold kubelet kubeadm kubectl || true

install -d /etc/sysctl.d
cat >/etc/sysctl.d/99-kubernetes-cri.conf <<'EOF'
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
modprobe br_netfilter 2>/dev/null || true
sysctl --system 2>/dev/null || true
sysctl -w net.ipv4.ip_forward=1

# ---------------------------------------------------------------------------
# Detect QEMU SLIRP IP before kubeadm init so we can pin everything to it.
#
# Strategy:
#  1. Detect the QEMU IP (source IP of the default route).
#  2. Create a systemd-networkd dummy interface (.netdev + .network) that
#     restores this IP as a /32 alias on every boot — networkd runs before
#     kubelet and is reliable.
#  3. Pin kubelet --node-ip to the same IP so the node always registers with
#     a stable, non-loopback InternalIP that the API server can proxy to
#     (kubectl logs/exec/port-forward → <node-ip>:10250, always reachable
#     via the dummy interface inside the same VM).
#  4. After kubeadm init, patch the etcd manifest so etcd binds on
#     127.0.0.1 (avoids any remaining QEMU-IP-vs-VZ-IP confusion in etcd).
# ---------------------------------------------------------------------------
NODE_IP=$(ip route get 1.1.1.1 2>/dev/null | awk '/src/{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1);exit}}')
# Fallback: first global scope IPv4 address
if [ -z "${NODE_IP:-}" ]; then
  NODE_IP=$(ip -4 addr show scope global | awk '/inet /{print $2; exit}' | cut -d/ -f1)
fi
echo "Detected QEMU IP: ${NODE_IP}"

# Add QEMU IP as an extra address on the loopback interface via networkd.
# Loopback always exists — no kernel module loading required.
# networkd reads /etc/systemd/network/ at startup, before kubelet.
# Scope=host means the IP is not advertised to external routes (safe for lo).
install -d /etc/systemd/network
cat > /etc/systemd/network/10-k8s-node-lo.network << EOF
[Match]
Name=lo

[Address]
Address=${NODE_IP}/32
Scope=global
EOF
echo "Created networkd lo alias ${NODE_IP}/32"

# Tell kubelet to use the dummy IP as node IP.
printf 'KUBELET_EXTRA_ARGS="--node-ip=%s"\n' "${NODE_IP}" > /etc/default/kubelet

# kubeadm 1.31+ rejects --apiserver-advertise-address=127.0.0.1 (loopback).
# Auto-detect picks NODE_IP; --apiserver-cert-extra-sans=127.0.0.1 lets
# kubectl reach 127.0.0.1:6443 (API server binds to 0.0.0.0).
kubeadm init \
  --pod-network-cidr=10.244.0.0/16 \
  --apiserver-cert-extra-sans=127.0.0.1

sed -i 's|server: https://.*:6443|server: https://127.0.0.1:6443|' /etc/kubernetes/admin.conf

# ---------------------------------------------------------------------------
# Patch etcd static pod manifest to bind on 127.0.0.1.
# etcd certs include 127.0.0.1 as SAN; kube-apiserver already uses
# --etcd-servers=https://127.0.0.1:2379.
# ---------------------------------------------------------------------------
ETCD_MANIFEST=/etc/kubernetes/manifests/etcd.yaml

if [ -n "${NODE_IP:-}" ] && [ "$NODE_IP" != "127.0.0.1" ]; then
  sed -i "s|https://${NODE_IP}:2380|https://127.0.0.1:2380|g" "$ETCD_MANIFEST"
  sed -i "s|,https://${NODE_IP}:2379||g" "$ETCD_MANIFEST"
  sed -i "s|https://${NODE_IP}:2379,||g" "$ETCD_MANIFEST"
  sed -i "s|https://${NODE_IP}:|https://127.0.0.1:|g" "$ETCD_MANIFEST"
  echo "Patched etcd manifest: replaced ${NODE_IP} with 127.0.0.1"
  grep 'listen\|advertise\|initial-cluster' "$ETCD_MANIFEST" | grep -v '#' || true
else
  echo "Warning: could not extract node IP; etcd manifest not patched."
fi

export KUBECONFIG=/etc/kubernetes/admin.conf
kubectl apply -f "$CNI_URL"

# ---------------------------------------------------------------------------
# Patch kube-proxy ConfigMap to disable conntrack sysctls.
# The cloud image kernel may not expose /proc/sys/net/netfilter/nf_conntrack_*
# until after nf_conntrack is loaded.  Setting maxPerCore=0, min=0, and the
# TCP timeout fields to 0s makes kube-proxy skip all conntrack sysctl calls,
# avoiding a crash-loop that prevents ClusterIP routing from being set up.
# ---------------------------------------------------------------------------
python3 - <<'PYEOF'
import subprocess, json, sys
r = subprocess.run(
    ['kubectl', '-n', 'kube-system', 'get', 'configmap', 'kube-proxy', '-o', 'json'],
    capture_output=True, text=True)
if r.returncode != 0:
    print('kube-proxy configmap not found, skipping patch', file=sys.stderr)
    sys.exit(0)
cm = json.loads(r.stdout)
cfg = cm['data']['config.conf']
for old, new in [
    ('maxPerCore: null', 'maxPerCore: 0'),
    ('min: null',        'min: 0'),
    ('tcpEstablishedTimeout: null', 'tcpEstablishedTimeout: 0s'),
    ('tcpCloseWaitTimeout: null',   'tcpCloseWaitTimeout: 0s'),
]:
    cfg = cfg.replace(old, new)
cm['data']['config.conf'] = cfg
subprocess.run(['kubectl', 'apply', '-f', '-'], input=json.dumps(cm), text=True, check=True)
print('kube-proxy ConfigMap patched')
PYEOF

kubectl rollout restart daemonset/kube-proxy -n kube-system 2>/dev/null || true
kubectl wait --for=condition=Ready nodes --all --timeout=300s || true

kubectl taint nodes --all node-role.kubernetes.io/control-plane- 2>/dev/null || true
kubectl taint nodes --all node-role.kubernetes.io/master- 2>/dev/null || true

# Copy admin.conf to ubuntu home (KUBECONFIG env already points here).
cp -f /etc/kubernetes/admin.conf /home/ubuntu/.kube/config
chown ubuntu:ubuntu /home/ubuntu/.kube/config

echo "=== Phase 2 complete ==="
