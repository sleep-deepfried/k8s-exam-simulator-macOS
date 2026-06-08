//
//  GuestSetupSheet.swift
//  k8s-exam-simulator
//

import AppKit
import SwiftUI

// MARK: - NoCloud user-data (XK kubeadm bootstrap script body)

private enum NoCloudBootstrap {
    /// Pinned minor for pkgs.k8s.io; bump to align with https://docs.linuxfoundation.org/tc-docs/certification/faq-cka-ckad-cks
    static let kubernetesMinor = "1.31"
    static let flannelManifestURL = "https://github.com/flannel-io/flannel/releases/download/v0.26.4/kube-flannel.yml"

    static let labBootstrapK8sSh: String = """
    #!/bin/bash
    set -euo pipefail
    exec > >(tee -a /var/log/lab-bootstrap-k8s.log) 2>&1

    K8S_MINOR="\(kubernetesMinor)"
    CNI_URL="\(flannelManifestURL)"

    swapoff -a || true
    sed -i '/ swap / s/^/#/' /etc/fstab 2>/dev/null || true

    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \\
      apt-transport-https ca-certificates curl gnupg openssl

    install -d -m 0755 /etc/apt/keyrings
    curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${K8S_MINOR}/deb/Release.key" \\
      | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
    echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${K8S_MINOR}/deb/ /" \\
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

    kubeadm init --pod-network-cidr=10.244.0.0/16 --apiserver-advertise-address=127.0.0.1

    export KUBECONFIG=/etc/kubernetes/admin.conf
    kubectl apply -f "$CNI_URL"
    kubectl wait --for=condition=Ready nodes --all --timeout=300s || true

    kubectl taint nodes --all node-role.kubernetes.io/control-plane- 2>/dev/null || true
    kubectl taint nodes --all node-role.kubernetes.io/master- 2>/dev/null || true

    sed -i '/\\bUEFI\\b\\|\\/boot\\/efi/Id' /etc/fstab 2>/dev/null || true

    mkdir -p /home/ubuntu/.kube
    cp -f /etc/kubernetes/admin.conf /home/ubuntu/.kube/config
    chown ubuntu:ubuntu /home/ubuntu/.kube/config

    if ! grep -q 'k8s-exam-simulator KUBECONFIG' /home/ubuntu/.profile 2>/dev/null; then
      printf '\\n# k8s-exam-simulator KUBECONFIG\\nexport KUBECONFIG=$HOME/.kube/config\\n' >> /home/ubuntu/.profile
    fi
    chown ubuntu:ubuntu /home/ubuntu/.profile
    if ! grep -q 'k8s-exam-simulator KUBECONFIG' /home/ubuntu/.bashrc 2>/dev/null; then
      printf '\\n# k8s-exam-simulator KUBECONFIG\\nexport KUBECONFIG=$HOME/.kube/config\\n' >> /home/ubuntu/.bashrc
    fi
    chown ubuntu:ubuntu /home/ubuntu/.bashrc

    install -d /etc/profile.d
    printf '%s\\n' 'export KUBECONFIG=/home/ubuntu/.kube/config' >/etc/profile.d/k8s-exam-kubeconfig.sh
    chmod 644 /etc/profile.d/k8s-exam-kubeconfig.sh
    if ! grep -q '^KUBECONFIG=/home/ubuntu/.kube/config$' /etc/environment 2>/dev/null; then
      echo 'KUBECONFIG=/home/ubuntu/.kube/config' >> /etc/environment
    fi
    install -d /etc/X11/Xsession.d
    printf '%s\\n' '# k8s-exam-simulator' 'export KUBECONFIG=/home/ubuntu/.kube/config' \\
      >/etc/X11/Xsession.d/45k8s-exam-kubeconfig
    chmod 644 /etc/X11/Xsession.d/45k8s-exam-kubeconfig
    install -d /home/ubuntu/.config/environment.d
    printf '%s\\n' 'KUBECONFIG=/home/ubuntu/.kube/config' >/home/ubuntu/.config/environment.d/k8s-exam.conf
    chown -R ubuntu:ubuntu /home/ubuntu/.config/environment.d

    cat >/usr/local/bin/k <<'KW'
    #!/bin/sh
    export KUBECONFIG=/home/ubuntu/.kube/config
    exec /usr/bin/kubectl \"$@\"
    KW
    chmod 0755 /usr/local/bin/k

    if ! grep -q "^alias k=kubectl" /home/ubuntu/.bashrc 2>/dev/null; then
      printf '\\n# k8s-exam-simulator\\nalias k=kubectl\\n' >> /home/ubuntu/.bashrc
    fi
    chown ubuntu:ubuntu /home/ubuntu/.bashrc

    if ! grep -q 'k8s-exam-simulator KUBECONFIG' /etc/security/pam_env.conf 2>/dev/null; then
      printf '\\n# k8s-exam-simulator KUBECONFIG\\nKUBECONFIG DEFAULT=/home/ubuntu/.kube/config\\n' \\
        >>/etc/security/pam_env.conf
    fi

    cat >> /home/ubuntu/.inputrc << 'EOFRC'
    set enable-bracketed-paste off
    EOFRC
    chown ubuntu:ubuntu /home/ubuntu/.inputrc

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
      local DEV=\"$1\"
      [ -z \"$DEV\" ] && return 0
      command -v resolvectl >/dev/null 2>&1 && resolvectl dns \"$DEV\" 8.8.8.8 1.1.1.1 2>/dev/null || true
    }

    apply_nm_dns() {
      local DEV=\"$1\"
      [ -z \"$DEV\" ] && return 0
      apply_resolvectl_dns \"$DEV\"
      command -v nmcli >/dev/null 2>&1 || return 0
      systemctl is-active --quiet NetworkManager 2>/dev/null || return 0
      while IFS= read -r line; do
        [ -z \"$line\" ] && continue
        con_dev=\"${line%%:*}\"
        con_name=\"${line#*:}\"
        [ \"$con_dev\" = \"$DEV\" ] || continue
        nmcli con mod \"$con_name\" ipv4.ignore-auto-dns yes ipv4.dns \"8.8.8.8 1.1.1.1\" 2>/dev/null || true
        nmcli con up \"$con_name\" 2>/dev/null || true
        break
      done < <(nmcli -t -f DEVICE,NAME con show --active 2>/dev/null || true)
    }

    sleep 2
    command -v netplan >/dev/null 2>&1 && netplan apply 2>/dev/null || true
    DEV=$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}' || true)
    if [ -z \"${DEV:-}\" ]; then
      DEV=$(ip -o link show 2>/dev/null | awk -F': ' '$2!=\"lo\"{n=$2; sub(/@.*/,\"\",n); print n; exit}' || true)
    fi
    [ -z \"${DEV:-}\" ] && exit 0
    apply_resolvectl_dns \"$DEV\"
    apply_nm_dns \"$DEV\"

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
      [ -n \"${DEV:-}\" ] && apply_resolvectl_dns \"$DEV\"
      [ -n \"${DEV:-}\" ] && apply_nm_dns \"$DEV\"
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
    systemctl daemon-reload
    systemctl enable k8s-exam-net-refresh.service
    systemctl start k8s-exam-net-refresh.service 2>/dev/null || true

    if command -v lightdm >/dev/null 2>&1; then
      DEBIAN_FRONTEND=noninteractive apt-get install -y -qq lightdm-gtk-greeter 2>/dev/null || true

      install -d /etc/lightdm/lightdm.conf.d
      printf '%s\\n' \\
        '[Seat:*]' \\
        'greeter-session=lightdm-gtk-greeter' \\
        'greeter-show-manual-login=false' \\
        'autologin-user=ubuntu' \\
        'autologin-user-timeout=0' \\
        'autologin-session=xfce' \\
        'user-session=xfce' \\
        >/etc/lightdm/lightdm.conf.d/zz-k8s-exam-autologin.conf
      printf '%s\\n' \\
        '[Seat:seat0]' \\
        'greeter-session=lightdm-gtk-greeter' \\
        'greeter-show-manual-login=false' \\
        'autologin-user=ubuntu' \\
        'autologin-user-timeout=0' \\
        'autologin-session=xfce' \\
        'user-session=xfce' \\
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
      printf '%s\\n' '[User]' 'Session=xfce' 'XSession=xfce' 'SystemAccount=false' \\
        >/var/lib/AccountsService/users/ubuntu
      chmod 644 /var/lib/AccountsService/users/ubuntu
      systemctl restart accounts-daemon 2>/dev/null || true
    fi

    if command -v xfce4-session >/dev/null 2>&1; then
      update-alternatives --install /usr/bin/x-session-manager x-session-manager /usr/bin/xfce4-session 60 2>/dev/null || true
      update-alternatives --set x-session-manager /usr/bin/xfce4-session 2>/dev/null || true
    fi

    cat >/usr/local/bin/k8s-exam-open-firefox-docs <<'FFX'
    #!/bin/sh
    sleep 4
    URL=https://kubernetes.io/docs/
    if [ -x /snap/bin/firefox ]; then exec /snap/bin/firefox --new-window \"$URL\"; fi
    if command -v firefox >/dev/null 2>&1; then exec firefox --new-window \"$URL\"; fi
    exit 0
    FFX
    chmod 0755 /usr/local/bin/k8s-exam-open-firefox-docs

    install -d /home/ubuntu/.config/autostart /etc/xdg/autostart
    for d in /home/ubuntu/.config/autostart /etc/xdg/autostart; do
      printf '%s\\n' \\
        '[Desktop Entry]' \\
        'Type=Application' \\
        'Version=1.0' \\
        'Name=Terminal' \\
        'Comment=k8s-exam-simulator' \\
        'Exec=xfce4-terminal' \\
        'Terminal=false' \\
        'StartupNotify=false' \\
        'OnlyShowIn=XFCE;' \\
        'X-GNOME-Autostart-enabled=true' \\
        >\"$d/k8s-exam-terminal.desktop\"
      printf '%s\\n' \\
        '[Desktop Entry]' \\
        'Type=Application' \\
        'Version=1.0' \\
        'Name=Kubernetes documentation' \\
        'Comment=kubernetes.io/docs' \\
        'Exec=/usr/local/bin/k8s-exam-open-firefox-docs' \\
        'Terminal=false' \\
        'StartupNotify=false' \\
        'OnlyShowIn=XFCE;' \\
        'X-GNOME-Autostart-enabled=true' \\
        >\"$d/k8s-exam-firefox-docs.desktop\"
    done
    chown -R ubuntu:ubuntu /home/ubuntu/.config
    chmod 644 /etc/xdg/autostart/k8s-exam-terminal.desktop /etc/xdg/autostart/k8s-exam-firefox-docs.desktop

    cat > /etc/systemd/system/serial-getty@hvc0.service << 'EOF'
    [Unit]
    Description=Serial Getty on hvc0
    BindsTo=dev-hvc0.device
    After=dev-hvc0.device systemd-user-sessions.service

    [Service]
    ExecStart=-/sbin/agetty --autologin ubuntu --noclear hvc0 $TERM
    Type=idle
    Restart=always
    RestartSec=0
    StandardInput=tty
    StandardOutput=tty
    TTYPath=/dev/hvc0
    TTYReset=yes
    TTYVHangup=yes
    KillMode=process
    IgnoreSIGPIPE=no
    SendSIGHUP=yes

    [Install]
    WantedBy=getty.target
    EOF
    systemctl stop systemd-timesyncd.service 2>/dev/null || true
    systemctl disable systemd-timesyncd.service 2>/dev/null || true
    systemctl mask systemd-timesyncd.service 2>/dev/null || true

    systemctl daemon-reload
    systemctl enable serial-getty@hvc0.service
    systemctl restart serial-getty@hvc0.service 2>/dev/null || true
    """

