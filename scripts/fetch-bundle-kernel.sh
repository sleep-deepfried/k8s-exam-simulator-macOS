#!/usr/bin/env bash
# Copy Jammy arm64 vmlinuz + initrd.img (linux-image-generic) into the app Resources/
# for VZ + golden-disk QEMU provisioning. Requires Docker (linux/arm64).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT="${REPO_ROOT}/k8s-exam-simulator/Resources"

mkdir -p "${OUT}"

if ! command -v docker >/dev/null 2>&1; then
  echo "Docker is required. Install Docker Desktop, then re-run."
  exit 1
fi

echo "Installing linux-image-generic into ubuntu:22.04 (arm64) and copying /boot → ${OUT}"
echo "(First run downloads several hundred MB; can take a few minutes.)"

docker run --platform linux/arm64 --rm \
  -v "${OUT}:/out" \
  ubuntu:22.04 bash -c '
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq initramfs-tools binutils file

# Force gzip initrd *before* linux-image postinst runs update-initramfs (zstd breaks VZLinuxBootLoader).
if [[ -f /etc/initramfs-tools/initramfs.conf ]]; then
  if grep -q "^COMPRESS=" /etc/initramfs-tools/initramfs.conf; then
    sed -i "s/^COMPRESS=.*/COMPRESS=gzip/" /etc/initramfs-tools/initramfs.conf
  else
    echo "COMPRESS=gzip" >> /etc/initramfs-tools/initramfs.conf
  fi
fi

apt-get install -y -qq linux-image-generic

V=""
if [[ -L /boot/vmlinuz ]]; then
  V=$(readlink -f /boot/vmlinuz)
fi
if [[ -z "${V}" || ! -f "${V}" ]]; then
  V=$(ls -1v /boot/vmlinuz-* 2>/dev/null | grep -v dpkg | tail -1 || true)
fi
if [[ ! -f "${V}" ]]; then
  echo "ERROR: no vmlinuz under /boot"
  ls -la /boot
  exit 1
fi

KVER=$(basename "$V" | sed "s/^vmlinuz-//")

if [[ ! -f "/boot/initrd.img-${KVER}" ]] && [[ ! -L /boot/initrd.img ]]; then
  update-initramfs -c -k "${KVER}"
fi

# Ubuntu cloud fstab mounts /boot/efi (vfat) with default iocharset iso8859-1. The stock
# generic initrd often omits nls_* → "IO charset iso8859-1 not found" and local-fs.target
# fails during golden-disk QEMU / first direct-kernel boot before runcmd can strip fstab.
if ! grep -qF nls_iso8859-1 /etc/initramfs-tools/modules 2>/dev/null; then
  printf "%s\n" nls_iso8859-1 nls_cp437 >> /etc/initramfs-tools/modules
fi
update-initramfs -u -k "${KVER}"

I=""
if [[ -L /boot/initrd.img ]]; then
  I=$(readlink -f /boot/initrd.img)
fi
if [[ -z "${I}" || ! -f "${I}" ]]; then
  I="/boot/initrd.img-${KVER}"
fi
if [[ ! -f "${I}" ]]; then
  echo "ERROR: no initrd under /boot"
  ls -la /boot
  exit 1
fi

# Gzip magic 1f 8b — do not rely on `file` (not installed until above); wrong branch leaves gzip and VZ fails.
vmlinuz_magic=$(head -c2 "${V}" | od -An -tx1 | tr -d " \n")
if [[ "${vmlinuz_magic}" == "1f8b" ]]; then
  if ! gunzip -c "${V}" > /out/vmlinuz; then
    echo "ERROR: gunzip failed on ${V}"
    exit 1
  fi
else
  cp "${V}" /out/vmlinuz
fi
cp "${I}" /out/initrd.img
chmod 644 /out/vmlinuz /out/initrd.img

echo "---"
ls -la /out/vmlinuz /out/initrd.img
file /out/vmlinuz /out/initrd.img
strings /out/vmlinuz | grep "^Linux version" | head -1 || true

CFG=$(ls -1v /boot/config-* 2>/dev/null | tail -1 || true)
if [[ -f "${CFG}" ]]; then
  echo "--- netfilter symbols in ${CFG} (sample) ---"
  grep -E "^(CONFIG_NETFILTER|CONFIG_NF_TABLES|CONFIG_IP_NF_IPTABLES|CONFIG_NFNETLINK)=" "${CFG}" || echo "(no matches — unexpected for linux-image-generic)"
fi
'

echo ""
echo "Wrote:"
echo "  ${OUT}/vmlinuz"
echo "  ${OUT}/initrd.img"
echo ""
echo "Next: cd scripts && ./build-golden-disk.sh --all"
echo "(Quit the simulator first if it may be using the Application Support disk.)"
