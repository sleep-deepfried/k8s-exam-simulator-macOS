#!/usr/bin/env bash
# Build a pre-provisioned Kubernetes golden disk for the k8s Exam Simulator.
#
# Pipeline (--all):
#   1. Download Ubuntu Jammy ARM64 cloud image
#   2. Resize to DISK_GIB (default 20 GiB)
#   3. Build cloud-init seed.img (headless, kubeadm, poweroff when done)
#   4. Boot with QEMU + HVF — cloud-init installs Kubernetes, then powers off
#   5. Remove seed.img — output is golden-disk.raw, ready to use
#
# Requirements: curl, qemu-img, qemu-system-aarch64 (brew install qemu)
# Usage:
#   ./build-golden-disk.sh --all          # full pipeline (recommended)
#   ./build-golden-disk.sh --seed-only    # build seed.img only
#   ./build-golden-disk.sh --disk-only    # download + resize disk only
#   ./build-golden-disk.sh --provision    # provision existing disk+seed with QEMU

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GOLDEN_DIR="${SCRIPT_DIR}/golden-disk"
WORKDIR="${WORKDIR:-${SCRIPT_DIR}/.golden-build}"
UBUNTU_CLOUD_URL="${UBUNTU_CLOUD_URL:-https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-arm64.img}"
DISK_GIB="${DISK_GIB:-20}"

mkdir -p "${WORKDIR}"

# ---------------------------------------------------------------------------
# Step 1+2: Download and resize disk
# ---------------------------------------------------------------------------

prepare_disk() {
  local base="${WORKDIR}/ubuntu-cloud-base.img"
  local raw="${WORKDIR}/golden-disk.raw"
  if [[ ! -f "${base}" ]]; then
    echo "Downloading ${UBUNTU_CLOUD_URL} ..."
    curl -fsSL -o "${base}" "${UBUNTU_CLOUD_URL}"
  fi
  echo "Converting QCOW2 → raw (this takes a minute)..."
  qemu-img convert -f qcow2 -O raw "${base}" "${raw}"
  qemu-img resize -f raw "${raw}" "${DISK_GIB}G"
  # qemu-img resize extends the file but leaves the GPT backup header at the old LBA;
  # the kernel then warns and ext4 can corrupt under concurrent grow. Relocate backup GPT.
  echo "Relocating GPT backup to end of disk..."
  if command -v sgdisk >/dev/null 2>&1; then
    sgdisk -e "${raw}"
  elif command -v docker >/dev/null 2>&1; then
    docker run --rm -v "${raw}:/disk.raw:rw" ubuntu:24.04 bash -c \
      'export DEBIAN_FRONTEND=noninteractive && apt-get update -qq && apt-get install -y -qq gdisk && sgdisk -e /disk.raw'
  else
    echo "Warning: install gdisk (brew install gdisk) or Docker so sgdisk -e can run; GPT may be invalid until guest growpart."
  fi
  echo "Wrote ${raw} (${DISK_GIB} GiB)"
}

# ---------------------------------------------------------------------------
# Step 3: Build cloud-init seed.img
# ---------------------------------------------------------------------------

build_seed_img() {
  local out="${WORKDIR}/user-data"
  {
    cat <<'YAML'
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
YAML
    sed 's/^/      /' "${GOLDEN_DIR}/lab-bootstrap-k8s.sh"
    cat <<'YAML'
runcmd:
  - [ bash, /usr/local/sbin/lab-bootstrap-k8s.sh ]
  # Do not mask cloud-* units here: runcmd is executed by cloud-final, and masking
  # cloud-final aborts the unit before poweroff runs (QEMU appears stuck). The
  # touch file alone disables cloud-init on subsequent boots.
  - [ bash, -c, "touch /etc/cloud/cloud-init.disabled; systemctl mask systemd-networkd-wait-online.service 2>/dev/null || true; systemctl poweroff" ]
YAML
  } > "${out}"

  cp -f "${GOLDEN_DIR}/meta-data" "${WORKDIR}/meta-data"

  # Default cloud-localds filesystem is iso9660; on virtio-blk (QEMU/VZ) cloud-init
  # often logs "Failed to mount /dev/vdb" and falls back to DataSourceNone — use vfat.
  # vfat needs: mkfs.vfat (dosfstools), mcopy (mtools) — not pulled in by cloud-image-utils alone.
  if command -v cloud-localds >/dev/null 2>&1; then
    if ! command -v mkfs.vfat >/dev/null 2>&1 || ! command -v mcopy >/dev/null 2>&1; then
      echo "Error: cloud-localds --filesystem vfat needs mkfs.vfat + mcopy (e.g. brew install dosfstools mtools)."
      exit 1
    fi
    ( cd "${WORKDIR}" && cloud-localds --filesystem vfat seed.img user-data meta-data )
  else
    docker run --rm -v "${WORKDIR}:/work" -w /work ubuntu:24.04 bash -c \
      'apt-get update -qq && apt-get install -y -qq cloud-image-utils dosfstools mtools && cloud-localds --filesystem vfat seed.img user-data meta-data'
  fi
  echo "Wrote ${WORKDIR}/seed.img"
}

# ---------------------------------------------------------------------------
# Step 4: Provision with QEMU (boots once, cloud-init runs, VM powers off)
# ---------------------------------------------------------------------------

