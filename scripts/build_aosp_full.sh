#!/usr/bin/env bash
# Q190 TV OS - Complete Reproducible AOSP / LineageOS 21 From-Scratch Build Script
# Requirements for full from-scratch AOSP compile:
#   - Ubuntu 22.04 / 24.04 x86_64 Linux host
#   - >= 350 GB free ext4 disk space
#   - >= 32 GB RAM (or 16 GB RAM + 32 GB swap)
#   - repo, git, openjdk-17-jdk, python3, xorriso, erofs-utils, mtools, dosfstools
set -euo pipefail

TOP="${1:-$PWD/q190-aosp-tree}"
Q190_SRC="$(cd "$(dirname "$0")/.." && pwd)"
JOBS="${JOBS:-$(nproc)}"

mkdir -p "$TOP"
cd "$TOP"

echo "=== [1/6] Initializing pinned LineageOS-TV-x86 (lineage-21.0) repo manifest ==="
repo init -u https://github.com/LineageOS-TV-x86/android.git -b lineage-21.0 --git-lfs --depth=1

mkdir -p .repo/local_manifests
cp -f "$Q190_SRC/local_manifests/q190_tv.xml" .repo/local_manifests/

echo "=== [2/6] Syncing AOSP / LineageOS 21 source tree ==="
repo sync -c -j"$JOBS" --force-sync --no-clone-bundle --no-tags

echo "=== [3/6] Installing Q190 Device Tree, Kernel Patches, CleanYourTV Launcher & Aaropa Q190 Installer ==="
rm -rf device/lenovo/q190_tv packages/apps/CleanYourTV
cp -a "$Q190_SRC/device/lenovo/q190_tv" device/lenovo/q190_tv
cp -a "$Q190_SRC/packages/apps/CleanYourTV" packages/apps/CleanYourTV
cp -a "$Q190_SRC/bootable/aaropa/." bootable/aaropa/
if [ -d kernel/x86/zenith ] && [ -f "$Q190_SRC/device/lenovo/q190_tv/kernel/patches/0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch" ]; then
    (cd kernel/x86/zenith && git apply --check "$Q190_SRC/device/lenovo/q190_tv/kernel/patches/0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch" && git apply "$Q190_SRC/device/lenovo/q190_tv/kernel/patches/0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch")
fi

echo "=== [4/6] Downloading Aaropa bootloader assets ==="
(cd bootable/aaropa && ./download.sh)

echo "=== [5/6] Configuring build environment & compiling lineage_q190_tv-user ==="
source build/envsetup.sh
lunch lineage_q190_tv-user
m -j"$JOBS" iso_img

echo "=== [6/6] Collecting release ISO & SHA256 ==="
mkdir -p "$Q190_SRC/../release"
OUT_ISO="$(ls -t out/target/product/q190_tv/*.iso | head -n1)"
cp -f "$OUT_ISO" "$Q190_SRC/../release/Q190-TV-OS-v1.5-x86_64.iso"
(cd "$Q190_SRC/../release" && sha256sum Q190-TV-OS-v1.5-x86_64.iso > Q190-TV-OS-v1.5-x86_64.iso.sha256sum)
echo "[OK] Full AOSP Q190 TV OS v1.5 (Final) build complete!"
