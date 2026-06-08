# [CLAUDE.md](http://CLAUDE.md)

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Test

This is a native macOS SwiftUI app built exclusively with Xcode — there is no Makefile, npm, or CLI build tooling.

- **Build/Run:** Open `k8s-exam-simulator.xcodeproj` in Xcode 17+ and run the `k8s-exam-simulator` scheme. Requires macOS 14+ on Apple Silicon.
- **Tests:** Run via Xcode Test Navigator. Unit tests use Swift Testing framework (`k8s-exam-simulatorTests/`). UI tests are in `k8s-exam-simulatorUITests/`.
- **Golden disk (VM disk image):** `scripts/build-golden-disk.sh`
  - **Bundle kernel first:** `./scripts/fetch-bundle-kernel.sh` — Docker (`linux/arm64` `ubuntu:22.04`) installs `linux-image-generic`, adds **`nls_iso8859-1`** / **`nls_cp437`** to the initramfs (so **`/boot/efi`** vfat can mount during direct-kernel QEMU / first boot), forces **`COMPRESS=gzip`** for initrd (Virtualization.framework is unreliable with **zstd** initrds), **gunzips** `/boot/vmlinuz` into Resources (VZ needs an uncompressed kernel image, not gzip-wrapped), then writes `vmlinuz` + `initrd.img` into `k8s-exam-simulator/Resources/`. Requires Docker Desktop.
  - `./build-golden-disk.sh --all` — builds both cloud-init seed and resized Ubuntu disk
  - `./build-golden-disk.sh --seed-only` / `--disk-only` for partial builds
  - Requires: `qemu-img` and `cloud-localds` (or Docker as fallback)

## Architecture

The app provides a macOS GUI for running Linux VMs using Apple's **Virtualization.framework** (Apple Silicon only).

### Two parallel VM managers

`**LabManager`** (`Lab/LabManager.swift`) manages a *Lab VM* whose kernel/initrd/disk paths are chosen by the user at runtime. It exposes start/stop/pause/resume, a "Break Lab" action (sends `systemctl stop kubelet` over serial), `virtualMachine` for `VZVirtualMachineView`, and `hasVirtioFramebuffer` when the GPU path succeeded. It uses the same **multi-attempt** start order as `VMManager`: GPU+virtiofs → serial+virtiofs → serial-only.

`**VMManager`** (`Virtualization/VMManager.swift`) manages a *Bundle VM* whose resources are embedded in the app bundle. It uses the same multi-attempt fallback when starting. Exposes a `VZVirtualMachineView` framebuffer display.

Both managers share a `Phase` state machine: `idle → starting → running → stopping/pausing/resuming → failed`.

### Configuration pipeline

`LabVMConfigurationFactory.makeConfiguration()` builds a `VZVirtualMachineConfiguration` for each VM start:

- **Hardware:** 2 vCPUs, 8 GiB RAM, virtio-blk disk (writable copy in Application Support), NAT network, virtio console serial I/O
- **Optional:** virtio GPU + XHCI USB (keyboard/pointer) for Lab or Bundle VM display when `interactiveDisplay` is true; virtiofs tag `"labscenarios"` for the host lab folder; a NoCloud seed disk (`seed.img`) for cloud-init bootstrap

The first time the Bundle VM starts, the bundled disk template is copied to Application Support so the original is never modified.

### Serial I/O

Both VMs communicate via pipes connected to the kernel's `console=hvc0`. Guest output streams via `readabilityHandler` into a `consoleOutput` String (capped at 400 k chars). Keystrokes from `SerialTerminalView` are written directly to the pipe.

`SerialTerminalView` (`UI/SerialTerminalView.swift`) is an `NSViewRepresentable` wrapping `NSTextView` with monospaced font. It appends UTF-16 characters incrementally to avoid full re-renders.

### CKAD practice papers

Sets **A** (Swift bank), **B** (`Resources/Exams/ckad-practice-exam.json`), and **2** (`Resources/Exams/ckad-practice-exam-2.json`) are selected via `CKADExamPaper` and loaded with `CKADExamJSONLoader` / `CKADQuestionBank`. To add another JSON deck, extend `CKADExamPaper` and `CKADExamJSONLoader.bundleResourceBaseName(for:)`. Auto-grading backlog: [docs/ckad-auto-grading-roadmap.md](docs/ckad-auto-grading-roadmap.md).

### UI structure

