# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Test

Native macOS SwiftUI app built with Xcode — no Makefile/npm/CLI build tooling.

- **Build/Run:** Open `k8s-exam-simulator.xcodeproj` in Xcode 26+ and run the `k8s-exam-simulator` scheme. Requires macOS 26 on Apple Silicon. The Xcode project uses **file-system-synchronized groups** (`objectVersion 77`), so files added/moved/removed on disk are picked up automatically — no `.pbxproj` edits needed.
- **CLI build/test:**
  - `xcodebuild -project k8s-exam-simulator.xcodeproj -scheme k8s-exam-simulator -destination 'platform=macOS' build CODE_SIGNING_ALLOWED=NO`
  - `xcodebuild … -only-testing:k8s-exam-simulatorTests test CODE_SIGNING_ALLOWED=NO` (unit tests use Swift Testing).
- **Cluster image:** `scripts/build-k3s-image.sh` (see *Image pipeline* below). Old `golden-artifacts/` (the retired 20 GB `disk.raw`, `vmlinuz`, `initrd.img`) is **gitignored** and not used.

## Architecture

macOS GUI that runs a single lean Linux VM via Apple's **Virtualization.framework** (Apple Silicon only) to back a CKAD practice-exam experience. The three load-bearing choices:

1. **EFI boot, not direct-kernel boot** — `VMConfiguration` uses **`VZEFIBootLoader`** + a **`VZEFIVariableStore`** (NVRAM in Application Support). The guest boots its **own** GRUB/kernel/initramfs from an Ubuntu cloud image, so **netfilter works** (kube-proxy/k3s networking functions) and **nothing kernel-related is bundled**. There is no `vmlinuz`/`initrd.img` in the app.
2. **No bundled disk — acquired on first run** — `Cluster/ImageStore` downloads a gzip image (`ImageManifest.current`, a GitHub Release asset), verifies sha256, decompresses via **`/usr/bin/gunzip`** (macOS has no native zstd), and copies it once to `writable-disk.raw` in Application Support. The bundle ships only a tiny cloud-init **`seed.img`**.
3. **Grading over vsock, not serial scraping** — `VMConfiguration` adds a `VZVirtioSocketDeviceConfiguration`; `VM/GuestAgentClient` connects to the guest agent on **vsock port 5252**, sends a command as JSON, and decodes `{exitCode,stdout,stderr,timedOut}`. Deterministic.

### VM lifecycle — `LabManager` (`Lab/LabManager.swift`)

Single `@MainActor @Observable` manager (the old separate Bundle `VMManager` is gone). `Phase` state machine: `idle → starting → running → pausing/paused/resuming/stopping → failed`. `start()` acquires the image (`ImageStore.ensureDiskReady`, surfacing `imageStatus`), clears xattrs, builds the config via `VMConfiguration.make`, wires serial pipes (`hvc0`), and EFI-boots. Exposes `runCommand(_:timeoutSeconds:)` (vsock grading), `resetCluster()` (drop writable disk + NVRAM → re-acquire), `sendKeyEvent`/`sendSerialLine` (serial), `breakLab()` (`systemctl stop k3s`). `start()` tries the virtio-GPU display config first and falls back to serial-only; `hasVirtioFramebuffer` reflects which one succeeded.

### Configuration — `VM/VMConfiguration.swift`

Builds the `VZVirtualMachineConfiguration`: EFI boot loader + variable store, 2 vCPU / 6 GiB, writable virtio-blk disk, optional read-only cloud-init seed, NAT network, one virtio console serial port, **one virtio socket device** (vsock, port `agentVsockPort = 5252`), entropy + memory balloon, and — when `interactiveDisplay` (default true) — a **virtio-GPU + USB keyboard/pointer** for the in-guest XFCE desktop. **No** virtiofs.

### Serial I/O & terminal

Serial pipes connect to the guest `console=hvc0`; guest output streams via `readabilityHandler` into `consoleOutput` (capped 400 k chars). `UI/SerialTerminalView` (NSViewRepresentable over NSTextView) renders it and forwards keystrokes. The guest image enables an **autologin getty on `hvc0`** so the terminal lands at a shell.

### In-guest XFCE desktop + serial terminal