    /// Same script as `labBootstrapK8sSh` (golden-disk / CKAD NoCloud); includes XFCE, LightDM, serial hvc0.
    static var ckadHeadlessBootstrapSh: String { labBootstrapK8sSh }

    /// Indent shell lines for YAML `content: |` under `write_files` (six spaces from column 0).
    static func yamlIndented(_ script: String) -> String {
        let pad = "      "
        return script
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { pad + $0 }
            .joined(separator: "\n")
    }

    static func yamlIndentedScriptBody() -> String {
        yamlIndented(labBootstrapK8sSh)
    }

    /// Full `#cloud-config` block for copy-paste (password + desktop packages + kubeadm bootstrap).
    static var userDataCloudConfig: String {
        """
#cloud-config
password: ChangeMeStrong!
chpasswd:
  expire: false
ssh_pwauth: true
package_update: true
packages:
  - xfce4
  - lightdm
  - lightdm-gtk-greeter
  - firefox
  - apt-transport-https
  - ca-certificates
  - curl
  - gnupg
  - openssl
write_files:
  - path: /usr/local/sbin/lab-bootstrap-k8s.sh
    permissions: '0755'
    content: |
\(yamlIndentedScriptBody())
runcmd:
  - [ bash, /usr/local/sbin/lab-bootstrap-k8s.sh ]
"""
    }

