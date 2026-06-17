#!/usr/bin/env bash
# Build the lean k3s image for the k8s-exam-simulator (EFI boot, no bundled kernel).
#
# Outputs (under scripts/.k3s-build/ by default):
#   k3s-base-<ver>.raw.gz    gzip Ubuntu arm64 base (download asset, GitHub Releases;
#                            gzip so the app decompresses it natively via gunzip)
#   k3s-base-<ver>.raw.gz.sha256
#   seed.img                 cloud-init NoCloud seed (tiny — bundled in the app, installs
#                            k3s + the vsock agent on first boot)
#   build.log                full transcript of the run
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
DISK_GIB="${DISK_GIB:-16}"   # room for XFCE + browser + k3s container images
BASE_NAME="k3s-base-${IMAGE_VERSION}"

mkdir -p "${WORKDIR}"
LOGFILE="${WORKDIR}/build.log"
# Mirror everything to build.log while still printing live.
exec > >(tee -a "${LOGFILE}") 2>&1

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------
ts() { date '+%H:%M:%S'; }
log()  { printf '\n==> [%s] %s\n' "$(ts)" "$*"; }
info() { printf '    [%s] %s\n' "$(ts)" "$*"; }
warn() { printf '    [%s] WARNING: %s\n' "$(ts)" "$*"; }
die()  { printf '\n!!! [%s] ERROR: %s\n' "$(ts)" "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
fsize() { [[ -f "$1" ]] && du -h "$1" | cut -f1 || echo "?"; }

banner() {
  log "k8s-exam image build — $1"
  info "version    : ${IMAGE_VERSION}"
  info "workdir    : ${WORKDIR}"
  info "disk size  : ${DISK_GIB} GiB"
  info "base url    : ${UBUNTU_CLOUD_URL}"
  if have docker; then info "container  : docker ($(docker --version 2>/dev/null | head -1))"
  else warn "no 'docker' CLI — seed/GPT steps that need a container will fail (Rancher Desktop: use the dockerd engine)"; fi
  info "log        : ${LOGFILE}"
}

# ---------------------------------------------------------------------------
# Base disk: download → raw → resize → repair GPT → gzip
# ---------------------------------------------------------------------------
prepare_base() {
  local base="${WORKDIR}/ubuntu-cloud-base.img"
  local raw="${WORKDIR}/${BASE_NAME}.raw"
  have qemu-img || die "qemu-img required (brew install qemu)"

  if [[ -f "${base}" ]]; then
    info "base cloud image already present ($(fsize "${base}")) — skipping download"
  else
    log "Downloading Ubuntu cloud image (this is the big one)…"
    curl -fSL --progress-bar -o "${base}" "${UBUNTU_CLOUD_URL}" || die "download failed"
    info "downloaded $(fsize "${base}")"
  fi

  log "Converting qcow2 → raw (with progress)…"
  qemu-img convert -p -f qcow2 -O raw "${base}" "${raw}" || die "qemu-img convert failed"
  info "raw size $(fsize "${raw}")"

  log "Resizing raw image to ${DISK_GIB} GiB…"
  qemu-img resize -f raw "${raw}" "${DISK_GIB}G" || die "qemu-img resize failed"

  log "Relocating GPT backup header to end of disk…"
  if have sgdisk; then
    info "using host sgdisk"
    sgdisk -e "${raw}"
  elif have docker; then
    info "using docker (pulls ubuntu:24.04 on first run, installs gdisk)…"
    docker run --rm -v "${raw}:/disk.raw:rw" ubuntu:24.04 bash -c \
      'export DEBIAN_FRONTEND=noninteractive && apt-get update -qq && apt-get install -y -qq gdisk && sgdisk -e /disk.raw' \
      || die "GPT repair (docker) failed"
  else
    warn "no sgdisk or docker — GPT backup not relocated (guest growpart usually still fixes it)"
  fi

  log "Compressing → ${BASE_NAME}.raw.gz (gzip; slow on multi-GB)…"
  gzip -6 -c "${raw}" > "${WORKDIR}/${BASE_NAME}.raw.gz" || die "gzip failed"
  ( cd "${WORKDIR}" && shasum -a 256 "${BASE_NAME}.raw.gz" > "${BASE_NAME}.raw.gz.sha256" )
  info "wrote ${BASE_NAME}.raw.gz ($(fsize "${WORKDIR}/${BASE_NAME}.raw.gz"))"
  info "sha256: $(cut -d' ' -f1 "${WORKDIR}/${BASE_NAME}.raw.gz.sha256")"
}

# ---------------------------------------------------------------------------
# cloud-init seed: embeds agent.py, the systemd unit, and bootstrap.sh
# ---------------------------------------------------------------------------
build_seed() {
  [[ -f "${AGENT_DIR}/agent.py" ]] || die "missing ${AGENT_DIR}/agent.py"
  [[ -f "${AGENT_DIR}/k8s-exam-agent.service" ]] || die "missing service unit"
  [[ -f "${CLOUD_INIT_DIR}/bootstrap.sh" ]] || die "missing bootstrap.sh"

  log "Assembling cloud-init user-data (agent + service + bootstrap)…"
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
  info "user-data $(fsize "${out}")"

  log "Building seed.img (vfat NoCloud)…"
  if have cloud-localds; then
    have mkfs.vfat && have mcopy || die "cloud-localds --filesystem vfat needs dosfstools + mtools (brew install dosfstools mtools)"
    info "using host cloud-localds"
    ( cd "${WORKDIR}" && cloud-localds --filesystem vfat seed.img user-data meta-data )
  elif have docker; then
    info "using docker (pulls ubuntu:24.04 on first run, installs cloud-image-utils)…"
    docker run --rm -v "${WORKDIR}:/work" -w /work ubuntu:24.04 bash -c \
      'apt-get update -qq && apt-get install -y -qq cloud-image-utils dosfstools mtools && cloud-localds --filesystem vfat seed.img user-data meta-data' \
      || die "seed build (docker) failed"
  else
    die "need cloud-localds or docker to build seed.img"
  fi
  info "wrote seed.img ($(fsize "${WORKDIR}/seed.img"))"
}

install_seed() {
  [[ -f "${WORKDIR}/seed.img" ]] || die "seed.img not built — run --seed-only first"
  local dest="${REPO_ROOT}/k8s-exam-simulator/Resources/seed.img"
  cp -f "${WORKDIR}/seed.img" "${dest}"
  log "Installed seed.img → ${dest} (bundled in app)"
}

usage() { grep '^#' "$0" | sed 's/^# \{0,1\}//'; }

main() {
  local action="${1:-}"
  case "${action}" in
    -h|--help) usage; exit 0 ;;
  esac
  banner "${action:-"--all"}"
  SECONDS=0
  case "${action}" in
    --base-only)    prepare_base ;;
    --seed-only)    build_seed ;;
    --install-seed) build_seed; install_seed ;;
    --all|"")       build_seed; prepare_base ;;
    *) die "unknown option: ${action} (try --help)" ;;
  esac
  log "Done in ${SECONDS}s. Artifacts in ${WORKDIR}"
}

main "$@"
