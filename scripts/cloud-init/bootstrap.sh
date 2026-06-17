#!/usr/bin/env bash
# First-boot bootstrap for the k8s-exam lean image. Runs once via cloud-init.
# Installs k3s (single node), wires the exam user's kubectl env, enables the
# vsock grading agent, and writes a self-check log the app can surface.
set -euxo pipefail

K3S_VERSION="${K3S_VERSION:-}"   # empty = latest stable channel

# --- k3s: single-node, world-readable kubeconfig, no traefik (not needed for CKAD) ---
# k3s bundles flannel + its own iptables handling; the guest's own kernel has
# netfilter modules (EFI boot loads the matching /lib/modules), so this works
# where the old direct-kernel bundle could not.
curl -sfL https://get.k3s.io | \
  INSTALL_K3S_EXEC="--write-kubeconfig-mode 644 --disable traefik" \
  ${K3S_VERSION:+INSTALL_K3S_VERSION="$K3S_VERSION"} sh -

# --- exam user (ubuntu) kubectl environment ---
# k3s already symlinks /usr/local/bin/kubectl, crictl, ctr.
cat >/etc/profile.d/99-k8s-exam.sh <<'EOF'
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
alias k=kubectl
source <(kubectl completion bash 2>/dev/null) || true
complete -o default -F __start_kubectl k 2>/dev/null || true
EOF

# --- in-guest XFCE desktop (shown via the virtio-GPU framebuffer) ---
# NOTE: this is a large first-boot install (X + XFCE + browser, several hundred MB)
# and needs internet. It re-introduces desktop weight the lean build had dropped.
export DEBIAN_FRONTEND=noninteractive
apt-get update -y || true
# epiphany-browser is a real .deb (no snap) — far more reliable in a VM than snap Firefox.
apt-get install -y --no-install-recommends \
  xfce4 xfce4-terminal xfce4-goodies \
  lightdm lightdm-gtk-greeter \
  dbus-x11 epiphany-browser || true

# LightDM: autologin ubuntu straight into an XFCE session.
groupadd -f autologin
groupadd -f nopasswdlogin
usermod -aG autologin,nopasswdlogin ubuntu || true
mkdir -p /etc/lightdm/lightdm.conf.d
cat >/etc/lightdm/lightdm.conf.d/50-k8s-exam.conf <<'EOF'
[Seat:*]
autologin-user=ubuntu
autologin-user-timeout=0
autologin-session=xfce
user-session=xfce
EOF
systemctl enable lightdm.service || true
systemctl set-default graphical.target || true

# Autostart a docs browser + terminal inside the XFCE session.
mkdir -p /home/ubuntu/.config/autostart
cat >/home/ubuntu/.config/autostart/k8s-exam-docs.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Kubernetes docs
Exec=epiphany-browser https://kubernetes.io/docs/
X-GNOME-Autostart-enabled=true
EOF
cat >/home/ubuntu/.config/autostart/k8s-exam-terminal.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Terminal
Exec=xfce4-terminal
X-GNOME-Autostart-enabled=true
EOF
chown -R ubuntu:ubuntu /home/ubuntu/.config

# Bring the desktop up now (set-default only affects the next boot) so XFCE appears
# on the framebuffer without requiring a manual reboot after first-boot provisioning.
systemctl start lightdm.service || true

# --- serial console: autologin shell on hvc0 (the VZ virtio console) ---
# The in-app Terminal talks to /dev/hvc0; give it a passwordless ubuntu shell.
mkdir -p /etc/systemd/system/serial-getty@hvc0.service.d
cat >/etc/systemd/system/serial-getty@hvc0.service.d/autologin.conf <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin ubuntu --noclear %I 115200 linux
EOF
# Also surface kernel boot messages on hvc0 on subsequent boots.
if [ -f /etc/default/grub ]; then
  sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT="console=tty1 console=hvc0"/' /etc/default/grub
  update-grub || true
fi

# --- vsock grading agent ---
chmod 0755 /usr/local/bin/k8s-exam-agent
systemctl daemon-reload
systemctl enable --now k8s-exam-agent.service
systemctl enable serial-getty@hvc0.service || true
systemctl restart serial-getty@hvc0.service || true

# --- self-check log (app surfaces this if the cluster looks unhealthy) ---
{
  echo "== k8s-exam first-boot self-check =="
  date -u
  echo "kernel: $(uname -r)"
  if iptables -L >/dev/null 2>&1; then echo "netfilter: OK"; else echo "netfilter: MISSING"; fi
  echo -n "k3s node: "
  for _ in $(seq 1 60); do
    if KUBECONFIG=/etc/rancher/k3s/k3s.yaml kubectl get nodes >/dev/null 2>&1; then break; fi
    sleep 5
  done
  KUBECONFIG=/etc/rancher/k3s/k3s.yaml kubectl get nodes --no-headers 2>&1 || echo "k3s: not ready"
  if getent hosts kubernetes.io >/dev/null 2>&1; then echo "dns: OK"; else echo "dns: FAIL"; fi
} >/var/log/k8s-exam-selfcheck.log 2>&1 || true