    /// `#cloud-config` aligned with `build-golden-disk.sh` (XFCE + kubeadm + poweroff after first boot).
    static var ckadHeadlessUserDataCloudConfig: String {
        """
#cloud-config
password: ChangeMeStrong!
chpasswd:
  expire: false
ssh_pwauth: true
package_update: true
packages:
  - xfce4
  - lightdm
  - lightdm-gtk-greeter
  - firefox
  - apt-transport-https
  - ca-certificates
  - curl
  - gnupg
  - openssl
write_files:
  - path: /usr/local/sbin/lab-bootstrap-k8s.sh
    permissions: '0755'
    content: |
\(yamlIndented(ckadHeadlessBootstrapSh))
runcmd:
  - [ bash, /usr/local/sbin/lab-bootstrap-k8s.sh ]
  - [ bash, -c, "touch /etc/cloud/cloud-init.disabled; systemctl mask systemd-networkd-wait-online.service 2>/dev/null || true; systemctl poweroff" ]
"""
    }
}

enum GuestSetupCopyText {
    /// CKA-style: virtiofs + kubectl against a kubeadm cluster (skip installer lines if NoCloud/golden already ran).
    static let kubeadmVirtiofsScript = """
    # If the cluster was already provisioned (NoCloud / golden disk), skip to "Mount virtiofs" below.

    # --- Upstream Kubernetes (kubeadm) — condensed; full steps: https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/install-kubeadm/
    sudo apt update
    sudo apt install -y apt-transport-https ca-certificates curl gnupg openssl
    sudo install -d -m 0755 /etc/apt/keyrings
    curl -fsSL https://pkgs.k8s.io/core:/stable:/v\(NoCloudBootstrap.kubernetesMinor)/deb/Release.key \\
      | sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
    echo 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v\(NoCloudBootstrap.kubernetesMinor)/deb/ /' \\
      | sudo tee /etc/apt/sources.list.d/kubernetes.list
    sudo apt update
    sudo apt install -y containerd
    sudo mkdir -p /etc/containerd
    containerd config default | sudo tee /etc/containerd/config.toml >/dev/null
    sudo sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
    sudo systemctl enable --now containerd
    sudo apt install -y kubelet kubeadm kubectl
    sudo apt-mark hold kubelet kubeadm kubectl

    sudo kubeadm init --pod-network-cidr=10.244.0.0/16 --apiserver-advertise-address=127.0.0.1
    mkdir -p "$HOME/.kube"
    sudo cp -i /etc/kubernetes/admin.conf "$HOME/.kube/config"
    sudo chown "$(id -u):$(id -g)" "$HOME/.kube/config"
    grep -q 'k8s-exam-simulator KUBECONFIG' "$HOME/.profile" 2>/dev/null || echo 'export KUBECONFIG=$HOME/.kube/config # k8s-exam-simulator KUBECONFIG' >> "$HOME/.profile"
    grep -q 'k8s-exam-simulator KUBECONFIG' "$HOME/.bashrc" 2>/dev/null || echo 'export KUBECONFIG=$HOME/.kube/config # k8s-exam-simulator KUBECONFIG' >> "$HOME/.bashrc"
    echo 'export KUBECONFIG=$HOME/.kube/config' | sudo tee /etc/profile.d/k8s-exam-kubeconfig.sh >/dev/null
    printf '%s\\n' '#!/bin/sh' 'export KUBECONFIG=/home/ubuntu/.kube/config' 'exec /usr/bin/kubectl \"$@\"' | sudo tee /usr/local/bin/k >/dev/null
    sudo chmod 0755 /usr/local/bin/k
    kubectl apply -f \(NoCloudBootstrap.flannelManifestURL)
    kubectl taint nodes --all node-role.kubernetes.io/control-plane- 2>/dev/null || true

    # Mount the Lab Scenarios folder shared from macOS (virtiofs tag: \(LabVMResources.virtioFileSystemTag))
    sudo mkdir -p /mnt/lab
    sudo mount -t virtiofs \(LabVMResources.virtioFileSystemTag) /mnt/lab

    # Example: apply manifests from your Mac project (same files appear under /mnt/lab)
    # kubectl apply -f /mnt/lab/scenarios/

    # Optional: kubeconfig on the Mac (adjust server: URL / TLS for NAT)
    # sudo cp /etc/kubernetes/admin.conf /mnt/lab/admin.conf
    """