provision_with_qemu() {
  local raw="${WORKDIR}/golden-disk.raw"
  local seed="${WORKDIR}/seed.img"

  [[ -f "${raw}" ]]  || { echo "Error: golden-disk.raw not found — run --disk-only first."; exit 1; }
  [[ -f "${seed}" ]] || { echo "Error: seed.img not found — run --seed-only first."; exit 1; }

  if ! command -v qemu-system-aarch64 >/dev/null 2>&1; then
    echo "Error: qemu-system-aarch64 not found. Install with: brew install qemu"
    exit 1
  fi

  # Use the same kernel/initrd that the VZ app bundles so that uname -r during
  # cloud-init matches the runtime kernel.  This ensures linux-modules-extra
  # installed by the bootstrap script has the correct vermagic for VZ boot.
  local vmlinuz="${SCRIPT_DIR}/../k8s-exam-simulator/Resources/vmlinuz"
  local initrd="${SCRIPT_DIR}/../k8s-exam-simulator/Resources/initrd.img"

  if [[ ! -f "${vmlinuz}" ]]; then
    echo "Error: bundled vmlinuz not found at ${vmlinuz}"
    exit 1
  fi
  if [[ ! -f "${initrd}" ]]; then
    echo "Error: bundled initrd.img not found at ${initrd}"
    exit 1
  fi

  echo ""
  echo "Provisioning golden disk via QEMU..."
  echo "  Kernel: $(strings "${vmlinuz}" 2>/dev/null | grep '^Linux version' | head -1 || echo "${vmlinuz}")"
  echo "  This installs containerd, kubeadm, and runs kubeadm init."
  echo "  Estimated time: 10-15 minutes. QEMU exits automatically when done."
  echo ""

  # `highmem=off` caps RAM below ~4 GiB with HVF; 6 GiB needs a highmem-capable `virt` machine.
  # `systemd.mask=boot-efi.mount` matches LabVMConfigurationFactory: cloud fstab has /boot/efi; direct kernel boot has no ESP.
  qemu-system-aarch64 \
    -M virt \
    -cpu host -accel hvf \
    -smp 2 -m 6144 \
    -nographic \
    -rtc clock=rt,base=utc \
    -kernel "${vmlinuz}" \
    -initrd "${initrd}" \
    -append "root=/dev/vda1 rw console=ttyAMA0,115200 loglevel=3 systemd.mask=boot-efi.mount" \
    -drive if=virtio,format=raw,file="${raw}" \
    -drive if=virtio,format=raw,file="${seed}",readonly=on \
    -netdev user,id=net0 \
    -device virtio-net-device,netdev=net0

  echo ""
  echo "Provisioning complete. Removing seed.img..."
  rm -f "${seed}"

  # Repair ext4 — block bitmap checksums can get dirty after growpart/resize2fs in QEMU.
  echo ""
  echo "Repairing filesystem (e2fsck via Docker)..."
  docker run --privileged --rm -v "${WORKDIR}:/work" ubuntu:22.04 bash -c '
    apt-get update -qq && apt-get install -y -qq e2fsprogs >/dev/null 2>&1
    LOOP=$(losetup -f --show -P /work/golden-disk.raw)
    sleep 1
    ROOT_PART=""
    for p in "${LOOP}p1" "${LOOP}p14" "${LOOP}p15"; do
      if [ -b "$p" ] && blkid -o value -s TYPE "$p" 2>/dev/null | grep -q ext; then
        ROOT_PART="$p"
        break
      fi
    done
    if [ -n "$ROOT_PART" ]; then
      e2fsck -fy "$ROOT_PART" 2>&1
    else
      echo "Warning: no ext partition on $LOOP for e2fsck (disk may still be fine)"
    fi
    losetup -d "$LOOP"
  ' || echo "Warning: e2fsck step failed — disk may still work."

  local app_support="${HOME}/Library/Application Support/com.earljohnpulido.app.k8s-exam-simulator"
  local writable_dest="${app_support}/writable-disk.raw"
  mkdir -p "${app_support}"
  echo ""
  if [[ -e "${writable_dest}" ]]; then
    echo "Removing previous Application Support disk (quit the simulator VM first if it is running)..."
    rm -f "${writable_dest}"
  fi
  echo "Installing golden disk to Application Support..."
  cp "${raw}" "${writable_dest}"
  echo "Done: ${writable_dest}"
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

usage() {
  echo "Usage: $0 [--all | --seed-only | --disk-only | --provision]"
  echo ""
  echo "  --all        Full pipeline: download, resize, seed, provision (default)"
  echo "  --seed-only  Build seed.img only (requires cloud-localds or Docker)"
  echo "  --disk-only  Download Ubuntu ARM64 cloud image and resize"
  echo "  --provision  Provision an existing disk+seed.img pair with QEMU"
  echo ""
  echo "Env overrides:"
  echo "  WORKDIR            Output directory (default: scripts/.golden-build)"
  echo "  UBUNTU_CLOUD_URL   Cloud image URL"
  echo "  DISK_GIB           Disk size in GiB (default: 20)"
}

main() {
  case "${1:-}" in
    --seed-only)  build_seed_img ;;
    --disk-only)  prepare_disk ;;
    --provision)  provision_with_qemu ;;
    --all|"")
      prepare_disk
      build_seed_img
      provision_with_qemu
      ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1"; usage; exit 1 ;;
  esac
}

main "$@"
