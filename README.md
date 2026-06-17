# k8s Exam Simulator (macOS)

A SwiftUI app for **CKAD** practice. It runs a lean **single-node k3s** cluster in a Linux VM
via Apple's [Virtualization.framework](https://developer.apple.com/documentation/virtualization)
(Apple Silicon only), gives you a **terminal** and a **Kubernetes docs browser**, and
**auto-grades** your answers by running checks inside the cluster.

> **Status:** mid-rebuild. The architecture below is implemented and compiles/tests green; the
> VM runtime path (image build, EFI boot, vsock grading) needs validation on Apple Silicon and a
> published image Release. See `docs/` and the plan for remaining polish.

## How it works

- **EFI boot, no bundled kernel.** The VM uses `VZEFIBootLoader` to boot a stock Ubuntu arm64
  cloud image with k3s preconfigured — the guest's own GRUB/kernel/modules, so **netfilter
  works** and k3s networking is healthy. Nothing kernel- or disk-related ships in the app.
- **Image acquired on first run.** On first launch the app downloads a gzip base image
  (a GitHub Release asset), verifies its sha256, decompresses it with the system `gunzip`, and
  keeps a writable copy + EFI NVRAM under Application Support. A tiny cloud-init **`seed.img`**
  (bundled) installs **k3s** and a grading agent on first boot.
- **Deterministic grading over vsock.** A small Python agent in the guest listens on vsock
  (port 5252); the app sends a command and reads back `{exitCode, stdout, stderr}`. No fragile
  serial-console scraping.
- **In-guest XFCE desktop + terminal.** The guest runs an XFCE desktop (autologin) shown via the
  virtio-GPU framebuffer, with a serial terminal (`hvc0`) below for `kubectl`. If the host rejects
  the GPU/USB stack, it falls back to a native `WKWebView` docs browser.

## Requirements

Apple Silicon Mac, macOS 26, Xcode 26. The app needs the `com.apple.security.virtualization`
entitlement and runs with the App Sandbox **disabled**.

## Quick start

1. Open `k8s-exam-simulator.xcodeproj` and run the **k8s-exam-simulator** scheme.
2. **Build the cluster image** (one-time, see below) and publish/point `ImageManifest.current`
   at it, or build locally.
3. In the app: **Playground** (terminal + docs) or **CKAD exam**. Starting either acquires the
   image (first run) and EFI-boots the cluster.
4. Use the terminal for `kubectl`; **Run auto-checks** grades a question over vsock; **Reset
   Cluster** returns to a clean state.

## Building the cluster image

```bash
cd scripts
./build-k3s-image.sh --all          # base k3s-base-v1.raw.gz (+ .sha256) and seed.img
./build-k3s-image.sh --install-seed # copy seed.img into the app bundle Resources/
```

Requires `qemu-img`, `gzip`, and `cloud-localds` (or Docker as a fallback). CI can build and
publish the base as a Release asset: trigger **Build k3s image** (`.github/workflows/build-image.yml`),
or push an `image-*` tag. Then set `ImageManifest.current.downloadURL` / `sha256`.

The image build: Ubuntu Jammy arm64 cloud image → raw → resized (default 8 GiB, `DISK_GIB`) →
GPT repaired → gzip. The seed's cloud-init (`scripts/cloud-init/bootstrap.sh`) installs k3s
(`--write-kubeconfig-mode 644 --disable traefik`), sets the `ubuntu` user's `KUBECONFIG`, enables
an `hvc0` autologin getty, and starts the vsock grading agent (`guest-agent/agent.py`).

> Ubuntu cloud images are subject to Canonical's terms — check licensing before redistributing
> built artifacts.

## CKAD practice papers

Sets **A** (Swift bank), **B** (`Resources/Exams/ckad-practice-exam.json`), and **2**
(`…-2.json`), selected via `CKADExamPaper`. Each question carries `checks[]` (a command +
expected exit code) that `CKADGradingRunner` runs over vsock. To add a deck, extend
`CKADExamPaper` and `CKADExamJSONLoader.bundleResourceBaseName(for:)`.

## Project layout

- `Lab/LabManager.swift` — VM lifecycle (EFI + vsock + image acquisition).
- `VM/` — `VMConfiguration` (config), `VMResources` (paths), `GuestAgentClient` (vsock).
- `Cluster/` — `ImageStore` (download/verify/gunzip/reset), `ImageManifest`.
- `CKAD/` — exam model, loaders, session, `CKADGradingRunner`, exam views.
- `UI/` — `SerialTerminalView`, `DocsBrowserView`, `KubernetesPlaygroundView`, `HomeView`.
- `guest-agent/` — Python vsock agent + systemd unit. `scripts/` — image pipeline + cloud-init.
- `golden-artifacts/` — retired bundled binaries (gitignored; not used by the new build).