    /// CKA-style practice: GUI with terminal + browser for docs (you enforce doc discipline yourself).
    static let examStyleScript = """
    # Exam-style workflow: graphical session + terminal + browser inside the guest.
    # Use the "Bundle VM + display" tab so the virtio framebuffer is visible.
    #
    # Prerequisite: you must be able to log in (cloud-init NoCloud seed, or passwd).
    # Official Ubuntu cloud images have no default password — see README.
    #
    # For XFCE + kubeadm in one automated first boot, prefer Guest setup → NoCloud login (full user-data).

    sudo apt update
    sudo apt install -y xfce4 lightdm lightdm-gtk-greeter firefox

    # Still seeing the purple Ubuntu (GNOME) desktop? GDM stays default until you switch to LightDM:
    # echo '/usr/sbin/lightdm' | sudo tee /etc/X11/default-display-manager
    # echo "lightdm lightdm/shared/default-x-display-manager select /usr/sbin/lightdm" | sudo debconf-set-selections
    # sudo systemctl disable gdm3.service
    # sudo systemctl enable lightdm.service
    # sudo install -d /etc/lightdm/lightdm.conf.d
    # printf '%s\\n' '[Seat:*]' 'user-session=xfce' | sudo tee /etc/lightdm/lightdm.conf.d/50-xfce-session.conf
    # sudo reboot

    # Reboot, sign in on the graphical session, then use Guest setup → "Kubernetes (kubeadm) + virtiofs"
    # for the kubeadm / CNI / kubeconfig sequence (or run those steps before reboot if you prefer).
    #
    # Discipline: in Firefox, only open URLs allowed on your exam (CNCF / Linux Foundation handbook).

    # Optional — faster boot if systemd waits forever on "network online":
    # sudo systemctl mask systemd-networkd-wait-online.service
    """

