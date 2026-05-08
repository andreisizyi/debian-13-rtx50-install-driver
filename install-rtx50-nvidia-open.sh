#!/usr/bin/env bash
set -Eeuo pipefail

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help)
      cat <<'EOF'
Usage: sudo ./install-rtx50-nvidia-open.sh [--dry-run]

Installs the known-working NVIDIA stack for GeForce RTX 50 series on Debian 13:
- adds the CUDA repo for Debian 13
- installs NVIDIA 595.71.05 open kernel modules
- extracts GB202/GB207 firmware from firmware-nvidia-graphics 20260410-1
- configures DKMS signing with existing MOK keys if available

Recommended: run from TTY after `sudo systemctl isolate multi-user.target`.
EOF
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

if [[ $DRY_RUN -eq 0 && ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "Run as root: sudo $0" >&2
  exit 1
fi

CUDA_DRIVER_VERSION="595.71.05-1"
CUDA_PUBKEY_URL="https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/8793F200.pub"
CUDA_REPO_FILE="/etc/apt/sources.list.d/cuda-debian13-x86_64.list"
CUDA_REPO_LINE="deb [signed-by=/usr/share/keyrings/cuda-archive-keyring.gpg] https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/ /"
CUDA_KEYRING="/usr/share/keyrings/cuda-archive-keyring.gpg"
SID_FW_VERSION="20260410-1"
SID_FW_REPO_FILE="/etc/apt/sources.list.d/zz-temp-sid-nonfree-firmware.list"
SID_FW_REPO_LINE="deb http://deb.debian.org/debian sid non-free-firmware"
DKMS_SIGN_CONF="/etc/dkms/framework.conf.d/zz-local-nvidia-secureboot.conf"
MOK_KEY="/var/lib/dkms/mok.key"
MOK_CERT="/var/lib/dkms/mok.pub"
KERNEL_REL="$(uname -r)"

log() {
  printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

run() {
  if [[ $DRY_RUN -eq 1 ]]; then
    printf '[dry-run] %q' "$1"
    shift || true
    for part in "$@"; do
      printf ' %q' "$part"
    done
    printf '\n'
  else
    "$@"
  fi
}

write_file() {
  local path="$1"
  local content="$2"
  if [[ $DRY_RUN -eq 1 ]]; then
    printf '[dry-run] write %s\n%s\n' "$path" "$content"
  else
    printf '%s\n' "$content" >"$path"
  fi
}

cleanup_temp_sid_repo() {
  if [[ -e "$SID_FW_REPO_FILE" ]]; then
    run rm -f "$SID_FW_REPO_FILE"
    run apt-get update
  fi
}

trap cleanup_temp_sid_repo EXIT

log "Installing known-working RTX 50 series NVIDIA stack"
log "Dry-run mode: $DRY_RUN"

if command -v mokutil >/dev/null 2>&1; then
  log "Secure Boot state:"
  mokutil --sb-state || true
fi

if command -v systemctl >/dev/null 2>&1; then
  log "Switching to multi-user target"
  run systemctl isolate multi-user.target
  run systemctl stop gdm nvidia-persistenced || true
fi

log "Installing prerequisites"
run apt-get update
run apt-get install -y --no-install-recommends wget ca-certificates gpg dkms mokutil xz-utils "linux-headers-${KERNEL_REL}"

if [[ -e "$MOK_KEY" && -e "$MOK_CERT" ]]; then
  log "Configuring DKMS signing with existing MOK keys"
  run mkdir -p /etc/dkms/framework.conf.d
  write_file "$DKMS_SIGN_CONF" $'mok_signing_key=/var/lib/dkms/mok.key\nmok_certificate=/var/lib/dkms/mok.pub'
else
  log "MOK keys not found, skipping DKMS signing configuration"
fi

log "Installing current CUDA repo key and source"
if [[ $DRY_RUN -eq 1 ]]; then
  run wget --spider "$CUDA_PUBKEY_URL"
  run gpg --dearmor --yes --output "$CUDA_KEYRING" /tmp/8793F200.pub
else
  tmp_pubkey="$(mktemp)"
  wget -O "$tmp_pubkey" "$CUDA_PUBKEY_URL"
  gpg --dearmor --yes --output "$CUDA_KEYRING" "$tmp_pubkey"
  rm -f "$tmp_pubkey"
fi
write_file "$CUDA_REPO_FILE" "$CUDA_REPO_LINE"
run apt-get update

log "Installing NVIDIA open kernel module stack from CUDA repo"
run apt-get install -y --no-install-recommends \
  "nvidia-open=${CUDA_DRIVER_VERSION}" \
  "nvidia-kernel-open-dkms=${CUDA_DRIVER_VERSION}" \
  "nvidia-driver=${CUDA_DRIVER_VERSION}" \
  "nvidia-driver-cuda=${CUDA_DRIVER_VERSION}" \
  "firmware-nvidia-gsp=${CUDA_DRIVER_VERSION}"

log "Temporarily enabling sid non-free-firmware to extract GB202/GB207 firmware"
write_file "$SID_FW_REPO_FILE" "$SID_FW_REPO_LINE"
run apt-get update

if [[ $DRY_RUN -eq 1 ]]; then
  run apt-get download "firmware-nvidia-graphics=${SID_FW_VERSION}"
  printf '[dry-run] extract GB202/GB207 firmware from firmware-nvidia-graphics=%s\n' "$SID_FW_VERSION"
else
  workdir="$(mktemp -d)"
  (
    cd "$workdir"
    apt-get download "firmware-nvidia-graphics=${SID_FW_VERSION}"
    pkg="$(ls firmware-nvidia-graphics_*_all.deb)"
    dpkg-deb -x "$pkg" extracted
    mkdir -p /usr/lib/firmware/nvidia
    cp -a extracted/usr/lib/firmware/nvidia/gb202 /usr/lib/firmware/nvidia/
    ln -sfn gb202 /usr/lib/firmware/nvidia/gb207
  )
  rm -rf "$workdir"
fi

log "Rebuilding and loading NVIDIA modules"
run dkms autoinstall -k "$KERNEL_REL"
run update-initramfs -u
run depmod -a
run modprobe -r nvidia_drm nvidia_modeset nvidia_uvm nvidia || true
run modprobe nvidia
run modprobe nvidia_uvm
run modprobe nvidia_modeset
run modprobe nvidia_drm

if [[ $DRY_RUN -eq 0 ]]; then
  log "NVIDIA status after installation:"
  nvidia-smi || true
fi

log "Install sequence finished"
if [[ $DRY_RUN -eq 0 ]]; then
  log "If nvidia-smi still fails, do one reboot and test again"
fi