`ContentView` switches **Home** / **Playground** / **CKAD exam**. **Playground** uses **LabManager** with a **VSplitView**: guest framebuffer (`VirtualMachineDisplayView`) when `hasVirtioFramebuffer`, plus **SerialTerminalView**. **CKAD** running view uses **HSplitView**: question detail left, right column with guest display and a **DisclosureGroup** for serial (default collapsed). `GuestSetupSheet` provides pre-built shell scripts for kubeadm bootstrap (with Flannel CNI; API advertised on **127.0.0.1**) and XFCE desktop setup. The **golden disk** bootstrap aligns with the full desktop + kubeadm script in `GuestSetupSheet`; rebuild `writable-disk.raw` after bootstrap changes. Guest target desktop is **XFCE** (whisker menu / panels), not GNOME (**Activities** bar). LightDM drop-in `**zz-k8s-exam-autologin.conf`** (sorts late) sets **greeter-session**, **XFCE** session, and **autologin** for `ubuntu`. `**x-session-manager`** is pointed at `**xfce4-session`**. **Autostart** uses `**/etc/xdg/autostart`** plus `~/.config/autostart`, `**/usr/local/bin/k8s-exam-open-firefox-docs`** (snap or deb Firefox), and `**KUBECONFIG**` via `**/etc/environment**`, `**profile.d**`, `**pam_env.conf**`, and `**/usr/local/bin/k**`. **DNS:** Jammy cloud uses **netplan + systemd-networkd**; bootstrap adds `**/etc/netplan/99-k8s-exam-dns.yaml`** (static resolvers on `**enp0s1`**) and `**k8s-exam-net-refresh.service**` (no hard dependency on NetworkManager).

**Guest kernel (Apple VZ):**

- **Netfilter / kube-proxy:** The bundled `k8s-exam-simulator/Resources/vmlinuz` (e.g. Ubuntu **6.8.0-106-generic**) has been confirmed built **without** netfilter support: no `ip_tables`, no `nf_tables`, no `nfnetlink` (neither modules nor built-in). **kube-proxy cannot work** on that kernel; failures that look like CNI, DNS, or Flannel are downstream of this. Remediation is to replace the bundle kernel (and matching `initrd.img` / module layout if applicable) with an image that includes netfilter, or use **Playground** paths to boot a known-good kernel.
- **FPAC / panics:** Rare `**Oops - FPAC`** on **6.8 HWE** kernels has been seen under VZ (`kworker`, pointer-auth). If the guest panics after long uptime, try a **non-HWE** (`linux-image-generic` 5.15 on Jammy), a newer **host macOS / Xcode** build, or treat as an upstream **kernel + hypervisor** interaction; there is no app-side fix beyond choosing a different guest kernel image.

### Key types at a glance


| Type                        | File                                             | Role                                                      |
| --------------------------- | ------------------------------------------------ | --------------------------------------------------------- |
| `LabManager`                | `Lab/LabManager.swift`                           | Lab VM lifecycle                                          |
| `VMManager`                 | `Virtualization/VMManager.swift`                 | Bundle VM lifecycle + fallback                            |
| `LabVMConfigurationFactory` | `Virtualization/LabVMConfigurationFactory.swift` | Builds `VZVirtualMachineConfiguration`                    |
| `LabVMResources`            | `Virtualization/LabVMResources.swift`            | Paths struct with defaults (Bundle → Application Support) |
| `BundledLinuxResources`     | `Virtualization/BundledLinuxResources.swift`     | Resolves bundled resource URLs                            |
| `NoCloudSeed`               | `Virtualization/NoCloudSeed.swift`               | Detects `seed.img` for cloud-init                         |
| `LabError`                  | `Virtualization/LabError.swift`                  | App-wide error enum                                       |
| `SerialTerminalView`        | `UI/SerialTerminalView.swift`                    | NSTextView serial console bridge                          |
| `VirtualMachineDisplayView` | `UI/VirtualMachineDisplayView.swift`             | Wraps `VZVirtualMachineView`                              |
| `GuestSetupSheet`           | `UI/GuestSetupSheet.swift`                       | Pre-built bootstrap scripts                               |


## Entitlements & Sandbox

The app requires `com.apple.security.virtualization` and runs with the App Sandbox **disabled** so it can read user-selected kernel/initrd/disk files from arbitrary paths. Both `.entitlements` files must be kept consistent when adding new capabilities.