    /// CKAD headless: no desktop — use the app's serial console as your terminal.
    static let ckadHeadlessScript = """
    # CKAD headless NoCloud seed — no desktop, no display manager.
    # The app's serial console IS your terminal; no GUI inside the guest needed.
    # First boot is faster than the desktop setup (~5 min vs ~15 min).

    # 1) Create two files in an empty folder (e.g. ~/nocloud-ckad/):

    # --- meta-data ---
    instance-id: ckad-exam-1
    local-hostname: ubuntu
    dsmode: local

    # --- user-data --- (filename must be exactly: user-data)

    \(NoCloudBootstrap.ckadHeadlessUserDataCloudConfig)

    # 2) Build seed.img (vfat: virtio-blk + default iso9660 often fails to mount on aarch64 QEMU):
    #    docker run --rm -v "$PWD":/work -w /work ubuntu:24.04 bash -c \\
    #      'apt-get update -qq && apt-get install -y -qq cloud-image-utils dosfstools mtools && cloud-localds --filesystem vfat seed.img user-data meta-data'

    # 3) Copy seed.img next to writable-disk.raw:
    #    ~/Library/Application Support/com.earljohnpulido.app.k8s-exam-simulator/seed.img

    # 4) Start the VM (Lab Setup tab). First boot installs containerd + kubeadm and runs kubeadm init.
    #    Login via the serial console: ubuntu / ChangeMeStrong!

    # 5) Create the exam namespace once the cluster is ready:
    #    kubectl create namespace ckad

    # 6) Remove seed.img after success so cloud-init does not re-run on next boot.
    """

