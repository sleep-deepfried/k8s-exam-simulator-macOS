#!/usr/bin/env bash
# Build the lean k3s image for the k8s-exam-simulator (EFI boot, no bundled kernel).
#
# Outputs (under scripts/.k3s-build/ by default):
#   k3s-base-<ver>.raw.gz    gzip Ubuntu arm64 base (download asset, GitHub Releases;
#                            gzip so the app decompresses it natively via gunzip)
#   k3s-base-<ver>.raw.gz.sha256
#   seed.img                 cloud-init NoCloud seed (tiny — bundled in the app, installs
#                            k3s + the vsock agent on first boot)
#
# The app downloads the base, verifies sha256, decompresses to writable-disk.raw in
# Application Support, attaches the bundled seed.img read-only, and EFI-boots. cloud-init
# runs bootstrap.sh once (tracked by instance-id) to bring up k3s + the grading agent.
#
# Requirements: curl, qemu-img, gzip, and cloud-localds (host or Docker fallback).
# Usage:
#   ./build-k3s-image.sh --all          # base + seed (default)
#   ./build-k3s-image.sh --base-only
#   ./build-k3s-image.sh --seed-only
#   ./build-k3s-image.sh --install-seed # copy seed.img into app Resources for bundling
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CLOUD_INIT_DIR="${SCRIPT_DIR}/cloud-init"
AGENT_DIR="${REPO_ROOT}/guest-agent"
WORKDIR="${WORKDIR:-${SCRIPT_DIR}/.k3s-build}"

IMAGE_VERSION="${IMAGE_VERSION:-v1}"
UBUNTU_CLOUD_URL="${UBUNTU_CLOUD_URL:-https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-arm64.img}"
DISK_GIB="${DISK_GIB:-8}"
BASE_NAME="k3s-base-${IMAGE_VERSION}"

mkdir -p "${WORKDIR}"

# ---------------------------------------------------------------------------
# Base disk: download → raw → resize → repair GPT
# ---------------------------------------------------------------------------
prepare_base() {
  local base="${WORKDIR}/ubuntu-cloud-base.img"
  local raw="${WORKDIR}/${BASE_NAME}.raw"

  command -v qemu-img >/dev/null || { echo "qemu-img required (brew install qemu)"; exit 1; }

  if [[ ! -f "${base}" ]]; then
    echo "Downloading ${UBUNTU_CLOUD_URL} ..."
    curl -fSL -o "${base}" "${UBUNTU_CLOUD_URL}"
  fi
  echo "Converting qcow2 → raw ..."
  qemu-img convert -f qcow2 -O raw "${base}" "${raw}"
  qemu-img resize -f raw "${raw}" "${DISK_GIB}G"

  # resize leaves the GPT backup header at the old LBA; relocate it to the end.
  echo "Relocating GPT backup to end of disk ..."
  if command -v sgdisk >/dev/null 2>&1; then
    sgdisk -e "${raw}"
  elif command -v docker >/dev/null 2>&1; then
    docker run --rm -v "${raw}:/disk.raw:rw" ubuntu:24.04 bash -c \
      'export DEBIAN_FRONTEND=noninteractive && apt-get update -qq && apt-get install -y -qq gdisk && sgdisk -e /disk.raw'
  else
    echo "Warning: install gdisk (brew install gdisk) or Docker so sgdisk -e can run."
  fi

  # gzip (not zstd): macOS decompresses gzip natively via /usr/bin/gunzip on first run.
  echo "Compressing → ${BASE_NAME}.raw.gz ..."
  gzip -6 -c "${raw}" > "${WORKDIR}/${BASE_NAME}.raw.gz"
  ( cd "${WORKDIR}" && shasum -a 256 "${BASE_NAME}.raw.gz" > "${BASE_NAME}.raw.gz.sha256" )
  echo "Wrote ${WORKDIR}/${BASE_NAME}.raw.gz (+ .sha256)"
}

# ---------------------------------------------------------------------------
# cloud-init seed: embeds agent.py, the systemd unit, and bootstrap.sh
# ---------------------------------------------------------------------------
build_seed() {
  [[ -f "${AGENT_DIR}/agent.py" ]] || { echo "missing ${AGENT_DIR}/agent.py"; exit 1; }
  [[ -f "${AGENT_DIR}/k8s-exam-agent.service" ]] || { echo "missing service unit"; exit 1; }
  [[ -f "${CLOUD_INIT_DIR}/bootstrap.sh" ]] || { echo "missing bootstrap.sh"; exit 1; }

  local out="${WORKDIR}/user-data"
  {
    cat <<'YAML'
#cloud-config
hostname: k8s-exam
package_update: true
write_files:
  - path: /usr/local/bin/k8s-exam-agent
    permissions: '0755'
    content: |
YAML
    sed 's/^/      /' "${AGENT_DIR}/agent.py"
    cat <<'YAML'
  - path: /etc/systemd/system/k8s-exam-agent.service
    permissions: '0644'
    content: |
YAML
    sed 's/^/      /' "${AGENT_DIR}/k8s-exam-agent.service"
    cat <<'YAML'
  - path: /usr/local/sbin/k8s-exam-bootstrap.sh
    permissions: '0755'
    content: |
YAML
    sed 's/^/      /' "${CLOUD_INIT_DIR}/bootstrap.sh"
    cat <<'YAML'
runcmd:
  - [ bash, /usr/local/sbin/k8s-exam-bootstrap.sh ]
YAML
  } > "${out}"

  cp -f "${CLOUD_INIT_DIR}/meta-data" "${WORKDIR}/meta-data"

  # vfat (not iso9660): virtio-blk + cloud-init NoCloud is most reliable on vfat.
  if command -v cloud-localds >/dev/null 2>&1; then
    command -v mkfs.vfat >/dev/null && command -v mcopy >/dev/null || {
      echo "cloud-localds --filesystem vfat needs dosfstools + mtools (brew install dosfstools mtools)"; exit 1; }
    ( cd "${WORKDIR}" && cloud-localds --filesystem vfat seed.img user-data meta-data )
  elif command -v docker >/dev/null 2>&1; then
    docker run --rm -v "${WORKDIR}:/work" -w /work ubuntu:24.04 bash -c \
      'apt-get update -qq && apt-get install -y -qq cloud-image-utils dosfstools mtools && cloud-localds --filesystem vfat seed.img user-data meta-data'
  else
    echo "Need cloud-localds or Docker to build seed.img"; exit 1
  fi
  echo "Wrote ${WORKDIR}/seed.img"
}

install_seed() {
  [[ -f "${WORKDIR}/seed.img" ]] || { echo "seed.img not built — run --seed-only first"; exit 1; }
  local dest="${REPO_ROOT}/k8s-exam-simulator/Resources/seed.img"
  cp -f "${WORKDIR}/seed.img" "${dest}"
  echo "Installed seed.img → ${dest} (bundled in app)"
}

usage() { grep '^#' "$0" | sed 's/^# \{0,1\}//'; }

case "${1:-}" in
  --base-only)    prepare_base ;;
  --seed-only)    build_seed ;;
  --install-seed) build_seed; install_seed ;;
  --all|"")       build_seed; prepare_base ;;
  -h|--help)      usage ;;
  *) echo "Unknown option: $1"; usage; exit 1 ;;
esac
