# k8s Exam Simulator (macOS)

SwiftUI app that runs a **Linux VM** with [Virtualization.framework](https://developer.apple.com/documentation/virtualization): **2 vCPUs**, **8 GiB RAM**, **NAT** networking, a **raw** virtio disk, **virtio console** serial I/O in the UI, and a **shared Lab Scenarios folder** via **Virtio FS** (`VZVirtioFileSystemDeviceConfiguration` with tag `labscenarios`).

**Requirements:** Apple Silicon Mac, macOS with Linux guest support, Xcode 17+ (project targets macOS 26). Entitlement: `com.apple.security.virtualization`. App sandbox is **disabled** so the VM can open kernel, initrd, and disk paths you choose.

## Bundle VM (`VMManager`)

Add `**vmlinuz`**, `**initrd.img`**, and a disk template (`**disk.raw**`, `**disk.img**`, or `**disk**`) to the app target’s Copy Bundle Resources. `[VMManager](k8s-exam-simulator/Virtualization/VMManager.swift)` resolves them with `Bundle.main.url`, copies the disk once to Application Support as a writable image, and boots Linux with `VZVirtioConsoleDeviceSerialPortConfiguration` (serial), `VZVirtioGraphicsDeviceConfiguration` + USB keyboard/pointer (for `**VZVirtualMachineView**`), and NAT. In the UI, open the **Bundle VM + display** tab to start/stop from the sidebar and see framebuffer + serial.

## Quick start

1. Open `k8s-exam-simulator.xcodeproj` and run the **k8s-exam-simulator** scheme.
2. Use **Choose…** to set **kernel** (`vmlinuz`), **initrd**, **disk** (`.raw`), and **Lab Scenarios** directory (repo `[labs/](labs/)` is a good default).
3. **Start VM** and use the serial console; focus the console pane to type into the guest.
4. **Break Lab (serial)** sends `systemctl stop kubelet` over the console (valid for **kubeadm**-style clusters).
5. Open **Guest setup** for copy-paste scripts (**Kubernetes (kubeadm) + virtiofs**, **Exam-style** desktop, **NoCloud login**).

### CKAD exam & Playground (Lab VM + framebuffer)

**Kubernetes Playground** and the **CKAD exam** screen use `[LabManager](k8s-exam-simulator/Lab/LabManager.swift)`: they show a **Guest display** pane (`VZVirtualMachineView`) when the hypervisor accepts **virtio GPU + USB** input. **Playground** stacks **Serial console (hvc0)** below the display. **CKAD** uses a horizontal split: **question** on the left, **guest display** on the right with a **collapsible** serial section (collapsed by default) for debugging. If the first boot attempt fails (same as Bundle VM), the app falls back to **serial + virtiofs**, then **serial only**; the display pane then shows a **Serial-only mode** message—expand serial in CKAD or use the Playground console.

The **golden disk** built by `[scripts/build-golden-disk.sh](scripts/build-golden-disk.sh)` installs **XFCE**, **LightDM**, and **Firefox** via cloud-init and configures LightDM for an XFCE session so the framebuffer is useful. On login, **`/etc/xdg/autostart`** and **`~/.config/autostart`** launch **xfce4-terminal** and **`k8s-exam-open-firefox-docs`** (snap or deb Firefox) on **[kubernetes.io/docs](https://kubernetes.io/docs/)**. **If you see an “Activities” top bar**, you are in **GNOME**, not XFCE — the bootstrap uses **`zz-k8s-exam-autologin.conf`** and **`update-alternatives`** for **`x-session-manager`** so **XFCE** wins after a rebuild. **Re-run `./scripts/build-golden-disk.sh --all`** after changing bootstrap scripts (it replaces **`writable-disk.raw`** under Application Support).

Bootstrap runs **`kubeadm init` with `--apiserver-advertise-address=127.0.0.1`** so `kubectl` in the guest works under **Apple VZ NAT** (the disk is first provisioned under QEMU SLIRP, where the old default would bake in a stale API IP). **Rebuild the golden disk** (or re-init the cluster) if you still have a `writable-disk.raw` from before that change.

The same bootstrap adds **`/etc/netplan/99-k8s-exam-dns.yaml`** (static DNS on **`enp0s1`** for **systemd-networkd**), **`systemd-resolved` fallback**, and **`k8s-exam-net-refresh.service`** so **Firefox and apt** resolve under **VZ NAT**. **Rebuild** if the guest still shows “no internet” on an older image. If the **Mac host** has no route (VPN, captive portal, firewall), the guest cannot reach the public internet regardless.

**After a golden rebuild**, quick guest checks: `ping -c1 8.8.8.8`, `getent hosts google.com`, `env | grep KUBECONFIG`, `kubectl get ns`, `command -v k`.

Kernel command line is `root=/dev/vda1 rw console=hvc0` (typical Ubuntu GPT image). If your root is elsewhere, change `LabVMConfigurationFactory.swift`.

## Exam-style practice (browser + terminal, CKA-oriented)

Real CNCF exams give you a **browser** (allowed doc sites only) and **terminal** in their hosted UI. This app does not replicate proctoring; you approximate the workflow with **XFCE**, **Firefox**, and an **upstream Kubernetes** control plane via **kubeadm** (closer to CKA than a lightweight distro bundle).

1. **Log in** to the guest — see **NoCloud login** below (Ubuntu cloud images have **no default password**).
2. Use **Bundle VM + display** so the **virtio GPU** framebuffer is shown.
3. **Guest setup → Exam-style**: install **XFCE**, **LightDM**, and **Firefox**; use **Guest setup → Kubernetes (kubeadm) + virtiofs** for the cluster steps (or use **NoCloud** below to automate desktop + kubeadm on first boot). If the session still looks like the default **Ubuntu (GNOME)** desktop, **GDM** is still the display manager — uncomment and run the **LightDM / Xfce session** block in **Exam-style** (or rebuild `**seed.img`** / rerun bootstrap so `**lab-bootstrap-k8s.sh`** can switch the DM), then **reboot**.
4. **Discipline:** in the browser, only open URLs allowed on your exam (see the current **CNCF / Linux Foundation** handbook).
5. **Lab VM serial** remains useful for headless **Break Lab** drills.

**RAM:** The VM is configured with **8 GiB** to run **XFCE + Firefox + etcd + kube-apiserver + kubelet + containerd**. Heavy workloads may still trigger memory pressure; close unused apps in the guest if needed.

## NoCloud login (`seed.img`)

The app looks for `**seed.img`** in the same Application Support folder as `**writable-disk.raw`**. If present, it is attached as a **second, read-only** virtio disk so **cloud-init** can apply `**user-data`** / `**meta-data`**.

The **Guest setup → NoCloud login** text includes a full `**user-data`** example: `**ubuntu` password**, **XFCE desktop packages**, and a `**write_files` + `runcmd`** bootstrap that installs **containerd**, **kubeadm** / **kubelet** / **kubectl** (pkgs.k8s.io, **v1.31** minor — bump to match the [LF CKA environment version](https://docs.linuxfoundation.org/tc-docs/certification/faq-cka-ckad-cks)), runs `**kubeadm init`**, applies Flannel, removes the control-plane taint for single-node use, and copies `**admin.conf`** for user `**ubuntu**`. **First boot can take a long time** (many packages + cluster bring-up).

This matches the **cloud-init** model described in [New user tutorial with QEMU](https://cloudinit.readthedocs.io/en/latest/tutorial/qemu.html). **Virtualization.framework** does not expose the same SMBIOS hook as that tutorial, so here we use `**user-data` / `meta-data`** packaged with `**cloud-localds`** into `**seed.img**` ([NoCloud](https://docs.cloud-init.io/en/latest/reference/datasources/nocloud.html)).

1. Follow **Guest setup → NoCloud login** in the app (or use the canonical files under `[scripts/golden-disk/](scripts/golden-disk/)`) and build `**seed.img`** (`docker … cloud-localds` or `cloud-localds` on PATH).
2. Place `**seed.img`** at `~/Library/Application Support/<your.bundle.id>/seed.img`.
3. **Start VM** (or Bundle VM); first boot runs cloud-init. Login: `**ubuntu`** / the password in `**user-data`**.
4. After success, **remove `seed.img`** if you do not want cloud-init to keep re-applying the same seed.
5. Mount the lab share: **Guest setup → Kubernetes (kubeadm) + virtiofs** — use only the **virtiofs mount** section if the cluster already exists.

## Golden disk build (`scripts/build-golden-disk.sh`)

Optional pipeline to produce `**seed.img`** and a **resized** Ubuntu **Jammy arm64** cloud image as `**golden-disk.raw`** (default **20 GiB**, overridable with `**DISK_GIB`**). Requires `**curl`**, `**qemu-img**` (e.g. `brew install qemu`), and `**cloud-localds**` (host install or Docker, as in the NoCloud section).

```bash
cd scripts
./build-golden-disk.sh --all      # seed + disk (output under scripts/.golden-build/)
./build-golden-disk.sh --seed-only
./build-golden-disk.sh --disk-only
```

- Canonical bootstrap shell: `[scripts/golden-disk/lab-bootstrap-k8s.sh](scripts/golden-disk/lab-bootstrap-k8s.sh)` (keep in sync with `GuestSetupSheet.swift`’s embedded script). The seed’s `packages` include **xfce4**, **lightdm**, **firefox** plus kubeadm prerequisites; the script enables **LightDM + XFCE**, **serial-getty on hvc0**, **masks `systemd-timesyncd`** (mitigates a rare guest kernel panic under VZ), and initializes the API server on **127.0.0.1**.
- After expanding the disk image, repair GPT if needed: `**sgdisk -e`** on the template (see below).

**CI:** `[.github/workflows/golden-disk.yml](.github/workflows/golden-disk.yml)` runs on `**workflow_dispatch`** on **ubuntu-latest**, installs `**qemu-utils`** and `**cloud-image-utils`**, runs `**build-golden-disk.sh --all**`, and uploads `**seed.img**` + `**golden-disk.raw**` as artifacts (short retention).

**Ubuntu cloud images** are subject to Canonical’s terms; do not redistribute built artifacts without checking their licensing and your distribution channel requirements.

### Root mount / initramfs / GPT

- `**mount: mounting /dev/vda … Invalid argument`**: you almost always need `**root=/dev/vda1`** (or `PARTUUID=…` from the image), not `root=/dev/vda`, when the disk is partitioned.
- `**GPT: … Alt. header is not at the end of the disk**`: the image was **expanded** without moving the backup GPT. Repair the **template** `disk.raw`, then **delete** the copied `writable-disk.raw` under Application Support so the app recopies it, or repair the writable file in place:
  - With **gptfdisk**: `sgdisk -e /path/to/disk.raw`

## Directory share note

Apple’s public API for sharing a host folder with a Linux guest is `**VZVirtioFileSystemDeviceConfiguration`** (not `VZVirtioDirectoryShareConfiguration`). Behavior matches virtiofs: in the guest, `mount -t virtiofs labscenarios /mnt/lab`.