    /// Build `seed.img` on your Mac; app attaches it read-only as a 2nd virtio disk.
    static let nocloudScript = """
    # 1) Create two files in an empty folder (e.g. ~/nocloud-build/):

    # --- meta-data ---
    instance-id: k8s-exam-1
    local-hostname: ubuntu
    dsmode: local

    # --- user-data --- (filename must be exactly: user-data)
    # Same style as cloud-init QEMU tutorial (default user = ubuntu on Ubuntu images):
    # https://cloudinit.readthedocs.io/en/latest/tutorial/qemu.html
    #
    # Below: password login + XFCE desktop + single-node kubeadm (Flannel CNI). First boot is slow (apt + kubeadm init).

    \(NoCloudBootstrap.userDataCloudConfig)

    # 2) Build seed.img (vfat avoids "Failed to mount /dev/vdb" + DataSourceNone on virtio-blk):
    #    docker run --rm -v "$PWD":/work -w /work ubuntu:24.04 bash -c \\
    #      'apt-get update -qq && apt-get install -y -qq cloud-image-utils dosfstools mtools && cloud-localds --filesystem vfat seed.img user-data meta-data'

    # 3) Copy seed.img next to writable-disk.raw:
    #    ~/Library/Application Support/com.earljohnpulido.app.k8s-exam-simulator/seed.img

    # 4) Start the VM; first boot runs cloud-init. Login: ubuntu / ChangeMeStrong!

    # 5) After success: remove seed.img so cloud-init does not keep re-applying the same seed.
    #    Mount virtiofs and apply labs: Guest setup → "Kubernetes (kubeadm) + virtiofs" (mount section only).

    # Canonical copies of meta-data / user-data also live under scripts/golden-disk/ for scripts/build-golden-disk.sh
    """
}

private enum GuestSetupPanel: String, CaseIterable {
    case kubeadmVirtiofs = "Kubernetes (kubeadm) + virtiofs"
    case examStyle = "Exam-style"
    case nocloud = "NoCloud login"
    case ckadHeadless = "CKAD (headless)"
}

struct GuestSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var panel: GuestSetupPanel = .kubeadmVirtiofs

    private var activeScript: String {
        switch panel {
        case .kubeadmVirtiofs: GuestSetupCopyText.kubeadmVirtiofsScript
        case .examStyle:       GuestSetupCopyText.examStyleScript
        case .nocloud:         GuestSetupCopyText.nocloudScript
        case .ckadHeadless:    GuestSetupCopyText.ckadHeadlessScript
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Topic", selection: $panel) {
                    ForEach(GuestSetupPanel.allCases, id: \.self) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .padding()

                ScrollView {
                    Text(activeScript)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
            .navigationTitle("Guest setup")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Copy script") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(activeScript, forType: .string)
                    }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 400)
    }
}