The guest image installs **XFCE + LightDM + epiphany-browser** and autologins into an XFCE session. The Playground and CKAD running views show the **virtio-GPU framebuffer** via `UI/VirtualMachineDisplayView` (a `VZVirtualMachineView`) when `LabManager.hasVirtioFramebuffer` is true, and fall back to `UI/DocsBrowserView` (a `WKWebView` to kubernetes.io/docs) if the host rejected the GPU/USB stack. `UI/SerialTerminalView` (hvc0) sits below for kubectl. `LabManager.start()` tries the display config first, then serial-only.

### CKAD exam & grading

Domain (`CKAD/`) is VM-independent: papers **A** (Swift bank `CKADQuestionBank`), **B** (`Resources/Exams/ckad-practice-exam.json`), **2** (`…-2.json`), selected via `CKADExamPaper`, loaded by `CKADExamJSONLoader`. `CKADExamSession` tracks status, timer, per-question state, and auto-grade outcomes. **`CKAD/CKADGradingRunner`** runs each question's `checks[]` over **vsock** (`labManager.runCommand`) and records pass/fail on the session — same outcome types as before, deterministic transport. To add a deck, extend `CKADExamPaper` and `CKADExamJSONLoader.bundleResourceBaseName(for:)`. (Two `cka-*.json` decks exist but are out of scope / not wired.)

### Image pipeline (`scripts/`)

`build-k3s-image.sh` produces:
- `k3s-base-<ver>.raw.gz` (+ `.sha256`): Ubuntu arm64 cloud base → raw → resized (16 GiB) → GPT repaired → **gzip** (so the app decompresses natively). The download asset.
- `seed.img`: cloud-init NoCloud seed embedding **`guest-agent/agent.py`** (the vsock agent), its systemd unit, and **`scripts/cloud-init/bootstrap.sh`** (first-boot: install **k3s** single-node `--write-kubeconfig-mode 644 --disable traefik`, the **XFCE + LightDM + epiphany-browser** desktop with autologin, exam-user kubectl env, `hvc0` autologin, enable the agent, self-check log — a large first-boot install that needs internet). `--install-seed` copies `seed.img` into `Resources/` to bundle it.

`guest-agent/agent.py` is pure-stdlib Python (`AF_VSOCK`); it runs commands via `runuser -l ubuntu -c` so KUBECONFIG/PATH match the exam shell. CI: `.github/workflows/ci.yml` (xcodebuild test on macOS) and `build-image.yml` (build the image, publish a Release on an `image-*` tag).

### Key types at a glance

| Type | File | Role |
| --- | --- | --- |
| `LabManager` | `Lab/LabManager.swift` | Single VM lifecycle (EFI + vsock + image acquisition) |
| `VMConfiguration` | `VM/VMConfiguration.swift` | Builds `VZVirtualMachineConfiguration` (EFI, vsock, serial) |
| `VMResources` | `VM/VMResources.swift` | Writable disk + EFI NVRAM paths; bundled seed lookup |
| `GuestAgentClient` | `VM/GuestAgentClient.swift` | vsock client → `GuestCommandResult` |
| `ImageStore` / `ImageManifest` | `Cluster/` | First-run download/verify/gunzip/copy + reset |
| `CKADGradingRunner` | `CKAD/CKADGradingRunner.swift` | Runs `checks[]` over vsock |
| `SerialTerminalView` | `UI/SerialTerminalView.swift` | NSTextView serial console |
| `VirtualMachineDisplayView` | `UI/VirtualMachineDisplayView.swift` | VZVirtualMachineView → XFCE framebuffer |
| `DocsBrowserView` | `UI/DocsBrowserView.swift` | WKWebView → kubernetes.io/docs (serial-only fallback) |
| `LabError` | `Virtualization/LabError.swift` | App error enum |

## Entitlements & Sandbox

Requires `com.apple.security.virtualization` and runs with the App Sandbox **disabled** (so it can open the writable disk/NVRAM in Application Support and the WKWebView can reach the network). Keep both `.entitlements` files consistent when adding capabilities.

## Runtime validation (needs Apple Silicon)

The build + unit tests verify in CI/Xcode, but the VM path needs a real machine. Before depending on it: build the image (`scripts/build-k3s-image.sh --all`), validate a headless EFI boot reaches `kubectl get nodes` Ready with `iptables` working (Phase 2 gate), then in-app confirm boot → terminal shell → a question's checks pass over vsock → Reset Cluster restores a clean state.
