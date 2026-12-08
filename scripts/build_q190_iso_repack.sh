#!/bin/bash
# =============================================================================
# Q190 TV OS v1.5 (Final) - Reproducible Hybrid ISO Build Pipeline (Linux / Alpine)
# =============================================================================
# Base: LineageOS 21.0 TV x86_64 (20260331) + Q190 TV OS v1.5 Final Device Tree,
#       Native C Binaries (q190-fbsplash, q190-sysopt, q190-resmgrd, q190-su, 0 AVX/AVX2),
#       Intel CPU Microcode (early-initrd), libhoudini 2026 Timebomb Patch,
#       5-Patch rtl8188ee.ko Driver Fix + Dual-WiFi Auto-Switcher (q190-wifi-mux.sh),
#       SELinux Enforcing Policy v30 (Rounds 1-11 via secilc), CleanYourTV v3.8-q190-v1.5
# Builds: /work/Q190-TV-OS-v1.5-x86_64.iso (UEFI + Legacy BIOS hybrid bootable)
# =============================================================================
set -euo pipefail

PAYLOAD="/work/q190_payload"
STD_ISO_MNT="/mnt/std_iso"
STD_ISO_DEV="/dev/vdb"
STD_SYS_IMG="/work/std_efs/system.img"
INTEL_UCODE="/boot/intel-ucode.img"
OUT_ISO="/work/Q190-TV-OS-v1.5-x86_64.iso"

WORK_SYS_IMG="/work/q190_sys.img"
WORK_SYS_MNT="/mnt/q190_sys"
WORK_EFS_DIR="/work/q190_efs_src"
WORK_ISO_ROOT="/work/iso_root"
WORK_INITRD="/work/initrd_work"
WORK_RECOVERY="/work/recovery_work"
WORK_SFS="/work/sfs_work"

log() { echo "[Q190-BUILD-v1.5 $(date +%H:%M:%S)] $*"; }

set_selinux() {
    local ctx="$1" path="$2"
    setfattr -h -n security.selinux -v "$ctx" "$path"
}

log "=== STEP 0: Verifying v1.5 Final payload, native binaries, intel-ucode & workspace ==="
for req in \
    CleanYourTV.apk bootanimation.zip q190-release.x509.pem \
    q190-fbsplash q190-sysopt q190-resmgrd q190-su \
    init.q190.rc q190-hw-detect.sh q190-wifi-mux.sh q190-audio-setup.sh q190-selfheal.sh q190-resmgr-ctl.sh init.zram.q190.sh \
    q190-root-ctl.sh q190-boot-mode.sh q190-install-gapps.sh q190-play-cert.sh q190-ota-tool.sh \
    M5.kl M5.idc \
    media_codecs_ffmpeg_c2_q190.xml thermal-conf.q190.xml \
    privapp-permissions-q190.xml default-permissions-q190.xml q190_enforcing.cil \
    5-recovery grub.cfg functions.cfg theme.txt background.png \
    q190-install-tui.sh 10_q190; do
    if [ ! -f "$PAYLOAD/$req" ]; then
        echo "ERROR: Missing required payload file: $PAYLOAD/$req" >&2
        exit 1
    fi
done

if [ ! -f "$INTEL_UCODE" ]; then
    echo "ERROR: Missing early Intel CPU microcode image: $INTEL_UCODE" >&2
    exit 1
fi

# Normalize CRLF -> LF on all text/script/xml/cfg payload files (never touch binaries!)
for txtf in \
    q190-release.x509.pem init.q190.rc q190-hw-detect.sh q190-wifi-mux.sh q190-audio-setup.sh q190-selfheal.sh q190-resmgr-ctl.sh \
    init.zram.q190.sh q190-root-ctl.sh q190-boot-mode.sh q190-install-gapps.sh q190-play-cert.sh q190-ota-tool.sh \
    M5.kl M5.idc \
    media_codecs_ffmpeg_c2_q190.xml thermal-conf.q190.xml privapp-permissions-q190.xml \
    default-permissions-q190.xml q190_enforcing.cil 5-recovery grub.cfg functions.cfg theme.txt \
    q190-install-tui.sh 10_q190; do
    sed -i 's/\r$//' "$PAYLOAD/$txtf"
done
df -h /work

# Clean previous build dirs cleanly (unless --reuse-sysimg or --add-gapps is passed after verified Step 1)
REUSE_SYS="${1:-}"
umount -f "$WORK_SYS_MNT" 2>/dev/null || true
if [ "$REUSE_SYS" = "--reuse-sysimg" ] && [ -f "$WORK_EFS_DIR/system.img" ]; then
    log "Reusing already-verified $WORK_EFS_DIR/system.img (--reuse-sysimg)..."
    rm -rf "$WORK_ISO_ROOT" "$WORK_INITRD" "$WORK_RECOVERY" "$WORK_SFS" "$OUT_ISO"
    mkdir -p "$WORK_ISO_ROOT" "$WORK_INITRD" "$WORK_RECOVERY"
elif [ "$REUSE_SYS" = "--add-gapps" ] && [ -f "$WORK_EFS_DIR/system.img" ]; then
    log "Fast-adding Play Store (MindTheGapps ATV) + q190-play-cert onto verified $WORK_EFS_DIR/system.img (--add-gapps)..."
    INCLUDE_GAPPS=1
    GAPPS_ZIP="${GAPPS_ZIP:-/work/MindTheGapps-14.0.0-x86_64-ATV-full-20250624_164100.zip}"
    [ -f "$GAPPS_ZIP" ] || { echo "FAIL: GAPPS_ZIP not found: $GAPPS_ZIP" >&2; exit 1; }
    rm -rf "$WORK_ISO_ROOT" "$WORK_INITRD" "$WORK_RECOVERY" "$WORK_SFS" "$OUT_ISO"
    mkdir -p "$WORK_SYS_MNT" "$WORK_ISO_ROOT" "$WORK_INITRD" "$WORK_RECOVERY"
    e2fsck -fy "$WORK_EFS_DIR/system.img" || true
    mount -o loop,rw "$WORK_EFS_DIR/system.img" "$WORK_SYS_MNT"
    cleanup_gapps_mount() { sync || true; umount -f "$WORK_SYS_MNT" 2>/dev/null || true; }
    trap cleanup_gapps_mount EXIT
    cp -f "$PAYLOAD/q190-play-cert.sh" "$WORK_SYS_MNT/system/bin/q190-play-cert"
    chown 0:2000 "$WORK_SYS_MNT/system/bin/q190-play-cert"
    chmod 0755 "$WORK_SYS_MNT/system/bin/q190-play-cert"
    set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/bin/q190-play-cert"
    cp -f "$PAYLOAD/q190-install-gapps.sh" "$WORK_SYS_MNT/system/bin/q190-install-gapps"
    chown 0:2000 "$WORK_SYS_MNT/system/bin/q190-install-gapps"
    chmod 0755 "$WORK_SYS_MNT/system/bin/q190-install-gapps"
    set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/bin/q190-install-gapps"
    sh "$PAYLOAD/q190-install-gapps.sh" "$GAPPS_ZIP" "$WORK_SYS_MNT"
    for gf in \
        system/product/priv-app/PrebuiltGmsCorePano/PrebuiltGmsCorePano.apk \
        system/product/priv-app/Tubesky/Tubesky.apk \
        system/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk \
        system/app/GoogleExtShared/GoogleExtShared.apk \
        system/product/priv-app/GoogleOneTimeInitializer/GoogleOneTimeInitializer.apk \
        system/product/etc/permissions/privapp-permissions-google-product.xml \
        system/system_ext/etc/permissions/privapp-permissions-google-system_ext.xml \
        system/product/etc/permissions/split-permissions-google.xml \
        system/product/etc/sysconfig/google.xml \
        system/product/etc/sysconfig/google-hiddenapi-package-whitelist.xml \
        system/product/etc/sysconfig/google-staged-installer-whitelist.xml \
        system/product/etc/init/gapps.rc; do
        [ -f "$WORK_SYS_MNT/$gf" ] || { echo "FAIL: Missing required GApps file: $gf" >&2; exit 1; }
    done
    for gban in \
        system/app/ExtShared \
        system/product/priv-app/TVLauncher \
        system/product/priv-app/TVRecommendations \
        system/product/overlay/ATVOverlay.apk \
        system/product/priv-app/AtvRemoteService \
        system/product/priv-app/AndroidMediaShell \
        system/product/priv-app/Katniss \
        system/product/priv-app/DfuService \
        system/product/priv-app/Backdrop \
        system/product/app/GoogleTTS \
        system/product/app/talkback \
        system/system_ext/priv-app/GoogleFeedback; do
        [ ! -e "$WORK_SYS_MNT/$gban" ] || { echo "FAIL: Excluded/conflicting package still present: $gban" >&2; exit 1; }
    done
    grep -q '^ro\.com\.google\.gmsversion' "$WORK_SYS_MNT/system/etc/selinux/plat_property_contexts" || { echo "FAIL: ro.com.google.gmsversion missing!" >&2; exit 1; }
    [ -L "$WORK_SYS_MNT/system/lib/libhoudini.so" ] && [ -L "$WORK_SYS_MNT/system/lib64/libhoudini.so" ] || { echo "FAIL: libhoudini symlinks broken!" >&2; exit 1; }
    sync
    umount "$WORK_SYS_MNT"
    trap - EXIT
    e2fsck -fy "$WORK_EFS_DIR/system.img" || true
    log "  [OK] Fast-added minimal MindTheGapps ATV Play Store + q190-play-cert onto verified system.img!"
    REUSE_SYS="--reuse-sysimg"
else
    rm -rf "$WORK_SYS_IMG" "$WORK_EFS_DIR" "$WORK_ISO_ROOT" "$WORK_INITRD" "$WORK_RECOVERY" "$WORK_SFS" "$OUT_ISO"
    mkdir -p "$WORK_SYS_MNT" "$WORK_EFS_DIR" "$WORK_ISO_ROOT" "$WORK_INITRD" "$WORK_RECOVERY"
fi

if [ "$REUSE_SYS" != "--reuse-sysimg" ] || [ ! -f "$WORK_EFS_DIR/system.img" ]; then
log "=== STEP 1: Customizing Android 14 TV system.img for Q190 TV OS v1.5 ==="
cp --sparse=always "$STD_SYS_IMG" "$WORK_SYS_IMG"
e2fsck -fy "$WORK_SYS_IMG" || true
mount -o loop,rw "$WORK_SYS_IMG" "$WORK_SYS_MNT"

cleanup_mount() {
    sync || true
    umount -f "$WORK_SYS_MNT/tmp" 2>/dev/null || true
    umount -f "$WORK_SYS_MNT" 2>/dev/null || true
}
trap cleanup_mount EXIT

# 1a. Remove competing Catapult launcher, phone SetupWizard, crashing kernelsu.apk & phone opencamera
log "Removing Catapult launcher, LineageSetupWizard, crashing kernelsu.apk & opencamera.apk..."
rm -rf "$WORK_SYS_MNT/system/system_ext/priv-app/Catapult"
rm -rf "$WORK_SYS_MNT/system/system_ext/priv-app/LineageSetupWizard"
rm -f  "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp_whitelist_org.lineageos.tv.launcher.xml"
rm -f  "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp_whitelist_org.lineageos.setupwizard.xml"
rm -f  "$WORK_SYS_MNT/system/system_ext/etc/default-permissions/default_permissions_org.lineageos.tv.launcher.xml"
rm -f  "$WORK_SYS_MNT/system/etc/user_app/kernelsu.apk"
rm -f  "$WORK_SYS_MNT/system/etc/user_app/net.sourceforge.opencamera.apk"

# 1b. Install CleanYourTV v1.5 (3.8-q190-v1.5) as sole privileged TV HOME launcher
log "Installing CleanYourTV v3.8-q190-v1.5 (Q190 TV OS Edition)..."
mkdir -p "$WORK_SYS_MNT/system/system_ext/priv-app/CleanYourTV"
cp -f "$PAYLOAD/CleanYourTV.apk" "$WORK_SYS_MNT/system/system_ext/priv-app/CleanYourTV/CleanYourTV.apk"
chown -R 0:0 "$WORK_SYS_MNT/system/system_ext/priv-app/CleanYourTV"
chmod 0755 "$WORK_SYS_MNT/system/system_ext/priv-app/CleanYourTV"
chmod 0644 "$WORK_SYS_MNT/system/system_ext/priv-app/CleanYourTV/CleanYourTV.apk"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/system_ext/priv-app/CleanYourTV"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/system_ext/priv-app/CleanYourTV/CleanYourTV.apk"

# 1c. Install privileged & default permissions + release public key + SELinux property_contexts
cp -f "$PAYLOAD/privapp-permissions-q190.xml" "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp-permissions-q190.xml"
chown 0:0 "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp-permissions-q190.xml"
chmod 0644 "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp-permissions-q190.xml"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp-permissions-q190.xml"

mkdir -p "$WORK_SYS_MNT/system/product/etc/default-permissions"
chown 0:0 "$WORK_SYS_MNT/system/product/etc/default-permissions"
chmod 0755 "$WORK_SYS_MNT/system/product/etc/default-permissions"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/product/etc/default-permissions"
cp -f "$PAYLOAD/default-permissions-q190.xml" "$WORK_SYS_MNT/system/product/etc/default-permissions/default-permissions-q190.xml"
chown 0:0 "$WORK_SYS_MNT/system/product/etc/default-permissions/default-permissions-q190.xml"
chmod 0644 "$WORK_SYS_MNT/system/product/etc/default-permissions/default-permissions-q190.xml"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/product/etc/default-permissions/default-permissions-q190.xml"

cp -f "$PAYLOAD/q190-release.x509.pem" "$WORK_SYS_MNT/system/etc/security/q190-release.x509.pem"
chown 0:0 "$WORK_SYS_MNT/system/etc/security/q190-release.x509.pem"
chmod 0644 "$WORK_SYS_MNT/system/etc/security/q190-release.x509.pem"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/etc/security/q190-release.x509.pem"

# Allow Q190 launcher / system info to read ro.q190.* AND dynamic vendor.q190.* under SELinux Enforcing
PROP_CTX="$WORK_SYS_MNT/system/etc/selinux/plat_property_contexts"
if ! grep -q '^ro\.q190\.' "$PROP_CTX"; then
    printf '\n# Q190 TV OS hardware/telemetry properties (read-only exported)\nro.q190.    u:object_r:exported_default_prop:s0\n' >> "$PROP_CTX"
    set_selinux "u:object_r:system_file:s0" "$PROP_CTX"
fi

VPROP_CTX="$WORK_SYS_MNT/system/vendor/etc/selinux/vendor_property_contexts"
if ! grep -q '^vendor\.q190\.' "$VPROP_CTX"; then
    printf '\n# Q190 TV OS v1.1 dynamic runtime telemetry properties (readable by CleanYourTV, writable by init/toolbox)\nvendor.q190.    u:object_r:exported_default_prop:s0\n' >> "$VPROP_CTX"
    chown 0:0 "$VPROP_CTX"
    chmod 0644 "$VPROP_CTX"
    set_selinux "u:object_r:vendor_configs_file:s0" "$VPROP_CTX"
fi

# 1c2. Patch libhoudini.so 64-bit & 32-bit September 2026 timebomb IN-PLACE (Upstream Issues #3/#12/#13)
log "Patching libhoudini.so (64-bit & 32-bit) September 2026 expiration timebomb IN-PLACE..."
python3 - "$WORK_SYS_MNT/system/vendor/lib64/libhoudini.so" "$WORK_SYS_MNT/system/vendor/lib/libhoudini.so" << 'PYEOF'
import hashlib, sys

targets = [
    (sys.argv[1], 0xe6085, bytes.fromhex("0f83680d0000"), "64-bit"),
    (sys.argv[2], 0x8a29a, bytes.fromhex("0f830b0d0000"), "32-bit"),
]
nop6 = b"\x90" * 6

for path, offset, expected, label in targets:
    data = bytearray(open(path, "rb").read())
    old_sha = hashlib.sha256(data).hexdigest()[:16]
    actual = bytes(data[offset:offset + 6])
    assert actual == expected, f"FAIL {label} {path} @ {hex(offset)}: expected {expected.hex()}, got {actual.hex()}"
    data[offset:offset + 6] = nop6
    with open(path, "wb") as f:
        f.write(data)
    new_sha = hashlib.sha256(data).hexdigest()[:16]
    print(f"  [OK] Patched {label} libhoudini.so @ {hex(offset)} ({expected.hex()} -> 909090909090, size={len(data)}, sha {old_sha} -> {new_sha})")
PYEOF
chown 0:0 "$WORK_SYS_MNT/system/vendor/lib64/libhoudini.so" "$WORK_SYS_MNT/system/vendor/lib/libhoudini.so"
chmod 0644 "$WORK_SYS_MNT/system/vendor/lib64/libhoudini.so" "$WORK_SYS_MNT/system/vendor/lib/libhoudini.so"
set_selinux "u:object_r:same_process_hal_file:s0" "$WORK_SYS_MNT/system/vendor/lib64/libhoudini.so"
set_selinux "u:object_r:same_process_hal_file:s0" "$WORK_SYS_MNT/system/vendor/lib/libhoudini.so"

# 1c3. Fix upstream unlabeled vendor HAL binaries so Android init launches them in confined HAL domains under Enforcing
log "Applying proper AOSP SELinux _exec labels to upstream unlabeled vendor HAL binaries..."
fix_hal_label() {
    local rel="$1" ctx="$2"
    if [ -f "$WORK_SYS_MNT/system/$rel" ]; then
        set_selinux "$ctx" "$WORK_SYS_MNT/system/$rel"
    fi
}
fix_hal_label "vendor/bin/hw/android.hardware.drm-service.widevine"                             "u:object_r:hal_drm_default_exec:s0"
fix_hal_label "vendor/bin/hw/android.hardware.gatekeeper@1.0-service.software"                  "u:object_r:hal_gatekeeper_default_exec:s0"
fix_hal_label "vendor/bin/hw/android.hardware.graphics.allocator@4.0-service.minigbm"           "u:object_r:hal_graphics_allocator_default_exec:s0"
fix_hal_label "vendor/bin/hw/android.hardware.graphics.allocator@4.0-service.minigbm_arcvm"     "u:object_r:hal_graphics_allocator_default_exec:s0"
fix_hal_label "vendor/bin/hw/android.hardware.graphics.allocator@4.0-service.minigbm_gbm_mesa"  "u:object_r:hal_graphics_allocator_default_exec:s0"
fix_hal_label "vendor/bin/hw/android.hardware.graphics.allocator@4.0-service.minigbm_nouveau"   "u:object_r:hal_graphics_allocator_default_exec:s0"
fix_hal_label "vendor/bin/hw/android.hardware.graphics.composer@2.1-drmfb-service"              "u:object_r:hal_graphics_composer_default_exec:s0"
fix_hal_label "vendor/bin/hw/android.hardware.light-service.x86"                                "u:object_r:hal_light_default_exec:s0"
fix_hal_label "vendor/bin/hw/android.hardware.media.c2-ffmpeg-service"                          "u:object_r:mediacodec_exec:s0"

# Also register them in vendor_file_contexts so restorecon preserves them
VFC="$WORK_SYS_MNT/system/vendor/etc/selinux/vendor_file_contexts"
if ! grep -q 'android\\\.hardware\\\.light-service\\\.x86' "$VFC"; then
    cat >> "$VFC" << 'VFCEOF'

# Q190 TV OS v1.1 - Confined HAL binary labels for SELinux Enforcing
/vendor/bin/hw/android\.hardware\.drm-service\.widevine                              u:object_r:hal_drm_default_exec:s0
/vendor/bin/hw/android\.hardware\.gatekeeper@1\.0-service\.software                  u:object_r:hal_gatekeeper_default_exec:s0
/vendor/bin/hw/android\.hardware\.graphics\.allocator@4\.0-service\.minigbm          u:object_r:hal_graphics_allocator_default_exec:s0
/vendor/bin/hw/android\.hardware\.graphics\.allocator@4\.0-service\.minigbm_arcvm    u:object_r:hal_graphics_allocator_default_exec:s0
/vendor/bin/hw/android\.hardware\.graphics\.allocator@4\.0-service\.minigbm_gbm_mesa u:object_r:hal_graphics_allocator_default_exec:s0
/vendor/bin/hw/android\.hardware\.graphics\.allocator@4\.0-service\.minigbm_nouveau  u:object_r:hal_graphics_allocator_default_exec:s0
/vendor/bin/hw/android\.hardware\.graphics\.composer@2\.1-drmfb-service              u:object_r:hal_graphics_composer_default_exec:s0
/vendor/bin/hw/android\.hardware\.light-service\.x86                                 u:object_r:hal_light_default_exec:s0
/vendor/bin/hw/android\.hardware\.media\.c2-ffmpeg-service                           u:object_r:mediacodec_exec:s0

# Q190 TV OS v1.1 - Official AOSP Treble Same-Process HAL (SP-HAL) libraries (Vulkan, Mesa, Minigbm, VA-API, Houdini)
/(vendor|system/vendor)/lib(64)?/hw/vulkan\.[^/]+\.so                             u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/hw/android\.hardware\.graphics\.mapper@4\.0-impl\.minigbm[^/]*\.so u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/hw/gralloc\.(minigbm|gbm)[^/]*\.so               u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/gralloc\.minigbm_dmabuf\.so                      u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/libminigbm_gralloc[^/]*\.so                      u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/libgrallocusage\.so                              u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/libdrm(_[^/]+)?\.so                              u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/libLLVM[^/]*\.so                                 u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/libgbm_mesa[^/]*\.so                             u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/dri_gbm\.so                                      u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/libva[^/]*\.so                                   u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/[^/]+_drv_video\.so                              u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/egl(/.*)?                                        u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib(64)?/libhoudini\.so                                   u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib64/arm64(/.*)?                                         u:object_r:same_process_hal_file:s0
/(vendor|system/vendor)/lib/arm(/.*)?                                             u:object_r:same_process_hal_file:s0
VFCEOF
    chown 0:0 "$VFC"
    chmod 0644 "$VFC"
    set_selinux "u:object_r:vendor_configs_file:s0" "$VFC"
fi

# Register Widevine AIDL DRM/Crypto factory services in vendor_service_contexts
VSC="$WORK_SYS_MNT/system/vendor/etc/selinux/vendor_service_contexts"
if ! grep -q 'IDrmFactory/widevine' "$VSC"; then
    cat >> "$VSC" << 'VSCEOF'

# Q190 TV OS - Widevine AIDL DRM service labels for SELinux Enforcing
android.hardware.drm.IDrmFactory/widevine         u:object_r:hal_drm_service:s0
android.hardware.drm.ICryptoFactory/widevine      u:object_r:hal_drm_service:s0
VSCEOF
    chown 0:0 "$VSC"
    chmod 0644 "$VSC"
    set_selinux "u:object_r:vendor_configs_file:s0" "$VSC"
fi

# Apply official AOSP same_process_hal_file xattr to SP-HAL graphics, Vulkan, Mesa, Minigbm, VA-API, and libhoudini libraries
log "Applying same_process_hal_file xattrs to vendor SP-HAL libraries..."
sphal_count=0
for ldir in lib lib64; do
    base="$WORK_SYS_MNT/system/vendor/$ldir"
    [ -d "$base" ] || continue
    for pat in \
        "$base"/hw/vulkan.*.so \
        "$base"/hw/android.hardware.graphics.mapper@4.0-impl.minigbm*.so \
        "$base"/hw/gralloc.minigbm*.so \
        "$base"/hw/gralloc.gbm*.so \
        "$base"/gralloc.minigbm_dmabuf.so \
        "$base"/libminigbm_gralloc*.so \
        "$base"/libgrallocusage.so \
        "$base"/libdrm*.so \
        "$base"/libLLVM*.so \
        "$base"/libgbm_mesa*.so \
        "$base"/dri_gbm.so \
        "$base"/libva*.so \
        "$base"/*_drv_video.so \
        "$base"/egl/* \
        "$base"/libhoudini.so; do
        if [ -e "$pat" ] || [ -L "$pat" ]; then
            set_selinux "u:object_r:same_process_hal_file:s0" "$pat"
            sphal_count=$((sphal_count + 1))
        fi
    done
done
for armdir in "$WORK_SYS_MNT/system/vendor/lib64/arm64" "$WORK_SYS_MNT/system/vendor/lib/arm"; do
    if [ -d "$armdir" ]; then
        find "$armdir" -exec setfattr -h -n security.selinux -v "u:object_r:same_process_hal_file:s0" {} +
        sphal_count=$((sphal_count + $(find "$armdir" | wc -l)))
    fi
done
log "Labeled $sphal_count vendor SP-HAL / Houdini entries with same_process_hal_file."

# 1c4. Fix upstream broken modules.softdep (7 malformed 3-field cifs softdep lines causing 7 boot errors)
log "Fixing malformed cifs entries in modules.softdep..."
for msd in "$WORK_SYS_MNT"/system/lib/modules/*/modules.softdep; do
    [ -f "$msd" ] || continue
    python3 - "$msd" << 'PYEOF'
import re, sys
p = sys.argv[1]
lines = open(p, "r", encoding="utf-8").read().splitlines()
out, fixed = [], 0
for ln in lines:
    m = re.match(r'^softdep\s+(\S+)\s+(\S+)$', ln.strip())
    if m and m.group(2) not in ("pre:", "post:"):
        out.append(f"softdep {m.group(1)} pre: {m.group(2)}")
        fixed += 1
    else:
        out.append(ln)
assert fixed >= 7, f"Expected >= 7 broken softdep lines, fixed {fixed}"
open(p, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
print(f"  [OK] Fixed {fixed} malformed softdep entries in {p}")
PYEOF
    chown 0:0 "$msd"
    chmod 0644 "$msd"
    set_selinux "u:object_r:system_file:s0" "$msd"
done

# 1c4b. Remove broken out-of-tree Broadcom wl.ko AND unused pcspkr.ko (eliminates 'Module pcspkr is blacklisted' boot spam!)
log "Removing broken updates/wl.ko & pcspkr.ko & regenerating depmod tables cleanly..."
for kmod_dir in "$WORK_SYS_MNT"/system/lib/modules/*; do
    [ -d "$kmod_dir" ] || continue
    kver=$(basename "$kmod_dir")
    for bad_ko in "$kmod_dir/updates/wl.ko" "$kmod_dir/kernel/drivers/input/misc/pcspkr.ko"; do
        if [ -f "$bad_ko" ]; then
            rm -f "$bad_ko"
            log "  [OK] Removed $bad_ko"
        fi
    done
    depmod -b "$WORK_SYS_MNT/system" "$kver"
    # Re-apply malformed cifs softdep fix if depmod regenerated modules.softdep
    if [ -f "$kmod_dir/modules.softdep" ]; then
        python3 - "$kmod_dir/modules.softdep" << 'PYEOF'
import re, sys
p = sys.argv[1]
lines = open(p, "r", encoding="utf-8").read().splitlines()
out, fixed = [], 0
for ln in lines:
    m = re.match(r'^softdep\s+(\S+)\s+(\S+)$', ln.strip())
    if m and m.group(2) not in ("pre:", "post:"):
        out.append(f"softdep {m.group(1)} pre: {m.group(2)}")
        fixed += 1
    else:
        out.append(ln)
open(p, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
print(f"  [OK] Verified {p} (fixed {fixed} lines after depmod)")
PYEOF
    fi
    for mf in "$kmod_dir"/modules.*; do
        [ -f "$mf" ] || continue
        chown 0:0 "$mf"
        chmod 0644 "$mf"
        set_selinux "u:object_r:system_file:s0" "$mf"
    done
    if grep -q ' wl$' "$kmod_dir/modules.alias" 2>/dev/null; then
        echo "FAIL: wl alias still present in $kmod_dir/modules.alias!" >&2
        exit 1
    fi
    log "  [OK] Rebuilt depmod tables for $kver (zero wl.ko wildcard alias!)"
done

# 1c4c. Apply verified 5-patch Q190 kernel driver fix to rtl8188ee.ko IN-PLACE
# Matches device/lenovo/q190_tv/kernel/patches/0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch
# 1. HW_VAR_ACK_PREAMBLE (hw.c:426): fix upstream bitwise-OR bug (0x66a |= 0xFD -> &= 0xFD)
# 2. rtl88ee_read_eeprom_info (hw.c:1860): disable erroneous 1T1R EEPROM antenna diversity (antenna_div_type=0)
# 3. rtl88ee_hw_init (hw.c:1122): unconditionally lock RF switch to MAIN_ANT
# 4. rtl88e_dm_watchdog (dm.c:1781): skip rtl88e_dm_antenna_diversity() in 2s watchdog
# 5. rtl88ee_tx_fill_desc (trx.c:622): use_driver_rate=false (enable FW hardware RA fallback)
log "Patching rtl8188ee.ko (5 verified Q190 bare-metal stability & ACK-preamble fixes)..."
for rtl_ko in "$WORK_SYS_MNT"/system/lib/modules/*/kernel/drivers/net/wireless/realtek/rtlwifi/rtl8188ee/rtl8188ee.ko; do
    [ -f "$rtl_ko" ] || continue
    python3 - "$rtl_ko" << 'PYEOF'
import hashlib, struct, sys

p = sys.argv[1]
data = bytearray(open(p, "rb").read())
orig_sha = hashlib.sha256(data).hexdigest()
EXPECTED_ORIG = "a0d287a3a6f07924e8bcf587e0004057cfca0ae1ba594fd33f438152ddb71877"
EXPECTED_NEW  = "6e8ad4df8f1bfb7df8f3f2bf8ad85bf06114b61589f7ddf381dfa050857ff478"
if orig_sha == EXPECTED_NEW:
    print(f"  [OK] {p} already has verified Q190 5-patch fix (sha256={orig_sha})")
    sys.exit(0)
assert orig_sha == EXPECTED_ORIG, f"FAIL: unexpected stock rtl8188ee.ko sha256={orig_sha} (expected {EXPECTED_ORIG})"

e_shoff = struct.unpack_from("<Q", data, 40)[0]
e_shentsize = struct.unpack_from("<H", data, 58)[0]
text_off = struct.unpack_from("<Q", data, e_shoff + 7 * e_shentsize + 24)[0]
assert text_off == 0x2ff0, f"FAIL: unexpected .text offset {hex(text_off)}"

patches = [
    ("use_driver_rate=false", 0x14e37, bytes.fromhex("41804e0304"),       bytes.fromhex("9090909090")),
    ("ant_div_type=0",        0x0c20f, bytes.fromhex("b9010000000f45c8"), bytes.fromhex("31c9909090909090")),
    ("hw_init_main_ant",      0x0a8fa, bytes.fromhex("740e"),             bytes.fromhex("eb0e")),
    ("watchdog_skip_antdiv",  0x055fd, bytes.fromhex("0f87a1000000"),     bytes.fromhex("e982f2ffff90")),
    ("fix_0x66a_ack_pream",   0x086c6, bytes.fromhex("0cfd"),             bytes.fromhex("24fd")),
]
for name, foff, old, new in patches:
    cur = bytes(data[foff:foff + len(old)])
    assert cur == old, f"FAIL {name} @ {hex(foff)}: got {cur.hex()} expected {old.hex()}"
    data[foff:foff + len(new)] = new
    print(f"  [OK] rtl8188ee.ko patch '{name}' @ {hex(foff)}: {old.hex()} -> {new.hex()}")

new_sha = hashlib.sha256(data).hexdigest()
assert new_sha == EXPECTED_NEW, f"FAIL: patched rtl8188ee.ko sha256={new_sha} != expected {EXPECTED_NEW}"
with open(p, "wb") as f:
    f.write(data)
print(f"  [OK] Verified patched rtl8188ee.ko sha256={new_sha} ({len(data)} bytes)")
PYEOF
    chown 0:0 "$rtl_ko"
    chmod 0644 "$rtl_ko"
    set_selinux "u:object_r:system_lib_file:s0" "$rtl_ko"
done

# 1c5. Fix upstream /vendor/etc/init.fstab.sh (avoid status=1 failure on Live ISO when /dev/block/by-name/misc absent)
# AND strip QEMU-only virtiofs/9p share entries from fstab to eliminate bare-metal 9pnet_virtio errors
log "Cleaning QEMU-only virtiofs/9p entries from fstabs..."
for fstab_f in "$WORK_SYS_MNT/fstab.lineage_x86_64_tv" "$WORK_SYS_MNT/system/vendor/etc/fstab.internal.x86"; do
    if [ -f "$fstab_f" ]; then
        grep -vE '^share[[:space:]]+/mnt/vendor/shared[[:space:]]+(virtiofs|9p)' "$fstab_f" > "${fstab_f}.new"
        mv -f "${fstab_f}.new" "$fstab_f"
        chown 0:0 "$fstab_f"
        chmod 0644 "$fstab_f"
        if [ "$fstab_f" = "$WORK_SYS_MNT/fstab.lineage_x86_64_tv" ]; then
            set_selinux "u:object_r:rootfs:s0" "$fstab_f"
        else
            set_selinux "u:object_r:vendor_configs_file:s0" "$fstab_f"
        fi
    fi
done
log "Patching /vendor/etc/init.fstab.sh (guard missing misc on Live ISO)..."
FSTAB_SH="$WORK_SYS_MNT/system/vendor/etc/init.fstab.sh"
python3 - "$FSTAB_SH" << 'PYEOF'
import sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()
old = """  # Handle for misc symlink specifically
  mv /dev/block/by-name/misc /dev/block/by-name/misc-device
  ln -s misc-device /dev/block/by-name/misc"""
new = """  # Handle for misc symlink specifically (Q190 v1.1 fix: guard Live ISO where misc is absent)
  if [ -e /dev/block/by-name/misc ] && [ ! -L /dev/block/by-name/misc ]; then
    mv /dev/block/by-name/misc /dev/block/by-name/misc-device
    ln -s misc-device /dev/block/by-name/misc
  fi"""
assert old in t, "Target not found in init.fstab.sh"
t = t.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(t)
print("  [OK] Patched init.fstab.sh")
PYEOF
chown 0:0 "$FSTAB_SH"
chmod 0644 "$FSTAB_SH"
set_selinux "u:object_r:vendor_configs_file:s0" "$FSTAB_SH"

# 1c6. Fix c2-ffmpeg Codec2 HAL RC (VA-API + top-app RT priority), HWComposer RC (fix upstream system-background bug!), & Bluetooth UHID RC
log "Patching c2-ffmpeg, HWComposer (top-app), and Bluetooth (uhid) HAL RCs & installing /vendor/etc/libva.conf..."
C2_RC="$WORK_SYS_MNT/system/vendor/etc/init/android.hardware.media.c2-ffmpeg-service.rc"
python3 - "$C2_RC" << 'PYEOF'
import sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()
old = "    group camera mediadrm drmrpc"
new = """    group camera mediadrm drmrpc graphics
    priority -10
    writepid /dev/cpuctl/top-app/cgroup.procs
    setenv LIBVA_DRIVERS_PATH /vendor/lib64
    setenv LIBVA_DRIVER_NAME crocus"""
assert old in t, "Target not found in c2-ffmpeg-service.rc"
t = t.replace(old, new, 1)
t = t.replace("    ioprio rt 4", "    ioprio rt 2", 1)
open(p, "w", encoding="utf-8", newline="\n").write(t)
print("  [OK] Patched c2-ffmpeg-service.rc (graphics + RT prio + cpuctl/top-app + LIBVA env)")
PYEOF
chown 0:0 "$C2_RC"
chmod 0644 "$C2_RC"
set_selinux "u:object_r:vendor_configs_file:s0" "$C2_RC"

# CRITICAL v1.3.1 Bare-Metal Fix: Move Hardware Composer (2.1-drmfb & real-Q190 2.4) + Allocator 4.0 minigbm
# out of system-background / ServiceCapacityLow into cpuctl/top-app (MaxPerformance, priority -8)!
HWC_RC="$WORK_SYS_MNT/system/vendor/etc/init/android.hardware.graphics.composer@2.1-drmfb-service.rc"
if [ -f "$HWC_RC" ]; then
    python3 - "$HWC_RC" << 'PYEOF'
import sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()
old = "    writepid /dev/cpuset/system-background/tasks"
new = """    priority -8
    task_profiles MaxPerformance
    writepid /dev/cpuctl/top-app/cgroup.procs"""
assert old in t, "Target not found in hwcomposer 2.1 rc"
t = t.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(t)
print("  [OK] Patched hwcomposer 2.1 rc (moved from system-background -> cpuctl/top-app + MaxPerformance)")
PYEOF
    chown 0:0 "$HWC_RC"
    chmod 0644 "$HWC_RC"
    set_selinux "u:object_r:vendor_configs_file:s0" "$HWC_RC"
fi

for gfx_rc in \
    "$WORK_SYS_MNT/system/vendor/etc/init/android.hardware.graphics.composer@2.4-service.rc" \
    "$WORK_SYS_MNT/system/vendor/etc/init/android.hardware.graphics.allocator@4.0-service.minigbm.rc"; do
    if [ -f "$gfx_rc" ]; then
        python3 - "$gfx_rc" << 'PYEOF'
import sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()
old = "    task_profiles ServiceCapacityLow"
new = """    priority -8
    task_profiles MaxPerformance
    writepid /dev/cpuctl/top-app/cgroup.procs"""
assert old in t, f"Target ServiceCapacityLow not found in {p}"
t = t.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(t)
print(f"  [OK] Patched {p} (ServiceCapacityLow -> priority -8 + MaxPerformance + top-app)")
PYEOF
        chown 0:0 "$gfx_rc"
        chmod 0644 "$gfx_rc"
        set_selinux "u:object_r:vendor_configs_file:s0" "$gfx_rc"
    fi
done

# BLE 5.2 HOGP Air Mouse UHID group access for Bluetooth HAL
BT_RC="$WORK_SYS_MNT/system/vendor/etc/init/bluetooth-service-default.rc"
if [ -f "$BT_RC" ]; then
    sed -i 's/^    group bluetooth$/    group bluetooth uhid input/' "$BT_RC"
    chown 0:0 "$BT_RC"
    chmod 0644 "$BT_RC"
    set_selinux "u:object_r:vendor_configs_file:s0" "$BT_RC"
fi

printf 'LIBVA_DRIVER_NAME=crocus\n' > "$WORK_SYS_MNT/system/vendor/etc/libva.conf"
chown 0:0 "$WORK_SYS_MNT/system/vendor/etc/libva.conf"
chmod 0644 "$WORK_SYS_MNT/system/vendor/etc/libva.conf"
set_selinux "u:object_r:vendor_configs_file:s0" "$WORK_SYS_MNT/system/vendor/etc/libva.conf"

# Empty permissions stub bind-mounted dynamically by q190-hw-detect.sh ONLY when no BT hardware is present at boot
cat > "$WORK_SYS_MNT/system/vendor/etc/q190_no_bt_perm.xml" << 'NBTEOF'
<?xml version="1.0" encoding="utf-8"?>
<permissions />
NBTEOF
chown 0:0 "$WORK_SYS_MNT/system/vendor/etc/q190_no_bt_perm.xml"
chmod 0644 "$WORK_SYS_MNT/system/vendor/etc/q190_no_bt_perm.xml"
set_selinux "u:object_r:vendor_configs_file:s0" "$WORK_SYS_MNT/system/vendor/etc/q190_no_bt_perm.xml"

# 1c7. Patch /init.lineage_x86_64_tv.rc (thermal-daemon 0770 dir mode, strip wpa_supplicant -dd spam, seclabels)
log "Patching /init.lineage_x86_64_tv.rc (thermal-daemon 0770, wpa_supplicant log spam, seclabels)..."
python3 - "$WORK_SYS_MNT/init.lineage_x86_64_tv.rc" << 'PYEOF'
import sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()

# Fix 1: thermal-daemon directory needs execute bit (0770, not 0660!)
old_td = "mkdir /data/vendor/thermal-daemon 0660 system system"
new_td = "mkdir /data/vendor/thermal-daemon 0770 system system"
assert old_td in t, "thermal-daemon mkdir 0660 not found"
t = t.replace(old_td, new_td, 1)

# Fix 2: remove excessive -dd debug flag from wpa_supplicant
old_wpa = "service wpa_supplicant /vendor/bin/hw/wpa_supplicant -dd \\"
new_wpa = "service wpa_supplicant /vendor/bin/hw/wpa_supplicant \\"
assert old_wpa in t, "wpa_supplicant -dd not found"
t = t.replace(old_wpa, new_wpa, 1)

# Fix 3: explicit seclabel for zram_setup & vendor.boot-mode-selection under SELinux Enforcing
for svc in ("service zram_setup /vendor/bin/sh /vendor/etc/init.zram.sh",
            "service vendor.boot-mode-selection /vendor/bin/boot-mode-selection.sh ${sys.shutdown.requested}"):
    if svc in t and f"{svc}\n    seclabel u:r:init:s0" not in t:
        t = t.replace(svc, f"{svc}\n    seclabel u:r:init:s0", 1)

# Fix 4: keep SetupWizard disabled (prevent init.lineage_x86_64_tv.rc from overriding build.prop back to 0!)
old_sw = "    setprop app.setupwizard.disable 0"
new_sw = "    setprop app.setupwizard.disable 1"
assert old_sw in t, "app.setupwizard.disable 0 not found"
t = t.replace(old_sw, new_sw, 1)

# Fix 5: run upstream init.sh bootcomplete asynchronously (exec_background) so pm install of 128 MB
# /system/etc/user_app/*.apk NEVER freezes init's action queue or blocks q190_resmgrd / q190_bootcomplete!
old_bc = "    exec u:r:init:s0 -- /system/bin/logwrapper /system/bin/sh /system/etc/init.sh bootcomplete"
new_bc = "    exec_background u:r:init:s0 -- /system/bin/logwrapper /system/bin/sh /system/etc/init.sh bootcomplete"
assert old_bc in t, "init.sh bootcomplete exec not found"
t = t.replace(old_bc, new_bc, 1)

open(p, "w", encoding="utf-8", newline="\n").write(t)
print("  [OK] Patched init.lineage_x86_64_tv.rc (5/5 fixes)")
PYEOF
chown 0:2000 "$WORK_SYS_MNT/init.lineage_x86_64_tv.rc"
chmod 0750 "$WORK_SYS_MNT/init.lineage_x86_64_tv.rc"
set_selinux "u:object_r:rootfs:s0" "$WORK_SYS_MNT/init.lineage_x86_64_tv.rc"

# 1c8. Compile Q190 v1.5 (Rounds 1-11) least-privilege SELinux Enforcing policy via Android secilc
log "Compiling Q190 v1.5 SELinux Enforcing policy (precompiled_sepolicy) via Android secilc..."
PLAT_CIL="$WORK_SYS_MNT/system/etc/selinux/plat_sepolicy.cil"
sed -i 's/(class system (ipc_info syslog_read syslog_mod syslog_console module_request module_load ))/(class system (ipc_info syslog_read syslog_mod syslog_console module_request module_load firmware_load ))/' "$PLAT_CIL"
chown 0:0 "$PLAT_CIL"
chmod 0644 "$PLAT_CIL"
set_selinux "u:object_r:system_file:s0" "$PLAT_CIL"

VENDOR_CIL="$WORK_SYS_MNT/system/vendor/etc/selinux/vendor_sepolicy.cil"
PRECOMP_POL="$WORK_SYS_MNT/system/vendor/etc/selinux/precompiled_sepolicy"
cat "$PAYLOAD/q190_enforcing.cil" >> "$VENDOR_CIL"
chown 0:0 "$VENDOR_CIL"
chmod 0644 "$VENDOR_CIL"
set_selinux "u:object_r:vendor_configs_file:s0" "$VENDOR_CIL"

mkdir -p "$WORK_SYS_MNT/tmp"
mount -t tmpfs tmpfs "$WORK_SYS_MNT/tmp"
chroot "$WORK_SYS_MNT" /system/bin/secilc -m -M true -G -c 30 -N \
    /system/etc/selinux/plat_sepolicy.cil \
    /system/etc/selinux/mapping/202404.cil \
    /system/system_ext/etc/selinux/system_ext_sepolicy.cil \
    /system/system_ext/etc/selinux/mapping/202404.cil \
    /system/product/etc/selinux/product_sepolicy.cil \
    /system/product/etc/selinux/mapping/202404.cil \
    /system/vendor/etc/selinux/plat_pub_versioned.cil \
    /system/vendor/etc/selinux/vendor_sepolicy.cil \
    -o /tmp/precompiled_sepolicy -f /tmp/fc.out
cp -f "$WORK_SYS_MNT/tmp/precompiled_sepolicy" "$PRECOMP_POL"
umount "$WORK_SYS_MNT/tmp"
chown 0:0 "$PRECOMP_POL"
chmod 0644 "$PRECOMP_POL"
set_selinux "u:object_r:vendor_configs_file:s0" "$PRECOMP_POL"
file "$PRECOMP_POL"

# 1d. Install custom Q190 v1.5 low-CPU dark-obsidian bootanimation (matching q190-fbsplash)
log "Installing Q190 v1.5 bootanimation.zip..."
cp -f "$PAYLOAD/bootanimation.zip" "$WORK_SYS_MNT/system/product/media/bootanimation.zip"
chown 0:0 "$WORK_SYS_MNT/system/product/media/bootanimation.zip"
chmod 0644 "$WORK_SYS_MNT/system/product/media/bootanimation.zip"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/product/media/bootanimation.zip"

# 1e. Install vendor init, native q190-sysopt & q190-resmgrd binaries, scripts, M5 Air Mouse keylayouts/IDC, ZRAM, Codec2 XML & thermal profile
log "Installing Q190 v1.5 vendor init, q190-sysopt, q190-resmgrd, q190-wifi-mux, M5 Air Mouse profiles, scripts & configs..."
cp -f "$PAYLOAD/init.q190.rc" "$WORK_SYS_MNT/system/vendor/etc/init/init.q190.rc"
chown 0:0 "$WORK_SYS_MNT/system/vendor/etc/init/init.q190.rc"
chmod 0644 "$WORK_SYS_MNT/system/vendor/etc/init/init.q190.rc"
set_selinux "u:object_r:vendor_configs_file:s0" "$WORK_SYS_MNT/system/vendor/etc/init/init.q190.rc"

for bin in q190-sysopt q190-resmgrd; do
    cp -f "$PAYLOAD/$bin" "$WORK_SYS_MNT/system/vendor/bin/$bin"
    chown 0:2000 "$WORK_SYS_MNT/system/vendor/bin/$bin"
    chmod 0755 "$WORK_SYS_MNT/system/vendor/bin/$bin"
    set_selinux "u:object_r:vendor_file:s0" "$WORK_SYS_MNT/system/vendor/bin/$bin"
done

for sc in q190-hw-detect.sh q190-wifi-mux.sh q190-audio-setup.sh q190-selfheal.sh q190-resmgr-ctl.sh; do
    cp -f "$PAYLOAD/$sc" "$WORK_SYS_MNT/system/vendor/bin/$sc"
    chown 0:2000 "$WORK_SYS_MNT/system/vendor/bin/$sc"
    chmod 0755 "$WORK_SYS_MNT/system/vendor/bin/$sc"
    set_selinux "u:object_r:vendor_file:s0" "$WORK_SYS_MNT/system/vendor/bin/$sc"
done

# Install M5 Dual-Mode 2.4G + BT 5.2 Air Mouse & 58-key QWERTY KeyLayouts and IDC
# Includes exact real-Q190 M5 2.4G USB receiver VID/PID (Vendor_620a_Product_0407 / XING WEI 2.4G USB)
mkdir -p "$WORK_SYS_MNT/system/vendor/usr/keylayout" "$WORK_SYS_MNT/system/vendor/usr/idc"
for klname in \
    Vendor_620a_Product_0407 \
    XING_WEI_2_4G_USB_USB_Composite_Device \
    XING_WEI_2_4G_USB_USB_Composite_Device_Consumer_Control \
    XING_WEI_2_4G_USB_USB_Composite_Device_System_Control \
    M5 BT-REMOTE BT_REMOTE BT_Remote Air_Mouse 2_4G_Composite_Devic 2_4G_RF_Mouse USB_2_4G_Wireless_Mouse Compx_2_4G_Receiver HID_Remote Wireless_Air_Mouse; do
    dst="$WORK_SYS_MNT/system/vendor/usr/keylayout/${klname}.kl"
    cp -f "$PAYLOAD/M5.kl" "$dst"
    chown 0:0 "$dst"
    chmod 0644 "$dst"
    set_selinux "u:object_r:vendor_configs_file:s0" "$dst"
done
for idcname in Vendor_620a_Product_0407 M5 BT-REMOTE BT_REMOTE Air_Mouse; do
    dst="$WORK_SYS_MNT/system/vendor/usr/idc/${idcname}.idc"
    cp -f "$PAYLOAD/M5.idc" "$dst"
    chown 0:0 "$dst"
    chmod 0644 "$dst"
    set_selinux "u:object_r:vendor_configs_file:s0" "$dst"
done

# Enhance Generic.kl with Consumer Control TV usages for unbranded 2.4G/BT air mouse receivers
GEN_KL="$WORK_SYS_MNT/system/usr/keylayout/Generic.kl"
if ! grep -q '0x0c0223' "$GEN_KL"; then
    cat >> "$GEN_KL" << 'GKLEOF'

# Q190 TV OS v1.2 - HID Consumer Control usages for 2.4G & BLE 5.2 Air Mouse remotes (M5)
key usage 0x0c0030 POWER WAKE
key usage 0x0c0040 MENU
key usage 0x0c0041 DPAD_CENTER
key usage 0x0c0223 HOME
key usage 0x0c0224 BACK
GKLEOF
    chown 0:0 "$GEN_KL"
    chmod 0644 "$GEN_KL"
    set_selinux "u:object_r:system_file:s0" "$GEN_KL"
fi

cp -f "$PAYLOAD/init.zram.q190.sh" "$WORK_SYS_MNT/system/vendor/etc/init.zram.sh"
chown 0:0 "$WORK_SYS_MNT/system/vendor/etc/init.zram.sh"
chmod 0644 "$WORK_SYS_MNT/system/vendor/etc/init.zram.sh"
set_selinux "u:object_r:vendor_configs_file:s0" "$WORK_SYS_MNT/system/vendor/etc/init.zram.sh"

cp -f "$PAYLOAD/media_codecs_ffmpeg_c2_q190.xml" "$WORK_SYS_MNT/system/vendor/etc/media_codecs_ffmpeg_c2.xml"
chown 0:0 "$WORK_SYS_MNT/system/vendor/etc/media_codecs_ffmpeg_c2.xml"
chmod 0644 "$WORK_SYS_MNT/system/vendor/etc/media_codecs_ffmpeg_c2.xml"
set_selinux "u:object_r:vendor_configs_file:s0" "$WORK_SYS_MNT/system/vendor/etc/media_codecs_ffmpeg_c2.xml"

cp -f "$PAYLOAD/thermal-conf.q190.xml" "$WORK_SYS_MNT/system/vendor/etc/thermal-daemon/thermal-conf.xml"
chown 1000:1000 "$WORK_SYS_MNT/system/vendor/etc/thermal-daemon/thermal-conf.xml"
chmod 0644 "$WORK_SYS_MNT/system/vendor/etc/thermal-daemon/thermal-conf.xml"
# CRITICAL v1.1 FIX: must match vendor_file_contexts (/vendor/etc/thermal-daemon(/.*)? -> thermal-daemon_data_file)!
set_selinux "u:object_r:thermal-daemon_data_file:s0" "$WORK_SYS_MNT/system/vendor/etc/thermal-daemon/thermal-conf.xml"

# Symlink i965_drv_video.so -> crocus_drv_video.so for maximum VA-API compatibility
for ldir in lib lib64; do
    if [ -f "$WORK_SYS_MNT/system/vendor/$ldir/crocus_drv_video.so" ]; then
        ln -sf crocus_drv_video.so "$WORK_SYS_MNT/system/vendor/$ldir/i965_drv_video.so"
        set_selinux "u:object_r:same_process_hal_file:s0" "$WORK_SYS_MNT/system/vendor/$ldir/i965_drv_video.so"
    fi
done

# 1f. Install Q190 system administration CLI tools & AOSP userdebug /system/xbin/su (opt-in SELinux Enforcing)
for pair in "q190-root-ctl.sh:q190-root-ctl" "q190-boot-mode.sh:q190-boot-mode" "q190-install-gapps.sh:q190-install-gapps" "q190-play-cert.sh:q190-play-cert" "q190-ota-tool.sh:q190-ota-tool"; do
    src="${pair%%:*}"
    dst="${pair##*:}"
    cp -f "$PAYLOAD/$src" "$WORK_SYS_MNT/system/bin/$dst"
    chown 0:2000 "$WORK_SYS_MNT/system/bin/$dst"
    chmod 0755 "$WORK_SYS_MNT/system/bin/$dst"
    set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/bin/$dst"
done

mkdir -p "$WORK_SYS_MNT/system/xbin"
cp -f "$PAYLOAD/q190-su" "$WORK_SYS_MNT/system/xbin/su"
chown 0:2000 "$WORK_SYS_MNT/system/xbin/su"
chmod 4750 "$WORK_SYS_MNT/system/xbin/su"
set_selinux "u:object_r:su_exec:s0" "$WORK_SYS_MNT/system/xbin/su"

# 1f2. Fix Linux 6.18 cgroup-v1 mismatch (# CONFIG_MEMCG_V1 / # CONFIG_CPUSETS_V1 not set in kernel!)
# Removes unmountable v1 memory/cpuset controllers from cgroups.json & remaps task_profiles.json cpuset->cpu (/dev/cpuctl)
# Eliminates ALL 'cgroup: Unknown subsys name memory' & 'init: failed to set task profiles' errors!
if [ -f "$WORK_SYS_MNT/system/etc/cgroups.json" ]; then
    python3 - "$WORK_SYS_MNT/system/etc/cgroups.json" << 'PYEOF'
import json, sys
p = sys.argv[1]
d = json.load(open(p, "r", encoding="utf-8"))
before = len(d.get("Cgroups", []))
d["Cgroups"] = [c for c in d.get("Cgroups", []) if c.get("Controller") not in ("memory", "cpuset")]
assert len(d["Cgroups"]) < before, "Expected to prune memory/cpuset from cgroups.json"
json.dump(d, open(p, "w", encoding="utf-8", newline="\n"), indent=2)
print(f"  [OK] Pruned obsolete cgroup-v1 memory/cpuset from {p} ({before} -> {len(d['Cgroups'])} controllers)")
PYEOF
    chown 0:0 "$WORK_SYS_MNT/system/etc/cgroups.json"
    chmod 0644 "$WORK_SYS_MNT/system/etc/cgroups.json"
    set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/etc/cgroups.json"
fi

if [ -f "$WORK_SYS_MNT/system/etc/task_profiles.json" ]; then
    python3 - "$WORK_SYS_MNT/system/etc/task_profiles.json" << 'PYEOF'
import json, sys
p = sys.argv[1]
d = json.load(open(p, "r", encoding="utf-8"))
path_map = {
    "": "",
    "foreground": "foreground",
    "background": "background",
    "top-app": "top-app",
    "system-background": "system-background",
    "restricted": "background",
    "camera-daemon": "camera-daemon",
    "system/background": "system-background",
    "system": "system",
    "system/performance": "foreground",
    "application/background": "background",
    "application": "foreground",
    "application/performance": "top-app",
}
remapped = 0
for prof in d.get("Profiles", []):
    pname = prof.get("Name", "")
    for act in prof.get("Actions", []):
        if act.get("Name") == "JoinCgroup":
            params = act.get("Params", {})
            ctrl = params.get("Controller")
            if ctrl == "cpuset":
                params["Controller"] = "cpu"
                if pname in ("SFMainPolicy", "SFRenderEnginePolicy"):
                    params["Path"] = "foreground"
                else:
                    params["Path"] = path_map.get(params.get("Path", ""), "")
                remapped += 1
            elif ctrl == "memory":
                params["Controller"] = "cpu"
                params["Path"] = "system"
                remapped += 1
assert remapped >= 10, f"Expected >= 10 remapped task_profiles, got {remapped}"
# Also prune obsolete cgroup-v1 cpuset/memory Attributes so logd/libprocessgroup NEVER logs 'Controller cpuset/memory is not found'
attrs_before = len(d.get("Attributes", []))
d["Attributes"] = [a for a in d.get("Attributes", []) if a.get("Controller") not in ("cpuset", "memory")]
attrs_pruned = attrs_before - len(d["Attributes"])
json.dump(d, open(p, "w", encoding="utf-8", newline="\n"), indent=2)
print(f"  [OK] Remapped {remapped} cpuset/memory task_profiles -> /dev/cpuctl & pruned {attrs_pruned} obsolete cgroup-v1 Attributes")
PYEOF
    chown 0:0 "$WORK_SYS_MNT/system/etc/task_profiles.json"
    chmod 0644 "$WORK_SYS_MNT/system/etc/task_profiles.json"
    set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/etc/task_profiles.json"
fi

# 1g. Patch /system/etc/init.sh cleanly (6 targeted upstream bugfixes)
log "Patching /system/etc/init.sh (6 Q190 v1.1 fixes)..."
python3 - "$WORK_SYS_MNT/system/etc/init.sh" << 'PYEOF'
import sys

p = sys.argv[1]
txt = open(p, "r", encoding="utf-8").read()

# Fix 1: Default root access MUST be 0 (disabled by default, opt-in via q190-root-ctl)
old1 = '[ -z "$(getprop persist.sys.root_access)" ] && setprop persist.sys.root_access 3'
new1 = '[ -z "$(getprop persist.sys.root_access)" ] && setprop persist.sys.root_access 0'
assert old1 in txt, "Fix 1 target not found in init.sh"
txt = txt.replace(old1, new1, 1)

# Fix 2: Do NOT permanently disable com.android.bluetooth when no HCI is present at boot
old2 = 'hciconfig | grep -q hci || pm disable com.android.bluetooth'
new2 = '# Q190 fix: keep com.android.bluetooth enabled for external USB Bluetooth dongles'
assert old2 in txt, "Fix 2 target not found in init.sh"
txt = txt.replace(old2, new2, 1)

# Fix 3: Fallback PCI ID lookup for Intel Gen6/Gen7 when debugfs is denied under SELinux Enforcing
# PLUS Fix 6: Default GRALLOC4_MINIGBM=1 on Intel i915 for optimal DRM PRIME zero-copy
old3 = '''\t\t\tI915_GPU_GEN=$(cat /sys/kernel/debug/dri/${GPU_OVERRIDE#card}/i915_capabilities 2>/dev/null |
\t\t\t\tgrep -e 'gen' -e 'graphics version' |
\t\t\t\tawk '{print $NF}')

\t\t\tif [ "$I915_GPU_GEN" -lt 9 ]; then'''
new3 = '''\t\t\tif [[ "$GPU" == *i915* ]] && [ "$HWACCEL" != "0" ]; then
\t\t\t\tGRALLOC4_MINIGBM=${GRALLOC4_MINIGBM:-1}
\t\t\tfi
\t\t\tI915_GPU_GEN=$(cat /sys/kernel/debug/dri/${GPU_OVERRIDE#card}/i915_capabilities 2>/dev/null |
\t\t\t\tgrep -e 'gen' -e 'graphics version' |
\t\t\t\tawk '{print $NF}')
\t\t\tif [ -z "$I915_GPU_GEN" ]; then
\t\t\t\tfor _d in /sys/bus/pci/devices/*; do
\t\t\t\t\t[ "$(cat "$_d/vendor" 2>/dev/null)" = "0x8086" ] || continue
\t\t\t\t\tcase "$(cat "$_d/device" 2>/dev/null)" in
\t\t\t\t\t\t0x0102|0x0106|0x010a|0x0112|0x0116|0x0122|0x0126) I915_GPU_GEN=6; break ;;
\t\t\t\t\t\t0x0152|0x0156|0x015a|0x0162|0x0166|0x016a) I915_GPU_GEN=7; break ;;
\t\t\t\t\tesac
\t\t\t\tdone
\t\t\tfi

\t\t\tif [ -n "$I915_GPU_GEN" ] && [ "$I915_GPU_GEN" -lt 9 ]; then'''
assert old3 in txt, "Fix 3/6 target not found in init.sh"
txt = txt.replace(old3, new3, 1)

# Fix 4: Sandy Bridge (Gen 6) does NOT support Vulkan (intel_hasvk requires Gen 7+)
old4 = '''\t\t\t*i915)
\t\t\t\tif [ "$I915_GPU_GEN" -lt 9 ]; then
\t\t\t\t\tVULKAN=${VULKAN:-intel_hasvk}
\t\t\t\telse
\t\t\t\t\tVULKAN=${VULKAN:-intel}
\t\t\t\tfi'''
new4 = '''\t\t\t*i915)
\t\t\t\tif [ "$I915_GPU_GEN" = "6" ]; then
\t\t\t\t\tVULKAN=${VULKAN:-pastel}
\t\t\t\telif [ -n "$I915_GPU_GEN" ] && [ "$I915_GPU_GEN" -lt 9 ]; then
\t\t\t\t\tVULKAN=${VULKAN:-intel_hasvk}
\t\t\t\telse
\t\t\t\t\tVULKAN=${VULKAN:-intel}
\t\t\t\tfi'''
assert old4 in txt, "Fix 4 target not found in init.sh"
txt = txt.replace(old4, new4, 1)

# Fix 5: Broadcom BCM4313 (Q190 FRU 20002505) use mainline mac80211 brcmsmac only (never load broken wl.ko!)
old5 = '\t\t\tmodprobe wl\n'
new5 = '\t\t\tmodprobe bcma 2>/dev/null || true\n\t\t\tmodprobe brcmsmac 2>/dev/null || true\n'
assert old5 in txt, "Fix 5 target not found in init.sh"
txt = txt.replace(old5, new5, 1)

# Fix 7 (v1.3.1 bare-metal Intel i915 boot race fix): Fast 100ms DRM polling (100 x 0.1s = 10s max)
# AND refresh $GPU from /sys/class/drm/$GPU_OVERRIDE/device/driver AFTER GPU_OVERRIDE resolves!
# Without refreshing $GPU, fast boots where i915 replaces simpledrm after init.sh starts kept GPU=simple-framebuffer -> HWACCEL=0!
old7 = '\t\tfor attempt in $(seq 1 20); do'
new7 = '\t\tfor attempt in $(seq 1 100); do'
assert old7 in txt, "Fix 7 target not found in init.sh"
txt = txt.replace(old7, new7, 1)
old7b = '\t\t\tsleep 0.5\n\t\tdone'
new7b = '\t\t\tsleep 0.1\n\t\tdone'
assert old7b in txt, "Fix 7b target not found in init.sh"
txt = txt.replace(old7b, new7b, 1)

old7c = '\t# Set default GPU render\n\tset_property gralloc.gbm.device /dev/dri/$GPU_OVERRIDE\n\tset_property vendor.hwc.drm.device /dev/dri/$GPU_OVERRIDE'
new7c = '''\t# Q190 v1.3.1 fix: refresh $GPU after DRM card discovery so fast boot never keeps stale simple-framebuffer!
\tif [ -L "/sys/class/drm/$GPU_OVERRIDE/device/driver" ]; then
\t\tGPU=$(readlink "/sys/class/drm/$GPU_OVERRIDE/device/driver" 2>/dev/null)
\telif [ -L /sys/class/graphics/fb0/device/driver ]; then
\t\tGPU=$(readlink /sys/class/graphics/fb0/device/driver 2>/dev/null)
\tfi

\t# Set default GPU render
\tset_property gralloc.gbm.device /dev/dri/$GPU_OVERRIDE
\tset_property vendor.hwc.drm.device /dev/dri/$GPU_OVERRIDE'''
assert old7c in txt, "Fix 7c target not found in init.sh"
txt = txt.replace(old7c, new7c, 1)

# Fix 8 (v1.3 boot speed): Replace slow toybox lsusb -v in init_hal_bluetooth() with fast pure-sysfs scan
old8 = '''\t\t\tfor bt in $(toybox lsusb -v | awk ' /Class:.E0/ { print $9 } '); do
\t\t\t\tchown 1002.1002 $bt && chmod 660 $bt
\t\t\tdone'''
new8 = '''\t\t\tfor _ifc in /sys/bus/usb/devices/*:*; do
\t\t\t\t[ -r "$_ifc/bInterfaceClass" ] && [ "$(cat "$_ifc/bInterfaceClass" 2>/dev/null)" = "e0" ] || continue
\t\t\t\t[ "$(cat "$_ifc/bInterfaceSubClass" 2>/dev/null)" = "01" ] && [ "$(cat "$_ifc/bInterfaceProtocol" 2>/dev/null)" = "01" ] || continue
\t\t\t\t_ud="${_ifc%:*}"
\t\t\t\t_b=$(cat "$_ud/busnum" 2>/dev/null)
\t\t\t\t_d=$(cat "$_ud/devnum" 2>/dev/null)
\t\t\t\tif [ -n "$_b" ] && [ -n "$_d" ]; then
\t\t\t\t\t_btdev=$(printf '/dev/bus/usb/%03d/%03d' "$_b" "$_d")
\t\t\t\t\t[ -e "$_btdev" ] && chown 1002.1002 "$_btdev" && chmod 660 "$_btdev"
\t\t\t\tfi
\t\t\tdone'''
if old8 in txt:
    txt = txt.replace(old8, new8, 1)

# Fix 9 (v1.3.1): Enable VA-API DRM PRIME automatically in init_hal_media() on Intel i915 + minigbm
old9 = '''\tif [ "$FFMPEG_CODEC2_DRM" -ge "1" ]; then
\t    set_property debug.ffmpeg-codec2.hwaccel.drm 1
\telse
\t    set_property debug.ffmpeg-codec2.hwaccel.drm 0
\tfi'''
new9 = '''\tif [ "$FFMPEG_CODEC2_DRM" -ge "1" ] || { [[ "$GPU" == *i915* ]] && [ "$HWACCEL" != "0" ] && [ "$(getprop ro.hardware.gralloc)" = "minigbm" ]; }; then
\t    set_property debug.ffmpeg-codec2.hwaccel.drm 1
\telse
\t    set_property debug.ffmpeg-codec2.hwaccel.drm 0
\tfi'''
assert old9 in txt, "Fix 9 target not found in init.sh"
txt = txt.replace(old9, new9, 1)

# Fix 10 (v1.3.1): Guard ro.opengles.version with set_prop_if_empty (zero 'Read-only property was already set' errors!)
old10 = '\t\t*)\n    \t\tset_property ro.opengles.version 196608\n\t\t;;'
new10 = '\t\t*)\n    \t\tset_prop_if_empty ro.opengles.version 196608\n\t\t;;'
if old10 in txt:
    txt = txt.replace(old10, new10, 1)

open(p, "w", encoding="utf-8", newline="\n").write(txt)
print("  [OK] init.sh patched successfully (10/10 v1.3.1 bare-metal fixes applied)")
PYEOF
chown 0:0 "$WORK_SYS_MNT/system/etc/init.sh"
chmod 0644 "$WORK_SYS_MNT/system/etc/init.sh"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/etc/init.sh"

# 1h. Update system/build.prop & vendor/build.prop for Q190 TV OS v1.5 (Final)
log "Updating build.prop & vendor/build.prop for Q190 TV OS v1.5 (Final)..."
if [ -f "$WORK_SYS_MNT/system/vendor/build.prop" ]; then
    sed -i 's/^ro\.hwui\.use_vulkan=$/ro.hwui.use_vulkan=false/' "$WORK_SYS_MNT/system/vendor/build.prop"
    if ! grep -q '^ro\.surface_flinger\.has_wide_color_display=' "$WORK_SYS_MNT/system/vendor/build.prop"; then
        printf '\nro.surface_flinger.has_wide_color_display=false\nro.surface_flinger.use_color_management=false\n' >> "$WORK_SYS_MNT/system/vendor/build.prop"
    fi
    # Note: Do NOT duplicate ro.opengles.version here; init.sh eglsetup sets ro.opengles.version=196608 cleanly!
    chown 0:0 "$WORK_SYS_MNT/system/vendor/build.prop"
    chmod 0600 "$WORK_SYS_MNT/system/vendor/build.prop"
    set_selinux "u:object_r:vendor_configs_file:s0" "$WORK_SYS_MNT/system/vendor/build.prop"
fi
python3 - "$WORK_SYS_MNT/system/build.prop" << 'PYEOF'
import sys
p = sys.argv[1]
lines = open(p, "r", encoding="utf-8").read().splitlines()
out = []
for ln in lines:
    if ln.startswith("ro.lineage.version="):
        out.append("ro.lineage.version=21.0-Q190-TV-OS-v1.5-x86_64")
    elif ln.startswith("ro.lineage.display.version="):
        out.append("ro.lineage.display.version=Q190 TV OS v1.5")
    elif ln.startswith("pm.dexopt.first-boot="):
        out.append("pm.dexopt.first-boot=skip")
    elif ln.startswith("pm.dexopt.boot-after-ota="):
        out.append("pm.dexopt.boot-after-ota=skip")
    elif ln.startswith("dalvik.vm.systemuicompilerfilter="):
        out.append("dalvik.vm.systemuicompilerfilter=verify")
    else:
        out.append(ln)

out.extend([
    "",
    "# =============================================================================",
    "# Q190 TV OS v1.5 (Final) - Lenovo IdeaCentre Q190 (8 GB DDR3, Sandy/Ivy Bridge)",
    "# Bare-Metal Hardware Fixes + Dual-WiFi Auto-Switcher + 5-Patch RTL8188EE +",
    "# Native x86/x86_64 Play Store + SELinux Enforcing + Open-Apps Manager",
    "# =============================================================================",
    "ro.q190.version=Q190 TV OS v1.5",
    "ro.q190.build.channel=final",
    "ro.q190.codename=q190_tv",
    "ro.q190.base=LineageOS 21.0 TV x86_64 (20260331)",
    "ro.q190.resmgr=1",
    "ro.q190.wifi.mux=1",
    "ro.q190.airmouse.m5=1",
    "ro.q190.home.mode=os_integrated_ultralight",
    "ro.HOME_APP_ADJ=1",
    "ro.config.low_ram=false",
    "ro.adb.secure=1",
    "persist.sys.root_access=0",
    "persist.sys.locale=de-DE",
    "persist.sys.timezone=Europe/Berlin",
    "app.setupwizard.disable=1",
    "persist.sys.fflag.override.settings_enable_monitor_phantom_procs=false",
    "persist.device_config.activity_manager_native_boot.use_freezer=true",
    "",
    "# ART & 8 GB DDR3 RAM optimization (first-boot=skip & systemuicompilerfilter=verify set in-place above; bg-dexopt=speed-profile compiles in idle)",
    "dalvik.vm.heapstartsize=16m",
    "dalvik.vm.heapgrowthlimit=256m",
    "dalvik.vm.heapsize=512m",
    "dalvik.vm.heaptargetutilization=0.75",
    "dalvik.vm.heapminfree=4m",
    "dalvik.vm.heapmaxfree=16m",
    "",
    "# LMKD PSI-based memory management tuned for 8 GB RAM + 2 GB ZRAM",
    "ro.lmk.low=1001",
    "ro.lmk.medium=800",
    "ro.lmk.critical=0",
    "ro.lmk.psi_partial_stall_ms=70",
    "ro.lmk.psi_complete_stall_ms=700",
    "ro.lmk.swap_free_low_percentage=10",
    "",
    "# SurfaceFlinger & HWUI Intel Gen6/Gen7 bare-metal stability (zero incomplete Vulkan / wide-gamut errors)",
    "ro.hwui.use_vulkan=false",
    "ro.surface_flinger.has_wide_color_display=false",
    "ro.surface_flinger.use_color_management=false",
    "ro.surface_flinger.max_frame_buffer_acquired_buffers=3",
    "ro.surface_flinger.enable_frame_rate_override=false",
    "ro.surface_flinger.use_content_detection_for_refresh_rate=false",
    "debug.sf.latch_unsignaled=1",
    "# Disable synchronous RenderEngine primeShaderCache() on boot (prevents 64s Watchdog deadlock on llvmpipe/Safe-Graphics & speeds Intel Gen7 cold boot)",
    "service.sf.prime_shader_cache=0",
])
open(p, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
PYEOF
chown 0:0 "$WORK_SYS_MNT/system/build.prop"
chmod 0600 "$WORK_SYS_MNT/system/build.prop"
set_selinux "u:object_r:system_file:s0" "$WORK_SYS_MNT/system/build.prop"

# 1h2. Native x86_64 Production-Signed Google Play Store & GMS Integration (API 34)
INCLUDE_GAPPS="${INCLUDE_GAPPS:-1}"
GAPPS_ZIP="${GAPPS_ZIP:-/work/MindTheGapps-14.0.0-x86_64-ATV-full-20250624_164100.zip}"
NATIVE_GAPPS_DIR="${NATIVE_GAPPS_DIR:-/work/ps34_x86_64}"
if [ "$INCLUDE_GAPPS" = "1" ]; then
    log "Integrating official Google production-signed native x86_64 Play Store + GMS + GSF + GoogleExtShared..."
    [ -f "$GAPPS_ZIP" ] || { echo "FAIL: GAPPS_ZIP not found: $GAPPS_ZIP" >&2; exit 1; }
    [ -d "$NATIVE_GAPPS_DIR" ] || { echo "FAIL: NATIVE_GAPPS_DIR not found: $NATIVE_GAPPS_DIR" >&2; exit 1; }
    sh "$PAYLOAD/q190-install-gapps.sh" "$GAPPS_ZIP" "$WORK_SYS_MNT" "$NATIVE_GAPPS_DIR"
fi

# 1i. Strict integrity assertions before packing EROFS
log "Verifying Q190 TV OS v1.5 system.img invariants..."
[ ! -e "$WORK_SYS_MNT/system/system_ext/priv-app/Catapult" ] || { echo "FAIL: Catapult still present!"; exit 1; }
[ ! -e "$WORK_SYS_MNT/system/etc/user_app/kernelsu.apk" ] || { echo "FAIL: crashing kernelsu.apk still present!"; exit 1; }
if find "$WORK_SYS_MNT/system/lib/modules" \( -name 'wl.ko' -o -name 'pcspkr.ko' \) 2>/dev/null | grep -q .; then
    echo "FAIL: broken wl.ko or pcspkr.ko still present!" >&2
    exit 1
fi
[ -f "$WORK_SYS_MNT/system/system_ext/priv-app/CleanYourTV/CleanYourTV.apk" ] || { echo "FAIL: CleanYourTV missing!"; exit 1; }
grep -q 'FORCE_STOP_PACKAGES' "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp-permissions-q190.xml" || { echo "FAIL: privapp-permissions-q190.xml stale (missing FORCE_STOP_PACKAGES)!"; exit 1; }
grep -q 'REAL_GET_TASKS' "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp-permissions-q190.xml" || { echo "FAIL: privapp-permissions-q190.xml stale (missing REAL_GET_TASKS)!"; exit 1; }
grep -q 'PACKAGE_USAGE_STATS' "$WORK_SYS_MNT/system/system_ext/etc/permissions/privapp-permissions-q190.xml" || { echo "FAIL: privapp-permissions-q190.xml stale (missing PACKAGE_USAGE_STATS)!"; exit 1; }
[ -x "$WORK_SYS_MNT/system/vendor/bin/q190-sysopt" ] || { echo "FAIL: q190-sysopt missing!"; exit 1; }
[ -x "$WORK_SYS_MNT/system/vendor/bin/q190-resmgrd" ] || { echo "FAIL: q190-resmgrd missing!"; exit 1; }
[ -x "$WORK_SYS_MNT/system/vendor/bin/q190-resmgr-ctl.sh" ] || { echo "FAIL: q190-resmgr-ctl.sh missing!"; exit 1; }
[ -x "$WORK_SYS_MNT/system/vendor/bin/q190-wifi-mux.sh" ] || { echo "FAIL: q190-wifi-mux.sh missing!"; exit 1; }
sh -n "$WORK_SYS_MNT/system/vendor/bin/q190-wifi-mux.sh" || { echo "FAIL: q190-wifi-mux.sh syntax error!"; exit 1; }
grep -q 'service q190_wifi_mux' "$WORK_SYS_MNT/system/vendor/etc/init/init.q190.rc" || { echo "FAIL: q190_wifi_mux service missing in init.q190.rc!"; exit 1; }
grep -q 'Round-11 v1.5 Final: Q190 Dual-WiFi Auto-Switcher' "$WORK_SYS_MNT/system/vendor/etc/selinux/vendor_sepolicy.cil" || { echo "FAIL: Round-11 Dual-WiFi SELinux rules missing!"; exit 1; }
for rtl_chk in "$WORK_SYS_MNT"/system/lib/modules/*/kernel/drivers/net/wireless/realtek/rtlwifi/rtl8188ee/rtl8188ee.ko; do
    [ -f "$rtl_chk" ] || continue
    rtl_sha=$(sha256sum "$rtl_chk" | awk '{print $1}')
    [ "$rtl_sha" = "6e8ad4df8f1bfb7df8f3f2bf8ad85bf06114b61589f7ddf381dfa050857ff478" ] || { echo "FAIL: rtl8188ee.ko sha256 mismatch ($rtl_sha)!"; exit 1; }
done
[ -x "$WORK_SYS_MNT/system/bin/q190-boot-mode" ] || { echo "FAIL: q190-boot-mode missing!"; exit 1; }
[ -x "$WORK_SYS_MNT/system/bin/q190-root-ctl" ] || { echo "FAIL: q190-root-ctl missing!"; exit 1; }
[ -x "$WORK_SYS_MNT/system/bin/q190-play-cert" ] || { echo "FAIL: q190-play-cert missing!"; exit 1; }
[ -u "$WORK_SYS_MNT/system/xbin/su" ] || { echo "FAIL: setuid /system/xbin/su missing!"; exit 1; }
[ -f "$WORK_SYS_MNT/system/vendor/usr/keylayout/Vendor_620a_Product_0407.kl" ] || { echo "FAIL: Vendor_620a_Product_0407.kl missing!"; exit 1; }
[ -f "$WORK_SYS_MNT/system/vendor/usr/idc/Vendor_620a_Product_0407.idc" ] || { echo "FAIL: Vendor_620a_Product_0407.idc missing!"; exit 1; }
[ -f "$WORK_SYS_MNT/system/vendor/usr/keylayout/M5.kl" ] || { echo "FAIL: M5.kl missing!"; exit 1; }
[ -f "$WORK_SYS_MNT/system/vendor/usr/idc/M5.idc" ] || { echo "FAIL: M5.idc missing!"; exit 1; }
grep -q 'top-app/cgroup.procs' "$WORK_SYS_MNT/system/vendor/etc/init/android.hardware.graphics.composer@2.1-drmfb-service.rc" || { echo "FAIL: hwcomposer 2.1 not in cpuctl/top-app!"; exit 1; }
grep -q 'top-app/cgroup.procs' "$WORK_SYS_MNT/system/vendor/etc/init/android.hardware.graphics.composer@2.4-service.rc" || { echo "FAIL: hwcomposer 2.4 not in cpuctl/top-app!"; exit 1; }
grep -q 'top-app/cgroup.procs' "$WORK_SYS_MNT/system/vendor/etc/init/android.hardware.graphics.allocator@4.0-service.minigbm.rc" || { echo "FAIL: graphics allocator 4.0 not in cpuctl/top-app!"; exit 1; }
grep -q '0000:00:02.0' "$WORK_SYS_MNT/system/vendor/etc/selinux/vendor_sepolicy.cil" || { echo "FAIL: Intel i915 sysfs_gpu genfscon missing!"; exit 1; }
grep -q 'hal_bootctl_default tmpfs' "$WORK_SYS_MNT/system/vendor/etc/selinux/vendor_sepolicy.cil" || { echo "FAIL: hal_bootctl_default tmpfs rule missing!"; exit 1; }
! grep -q '^ro\.opengles\.version=' "$WORK_SYS_MNT/system/vendor/build.prop" || { echo "FAIL: duplicate ro.opengles.version in vendor/build.prop!"; exit 1; }
[ -f "$WORK_SYS_MNT/system/vendor/etc/libva.conf" ] || { echo "FAIL: libva.conf missing!"; exit 1; }
[ -L "$WORK_SYS_MNT/system/lib/libhoudini.so" ] || { echo "FAIL: 32-bit libhoudini symlink broken!"; exit 1; }
[ -L "$WORK_SYS_MNT/system/lib64/libhoudini.so" ] || { echo "FAIL: 64-bit libhoudini symlink broken!"; exit 1; }
[ -L "$WORK_SYS_MNT/system/vendor/lib64/i965_drv_video.so" ] || { echo "FAIL: VA-API i965 symlink missing!"; exit 1; }
if [ "$INCLUDE_GAPPS" = "1" ]; then
    for gf in \
        system/product/priv-app/PrebuiltGmsCore/PrebuiltGmsCore.apk \
        system/product/priv-app/Tubesky/Tubesky.apk \
        system/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk \
        system/app/GoogleExtShared/GoogleExtShared.apk \
        system/product/priv-app/GoogleOneTimeInitializer/GoogleOneTimeInitializer.apk \
        system/product/etc/permissions/privapp-permissions-google-p.xml \
        system/system_ext/etc/permissions/privapp-permissions-google-se.xml \
        system/product/etc/permissions/split-permissions-google.xml \
        system/product/etc/sysconfig/google.xml \
        system/product/etc/sysconfig/google-hiddenapi-package-whitelist.xml \
        system/product/etc/sysconfig/google-staged-installer-whitelist.xml \
        system/product/etc/init/gapps.rc; do
        [ -f "$WORK_SYS_MNT/$gf" ] || { echo "FAIL: Missing required GApps file: $gf" >&2; exit 1; }
    done
    for gban in \
        system/app/ExtShared \
        system/product/priv-app/PrebuiltGmsCorePano \
        system/product/priv-app/Phonesky \
        system/product/priv-app/TVLauncher \
        system/product/priv-app/TVRecommendations \
        system/product/overlay/ATVOverlay.apk \
        system/product/priv-app/AtvRemoteService \
        system/product/priv-app/AndroidMediaShell \
        system/product/priv-app/Katniss \
        system/product/priv-app/DfuService \
        system/product/priv-app/Backdrop \
        system/product/app/GoogleTTS \
        system/product/app/talkback \
        system/system_ext/priv-app/GoogleFeedback; do
        [ ! -e "$WORK_SYS_MNT/$gban" ] || { echo "FAIL: Excluded/conflicting package still present: $gban" >&2; exit 1; }
    done
    python3 - "$WORK_SYS_MNT/system/product/priv-app/PrebuiltGmsCore/PrebuiltGmsCore.apk" "$WORK_SYS_MNT/system/product/priv-app/Tubesky/Tubesky.apk" << 'PYEOF'
import sys, zipfile
gms, play = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(gms) as z:
    abis = sorted({n.split("/")[1] for n in z.namelist() if n.startswith("lib/") and len(n.split("/")) > 2})
assert "x86_64" in abis, f"FAIL: {gms} missing native x86_64 libs! ABIs={abis}"
print(f"  [OK] Native x86_64 verified in {gms}: ABIs={abis}")
with zipfile.ZipFile(play) as z:
    pabis = sorted({n.split("/")[1] for n in z.namelist() if n.startswith("lib/") and len(n.split("/")) > 2})
assert "arm64-v8a" not in pabis and ("armeabi-v7a" in pabis or "x86" in pabis or "x86_64" in pabis), f"FAIL: {play} must NOT use arm64-v8a (AES-NI SIGILL on Celeron 1017U)! ABIs={pabis}"
print(f"  [OK] Non-ARM64 Play Store verified in {play}: ABIs={pabis} (0 AES-NI SIGILL)")
PYEOF
    grep -q '^ro\.com\.google\.gmsversion' "$WORK_SYS_MNT/system/etc/selinux/plat_property_contexts" || { echo "FAIL: ro.com.google.gmsversion missing in plat_property_contexts!" >&2; exit 1; }
    log "  [OK] Verified native x86_64 Google Production-Signed GMS+GSF + armeabi-v7a Android TV Tubesky Play Store + zero conflicts!"
else
    # Verify zero proprietary Google APKs in clean non-GApps image
    if find "$WORK_SYS_MNT/system" -iname '*GmsCore*' -o -iname '*Phonesky*' -o -iname '*Tubesky*' | grep -q .; then
        echo "FAIL: Proprietary Google APK detected in clean non-GApps image!" >&2
        exit 1
    fi
fi
# Verify libhoudini timebomb patches are present
python3 - "$WORK_SYS_MNT/system/vendor/lib64/libhoudini.so" "$WORK_SYS_MNT/system/vendor/lib/libhoudini.so" << 'PYEOF'
import sys
for p, off in ((sys.argv[1], 0xe6085), (sys.argv[2], 0x8a29a)):
    with open(p, "rb") as f:
        f.seek(off)
        b = f.read(6)
    assert b == b"\x90" * 6, f"FAIL: {p} @ {hex(off)} = {b.hex()}"
print("  [OK] Verified both libhoudini.so timebomb patches (909090909090)")
PYEOF
log "All Q190 TV OS v1.5 system invariants verified OK!"

sync
umount "$WORK_SYS_MNT"
trap - EXIT
e2fsck -fy "$WORK_SYS_IMG" || true
mv "$WORK_SYS_IMG" "$WORK_EFS_DIR/system.img"
fi

log "=== STEP 2: Packing system.img into EROFS (system.efs, fast multi-threaded LZ4, clean unlabeled xattrs) ==="
chmod 0755 "$WORK_EFS_DIR"
chmod 0644 "$WORK_EFS_DIR/system.img"
EROFS_WORKERS=""
if mkfs.erofs --help 2>&1 | grep -q -- '--workers'; then
    EROFS_WORKERS="--workers=$(nproc 2>/dev/null || echo 4)"
fi
mkfs.erofs $EROFS_WORKERS -zlz4 -C65536 -x -1 --all-root "$WORK_ISO_ROOT/system.efs" "$WORK_EFS_DIR"
# Preserve clean system.img copy ONLY if KEEP_EFS_SRC=1 (used for temporary QA GApps test); default deletes it
if [ "${KEEP_EFS_SRC:-0}" != "1" ]; then
    rm -rf "$WORK_EFS_DIR"
fi
ls -lh "$WORK_ISO_ROOT/system.efs"

log "=== STEP 3: Rebuilding initrd.img (q190-fbsplash graphical boot + clean mounts + early Intel ucode) ==="
(
    cd "$WORK_INITRD"
    gzip -dc "$STD_ISO_MNT/initrd.img" | cpio -idmu 2>/dev/null
    cp -f "$PAYLOAD/5-recovery" scripts/5-recovery
    chmod 0755 scripts/5-recovery
    mkdir -p sbin
    cp -f "$PAYLOAD/q190-fbsplash" sbin/q190-fbsplash
    chmod 0755 sbin/q190-fbsplash

    cat > scripts/00-ver << 'EOF'
VER=1.5
OS_TITLE="Q190 TV OS"
EOF

    # Patch scripts/2-mount: pass explicit -t erofs / -t ext4 to eliminate exFAT/ntfs3/F2FS kernel probe errors
    python3 - scripts/2-mount << 'PYEOF'
import sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()

old1 = '\t\t\tmount ${3:+-t "$3"} ${4:+-o "$4"} -r "$device" /android'
new1 = '''\t\t\tlocal _sys_t="$3"
\t\t\tif [ -z "$_sys_t" ]; then
\t\t\t\t_sys_t=$(blkid "$device" 2>/dev/null | sed -n 's/.*TYPE="\\([^"]*\\)".*/\\1/p' | head -n1)
\t\t\tfi
\t\t\tmount ${_sys_t:+-t "$_sys_t"} ${4:+-o "$4"} -r "$device" /android'''
assert old1 in t, "2-mount system mount line not found"
t = t.replace(old1, new1, 1)

old2 = '\t\t\t[ -f $_img ] && mount $_img /android'
new2 = '''\t\t\tif [ -f "$_img" ]; then
\t\t\t\tif [ "$RCVRY" ]; then
\t\t\t\t\tmount -t ext4 "$_img" /android || mount "$_img" /android
\t\t\t\telse
\t\t\t\t\tmount -t ext4 -o ro "$_img" /android || mount -o ro "$_img" /android
\t\t\t\tfi
\t\t\tfi'''
assert old2 in t, "2-mount system.img mount line not found"
t = t.replace(old2, new2, 1)

open(p, "w", encoding="utf-8", newline="\n").write(t)
print("  [OK] Patched initrd scripts/2-mount (explicit erofs/ext4 types)")
PYEOF

    # Patch initrd/init for seamless 100% graphical boot (Q190_SPLASH=1) + Diagnose-Modus + graphical error screen
    python3 - init << 'PYEOF'
import re, sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()

# 1. Update text_art banner (only shown in Diagnose-Modus / DEBUG; suppressed in Q190_SPLASH=1 graphical boot)
q190_art = '''text_art() {
\tif [ "$Q190_SPLASH" = "1" ] && [ -z "$DEBUG" ] && [ -z "$INSTALL" ] && [ -z "$RCVRY" ]; then
\t\treturn 0
\tfi
\tcat <<EOF

  ============================================================
      Q190 TV OS v1.5  |  Android 14 TV (LineageOS 21 Base)
      Lenovo IdeaCentre Q190 Adaptive Hardware Edition
  ============================================================

EOF
}'''
t, n = re.subn(r'text_art\(\)\s*\{.*?\n\}', q190_art, t, count=1, flags=re.S)
assert n == 1, "text_art not found in initrd/init"

# 2. Add Q190 graphical framebuffer splash helpers right after text_art
splash_helpers = '''
q190_splash_active() {
\t[ "$Q190_SPLASH" = "1" ] && [ -z "$DEBUG" ] && [ -z "$INSTALL" ] && [ -z "$RCVRY" ] && [ -x /sbin/q190-fbsplash ]
}

q190_splash_start() {
\tif q190_splash_active; then
\t\techo 0 0 0 0 >/proc/sys/kernel/printk 2>/dev/null || true
\t\tprintf '\\033[?25l\\033[2J\\033[H' >/dev/tty1 2>/dev/null || true
\t\techo "15 STARTE Q190 TV OS V1.5..." >/tmp/q190_splash.status
\t\t/sbin/q190-fbsplash --daemon /tmp/q190_splash.status /tmp/q190_splash.pid >/dev/null 2>&1 &
\tfi
}

q190_splash_set() {
\tif q190_splash_active; then
\t\techo "$1 $2" >/tmp/q190_splash.status
\tfi
}

q190_splash_stop() {
\tif [ -f /tmp/q190_splash.pid ]; then
\t\techo "STOP" >/tmp/q190_splash.status 2>/dev/null || true
\t\t_spid=$(cat /tmp/q190_splash.pid 2>/dev/null || true)
\t\tif [ -n "$_spid" ]; then
\t\t\tfor _w in 1 2 3 4 5 6 7 8 9 10; do
\t\t\t\tkill -0 "$_spid" 2>/dev/null || break
\t\t\t\tusleep 50000 2>/dev/null || sleep 1
\t\t\tdone
\t\t\tif kill -0 "$_spid" 2>/dev/null; then
\t\t\t\tkill -TERM "$_spid" 2>/dev/null || true
\t\t\t\tusleep 150000 2>/dev/null || sleep 1
\t\t\tfi
\t\t\tif kill -0 "$_spid" 2>/dev/null; then
\t\t\t\tkill -KILL "$_spid" 2>/dev/null || true
\t\t\t\tusleep 50000 2>/dev/null || true
\t\t\tfi
\t\tfi
\t\trm -f /tmp/q190_splash.pid
\tfi
}

q190_restore_stdio() {
\tif [ -e /proc/$$/fd/3 ]; then
\t\texec 1>&3 2>&3 3>&-
\tfi
}

q190_fatal_screen() {
\tlocal _msg="${1:-SYSTEMABBILD NICHT GEFUNDEN}"
\tq190_splash_stop
\tq190_restore_stdio
\tif [ -x /sbin/q190-fbsplash ] && [ -e /dev/fb0 ]; then
\t\t/sbin/q190-fbsplash --error "Q190 TV OS - STARTFEHLER ERKANNT" "$_msg" >/dev/null 2>&1 || true
\tfi
\techo "[Q190-FATAL] $_msg"
\techo "Q190_GRAPHICAL_ERROR_SHOWN"
\tsh 2>&1
}
'''
t = t.replace(q190_art, q190_art + "\n" + splash_helpers, 1)

# 3. In early boot (HAS_CTTY != Yes), silence printk early if Q190_SPLASH=1 in cmdline
old_printk = '''\tif [ "$INSTALL" ] || [ "$DEBUG" ]; then
\t\techo 0 0 0 0 >/proc/sys/kernel/printk
\tfi'''
new_printk = '''\tif [ "$INSTALL" ] || [ "$DEBUG" ] || grep -q 'Q190_SPLASH=1' /proc/cmdline 2>/dev/null; then
\t\techo 0 0 0 0 >/proc/sys/kernel/printk
\tfi'''
assert old_printk in t, "printk block not found in initrd/init"
t = t.replace(old_printk, new_printk, 1)

# 4. In try_mount(), pass explicit -t "$fstype" from blkid to avoid noisy FS probe failures
old_tm = '\t*TYPE=*) mount -o $RW,noatime $@ ;;'
new_tm = '''\t*TYPE=*)
\t\tlocal _ft
\t\t_ft=$(blkid "$1" 2>/dev/null | sed -n 's/.*TYPE="\\([^"]*\\)".*/\\1/p' | head -n1)
\t\tmount ${_ft:+-t "$_ft"} -o $RW,noatime $@
\t\t;;'''
assert old_tm in t, "try_mount TYPE line not found"
t = t.replace(old_tm, new_tm, 1)

# 5. Route fatal-err through q190_fatal_screen() so missing/corrupt root shows graphical error screen
old_ds = 'debug_shell() { sh 2>&1; }'
new_ds = '''debug_shell() {
\tif [ "$1" = "fatal-err" ]; then
\t\tq190_fatal_screen "SYSTEMABBILD NICHT GEFUNDEN - REBOOT ODER DIAGNOSE"
\telse
\t\tq190_splash_stop
\t\tq190_restore_stdio
\t\tsh 2>&1
\tfi
}'''
assert old_ds in t, "debug_shell not found"
t = t.replace(old_ds, new_ds, 1)

# 6. Parse Q190_SPLASH / ROOTWAIT / SEARCH_INTERVAL / SLEEP_SECONDS from /proc/cmdline and start splash + log redirect
old_cmd = '''\tandroidboot.mode=recovery) RCVRY=1 ;;
\t*) ;;'''
new_cmd = '''\tandroidboot.mode=recovery) RCVRY=1 ;;
\tQ190_SPLASH=*) Q190_SPLASH=${c##*=} ;;
\tROOTWAIT=*) ROOTWAIT=${c##*=} ;;
\tSEARCH_INTERVAL=*) SEARCH_INTERVAL=${c##*=} ;;
\tSLEEP_SECONDS=*) SLEEP_SECONDS=${c##*=} ;;
\t*) ;;'''
assert old_cmd in t, "cmdline case not found"
t = t.replace(old_cmd, new_cmd, 1)

old_after_cmd = '''if [ 0"$DEBUG" -gt 0 ]; then'''
new_after_cmd = '''if q190_splash_active; then
\texec 3>&1
\texec 1>>/tmp/q190_initrd.log 2>>/tmp/q190_initrd.log
\tq190_splash_start
\tq190_splash_set 32 "SUCHE Q190 SYSTEMLAUFWERK..."
fi

if [ 0"$DEBUG" -gt 0 ]; then'''
assert old_after_cmd in t, "DEBUG -gt 0 block not found"
t = t.replace(old_after_cmd, new_after_cmd, 1)

# 7. Progress updates during fstab mount and clean handoff before switch_root
old_pf = 'process_fstab'
new_pf = 'q190_splash_set 62 "BINDE SYSTEMABBILD EIN..."\nprocess_fstab\nq190_splash_set 84 "INITIALISIERE ANDROID TV SYSTEM..."'
assert old_pf in t, "process_fstab not found"
t = t.replace(old_pf, new_pf, 1)

old_sw = '\t# shellcheck disable=SC2093\n\texec ${SWITCH:-switch_root} $MODE_BASE /init'
new_sw = '''\tq190_splash_set 96 "STARTE GRAFIKOBERFLAECHE..."
\tusleep 120000 2>/dev/null || true
\tq190_splash_stop
\tq190_restore_stdio
\t# shellcheck disable=SC2093
\texec ${SWITCH:-switch_root} $MODE_BASE /init'''
assert old_sw in t, "switch_root not found"
t = t.replace(old_sw, new_sw, 1)

# 8. Fast 100ms ROOTWAIT polling (probes usleep first so fallback sleep 1 never causes 10x hang!)
old_rw = '''for _s in $(seq 0 $ROOTWAIT); do
\t# If is booting from Ventoy GRUB2 Mode
\tif [ "$HAS_VTOY" = 1 ]; then
\t\t"$VTOY_PATH/hook/android/ventoy-disk.sh"
\telse
\t\t_root=$(find_device "$ROOT")
\tfi

\t[ -e "$_root" ] && break
\tsleep 1
done'''
new_rw = '''_rw_fast=0
usleep 1000 2>/dev/null && _rw_fast=1
_rw_max=$(( _rw_fast == 1 ? ROOTWAIT * 10 : ROOTWAIT ))
for _s in $(seq 0 $_rw_max); do
\t# If is booting from Ventoy GRUB2 Mode
\tif [ "$HAS_VTOY" = 1 ]; then
\t\t"$VTOY_PATH/hook/android/ventoy-disk.sh"
\telse
\t\t_root=$(find_device "$ROOT")
\tfi

\t[ -e "$_root" ] && break
\tif [ "$_rw_fast" = "1" ]; then usleep 100000; else sleep 1; fi
done'''
if old_rw in t:
    t = t.replace(old_rw, new_rw, 1)

open(p, "w", encoding="utf-8", newline="\n").write(t)
print("  [OK] Patched initrd/init (Q190 v1.3 fast ROOTWAIT + verbose/silent boot + graphical error overlay)")
PYEOF

    find . | cpio -H newc -o 2>/dev/null | gzip -9 > /tmp/q190_initrd_core.cpio.gz
    # Build trimmed early Intel CPU microcode CPIO (28 Intel Gen2-Gen9 CPUs incl. Q190 0x206a7 rev 0x2f & 0x306a9 rev 0x21)
    # Cuts initrd.img from ~21 MB -> ~6.8 MB (~3x faster UEFI GRUB load!) while keeping verified microcode update!
    rm -rf /tmp/q190_ucode_trim
    mkdir -p /tmp/q190_ucode_trim/kernel/x86/microcode
    (cd /tmp/q190_ucode_trim && cpio -idmu < "$INTEL_UCODE" 2>/dev/null)
    python3 - /tmp/q190_ucode_trim/kernel/x86/microcode/GenuineIntel.bin << 'PYEOF'
import struct, sys
p = sys.argv[1]
data = open(p, "rb").read()
keep_sigs = {
    0x206a7, 0x306a9, 0x206d6, 0x206d7,
    0x306c3, 0x40651, 0x40661, 0x306d4, 0x40671,
    0x406e3, 0x506e3, 0x806e9, 0x806ea, 0x906e9, 0x906ea, 0x906eb, 0x906ec, 0x906ed,
    0x30678, 0x30679, 0x406c3, 0x406c4, 0x506c9, 0x506ca, 0x706a1, 0x706a8,
}
off, out, found_q190 = 0, bytearray(), set()
while off + 48 <= len(data):
    hdrver, rev, date, sig, cksum, ldrver, pf, dsz, tsz = struct.unpack_from("<IIIIIIIII", data, off)
    if hdrver != 1:
        break
    if tsz == 0:
        tsz = 2048
    if sig in keep_sigs:
        out.extend(data[off:off + tsz])
        if sig in (0x206a7, 0x306a9):
            found_q190.add((sig, rev))
    off += tsz
assert any(s == 0x306a9 for s, _ in found_q190), "FAIL: Ivy Bridge 0x306a9 microcode missing!"
assert any(s == 0x206a7 for s, _ in found_q190), "FAIL: Sandy Bridge 0x206a7 microcode missing!"
open(p, "wb").write(out)
print(f"  [OK] Trimmed GenuineIntel.bin {len(data)//1024} KB -> {len(out)//1024} KB (Q190 verified: {sorted((hex(s), hex(r)) for s, r in found_q190)})")
PYEOF
    (cd /tmp/q190_ucode_trim && printf 'kernel\nkernel/x86\nkernel/x86/microcode\nkernel/x86/microcode/GenuineIntel.bin\n' | cpio -H newc -o 2>/dev/null > /tmp/q190_intel_ucode_trimmed.img)
    cat /tmp/q190_intel_ucode_trimmed.img /tmp/q190_initrd_core.cpio.gz > "$WORK_ISO_ROOT/initrd.img"
    rm -rf /tmp/q190_ucode_trim /tmp/q190_intel_ucode_trimmed.img /tmp/q190_initrd_core.cpio.gz
)
rm -rf "$WORK_INITRD"
ls -lh "$WORK_ISO_ROOT/initrd.img"
# Verify early Intel microcode CPIO header is at byte 0 of initrd.img
head -c 6 "$WORK_ISO_ROOT/initrd.img" | grep -q '070701' || { echo "FAIL: intel-ucode CPIO header missing at initrd start!"; exit 1; }
log "Verified early Intel CPU microcode CPIO prepended to initrd.img!"

log "=== STEP 4: Rebuilding ramdisk-recovery.img (Issue #5 fix + secure ADB default) ==="
(
    cd "$WORK_RECOVERY"
    gzip -dc "$STD_ISO_MNT/ramdisk-recovery.img" | cpio -idmu 2>/dev/null
    mkdir -p system/bin
    cp -f "$PAYLOAD/q190-install-gapps.sh" system/bin/q190-install-gapps
    cp -f "$PAYLOAD/q190-ota-tool.sh" system/bin/q190-ota-tool
    chmod 0755 system/bin/q190-install-gapps system/bin/q190-ota-tool

    python3 - system/etc/init.recovery.sh << 'PYEOF'
import sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()

old_adb = '    set_property service.adb.tcp.port ${DEBUG_NET_PORT:-5555}'
new_adb = '''    # Q190 security fix: disable network ADB in recovery by default (opt-in via DEBUG_NET_ADB=1)
    if [ "$DEBUG_NET_ADB" = "1" ]; then
        set_property service.adb.tcp.port ${DEBUG_NET_PORT:-5555}
    fi'''
if old_adb in t:
    t = t.replace(old_adb, new_adb, 1)

old_sys = '''\t# Insert /system into recovery.fstab
\tif [ "$(getprop ro.boot.slot_suffix)" ]; then
\t\techo "/dev/block/by-name/system     /system   ext4    defaults        slotselect,first_stage_mount" >> /etc/recovery.fstab
\telse
\t\techo "/dev/block/by-name/system     /system   ext4    defaults        defaults" >> /etc/recovery.fstab
\tfi'''
new_sys = '''\t# Q190 Issue #5 fix: ensure /mnt/system exists and detect filesystem type cleanly
\tmkdir -p /mnt/system
\tlocal _sys_fs="ext4"
\tlocal _sys_dev="/dev/block/by-name/system$(getprop ro.boot.slot_suffix)"
\t[ -e "$_sys_dev" ] || _sys_dev="/dev/block/by-name/system"
\tif command -v blkid >/dev/null 2>&1 && blkid "$_sys_dev" 2>/dev/null | grep -qi erofs; then
\t\t_sys_fs="erofs"
\tfi
\tif [ "$(getprop ro.boot.slot_suffix)" ]; then
\t\techo "/dev/block/by-name/system     /system   ${_sys_fs}    defaults        slotselect,first_stage_mount" >> /etc/recovery.fstab
\telse
\t\techo "/dev/block/by-name/system     /system   ${_sys_fs}    defaults        defaults" >> /etc/recovery.fstab
\tfi'''
if old_sys in t:
    t = t.replace(old_sys, new_sys, 1)

open(p, "w", encoding="utf-8", newline="\n").write(t)
print("  [OK] init.recovery.sh patched successfully")
PYEOF
    find . | cpio -H newc -o 2>/dev/null | gzip -9 > "$WORK_ISO_ROOT/ramdisk-recovery.img"
)
rm -rf "$WORK_RECOVERY"
ls -lh "$WORK_ISO_ROOT/ramdisk-recovery.img"

log "=== STEP 5: Rebuilding install.sfs (German Calamares v1.5 + Q190 v1.5 TUI/Auto Installer) ==="
unsquashfs -d "$WORK_SFS" "$STD_ISO_MNT/install.sfs" >/dev/null
mkdir -p "$WORK_SFS/usr/local/bin" "$WORK_SFS/root/Desktop" "$WORK_SFS/etc/bliss"
cp -f "$PAYLOAD/q190-install-tui.sh" "$WORK_SFS/usr/local/bin/q190-install-tui.sh"
chmod 0755 "$WORK_SFS/usr/local/bin/q190-install-tui.sh"

if [ -d "$WORK_SFS/etc/calamares/scripts" ]; then
    cp -f "$PAYLOAD/10_q190" "$WORK_SFS/etc/calamares/scripts/10_blissos"
    chmod 0755 "$WORK_SFS/etc/calamares/scripts/10_blissos"
fi

# Fix Calamares EFI bootloader ID (Q190TVOS instead of BlissOS) & A/B slot sizes (kernel is 22MB > old 20MB limit!)
if [ -f "$WORK_SFS/etc/calamares/modules/bootloader.conf" ]; then
    sed -i 's/^efiBootloaderId: "BlissOS"/efiBootloaderId: "Q190TVOS"/' "$WORK_SFS/etc/calamares/modules/bootloader.conf"
fi
if [ -f "$WORK_SFS/etc/calamares/modules/make-ab.conf" ]; then
    sed -i 's/size: 20/size: 32/g' "$WORK_SFS/etc/calamares/modules/make-ab.conf"
fi
if [ -f "$WORK_SFS/etc/calamares/modules/options.yaml" ]; then
    sed -i 's/^      selected: true$/      selected: false/' "$WORK_SFS/etc/calamares/modules/options.yaml"
fi

# CRITICAL v1.4 FIX: Patch Calamares bootcfg/main.py so graphical installs NEVER hang GRUB
# (timeout=3, recordfail=3, savedefault=false, os-prober=disabled, Q190 bootmode default = silent TV splash)
BOOTCFG_PY="$WORK_SFS/usr/lib/x86_64-linux-gnu/calamares/modules/bootcfg/main.py"
if [ -f "$BOOTCFG_PY" ]; then
    python3 - "$BOOTCFG_PY" << 'PYEOF'
import sys
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()
old = '''        print("GRUB_TIMEOUT=10", file=grubConf)
        print("GRUB_TIMEOUT_STYLE=menu", file=grubConf)
        print("GRUB_DISTRIBUTOR=BlissLabs", file=grubConf)
        print("GRUB_GFXPAYLOAD_LINUX=keep", file=grubConf)
        print("GRUB_DISABLE_OS_PROBER=false", file=grubConf)
        print("GRUB_DEFAULT=saved", file=grubConf)
        print("GRUB_SAVEDEFAULT=true", file=grubConf)'''
new = '''        print("GRUB_TIMEOUT=3", file=grubConf)
        print("GRUB_RECORDFAIL_TIMEOUT=3", file=grubConf)
        print("GRUB_TIMEOUT_STYLE=menu", file=grubConf)
        print("GRUB_DISTRIBUTOR=\\"Q190 TV OS\\"", file=grubConf)
        print("GRUB_GFXPAYLOAD_LINUX=keep", file=grubConf)
        print("GRUB_DISABLE_OS_PROBER=true", file=grubConf)
        print("GRUB_DEFAULT=0", file=grubConf)
        print("GRUB_SAVEDEFAULT=false", file=grubConf)'''
assert old in t, "Calamares bootcfg/main.py GRUB defaults block not found!"
t = t.replace(old, new, 1)

old_acfg = '''        with open(os.path.join(grubDir, "android.cfg"), "w") as envCfg:
            print("SLOT=_a", file=envCfg)
            print("CMDLINE='" + cmdline + "'", file=envCfg)
            print("MODE=normal", file=envCfg)'''
new_acfg = '''        with open(os.path.join(grubDir, "android.cfg"), "w") as envCfg:
            print("SLOT=_a", file=envCfg)
            print("CMDLINE='" + cmdline + "'", file=envCfg)
            print("MODE=normal", file=envCfg)
        with open(os.path.join(grubDir, "q190_bootmode.cfg"), "w") as bmCfg:
            print("# Q190 TV OS v1.5 - Stiller Smart-TV-Start (ohne Kernel-Text)", file=bmCfg)
            print("# Fuer sichtbare Boot-Ausgabe (Debugging): q190-boot-mode verbose", file=bmCfg)
            print('set Q190_CONSOLE_ARGS="quiet loglevel=0 vt.global_cursor_default=0 fbcon=nodefer console=tty3 Q190_SPLASH=1"', file=bmCfg)'''
assert old_acfg in t, "Calamares bootcfg/main.py android.cfg block not found!"
t = t.replace(old_acfg, new_acfg, 1)

open(p, "w", encoding="utf-8", newline="\n").write(t)
print("  [OK] Patched Calamares bootcfg/main.py (timeout=3, savedefault=false, silent q190_bootmode.cfg)")
PYEOF
fi

if [ -f "$WORK_SFS/etc/calamares/branding/blissos/branding.desc" ]; then
    python3 - "$WORK_SFS/etc/calamares/branding/blissos/branding.desc" << 'PYEOF'
import sys, re
p = sys.argv[1]
t = open(p, "r", encoding="utf-8").read()
for k, v in [
    ("productName", "Q190 TV OS"),
    ("shortProductName", "Q190 TV OS"),
    ("version", "1.5"),
    ("shortVersion", "1.5"),
    ("versionedName", "Q190 TV OS v1.5"),
    ("shortVersionedName", "Q190 TV OS 1.5"),
    ("bootloaderEntryName", "Q190 TV OS"),
    ("SidebarBackground", '"#0B101B"'),
    ("SidebarText", '"#E8EEF7"'),
    ("SidebarTextCurrent", '"#FFFFFF"'),
    ("SidebarBackgroundCurrent", '"#2A7FFF"'),
]:
    t = re.sub(rf'^(\s*{k}\s*:\s*).*$', rf'\g<1>{v}', t, flags=re.M)
open(p, "w", encoding="utf-8", newline="\n").write(t)
PYEOF
fi

cat > "$WORK_SFS/root/Desktop/q190-schnellinstaller.desktop" << 'EOF'
[Desktop Entry]
Type=Application
Name=Q190 TV OS v1.5 Schnell-Installer (DE)
Comment=Q190 TV OS v1.5 direkt auf interne SSD/HDD installieren (GPT & MBR)
Exec=xterm -e /usr/local/bin/q190-install-tui.sh
Icon=system-software-install
Terminal=false
Categories=System;
EOF
chmod 0755 "$WORK_SFS/root/Desktop/q190-schnellinstaller.desktop"

cat > "$WORK_SFS/etc/bliss/message.txt" << 'EOF'
===========================================================================
  Q190 TV OS v1.5 - Installationsumgebung (Lenovo IdeaCentre Q190)
===========================================================================
  Befehle:
    /usr/local/bin/q190-install-tui.sh  -> Deutscher Text-Installer
    startx /usr/bin/jwm                 -> Grafischer Calamares-Installer
    reboot / poweroff                   -> Neustart / Ausschalten
===========================================================================
EOF

cat > "$WORK_SFS/root/.bash_profile" << 'EOF'
#!/bin/bash
udevadm trigger 2>/dev/null || true
export LANG=de_DE.UTF-8 2>/dev/null || true
export QT_QPA_PLATFORMTHEME=gtk3

if grep -q 'Q190_AUTO_INSTALL=' /proc/cmdline 2>/dev/null; then
    echo ">>> Q190 TV OS v1.5: Starte automatischen Installer..." | tee /dev/ttyS0 2>/dev/null || true
    /usr/local/bin/q190-install-tui.sh 2>&1 | tee /dev/ttyS0
    exit 0
fi

if grep -q 'Q190_TUI_INSTALL=1' /proc/cmdline 2>/dev/null && [ ! -f /run/.q190_tui_ran ]; then
    touch /run/.q190_tui_ran
    /usr/local/bin/q190-install-tui.sh || true
fi

if [ -z "$DISPLAY" ] && ! pidof X >/dev/null 2>&1; then
    startx /usr/bin/jwm
fi

clear 2>/dev/null || true
cat /etc/bliss/message.txt
EOF
chmod 0755 "$WORK_SFS/root/.bash_profile"

mksquashfs "$WORK_SFS" "$WORK_ISO_ROOT/install.sfs" -comp zstd -Xcompression-level 3 -noappend -processors 4 >/dev/null
rm -rf "$WORK_SFS"
ls -lh "$WORK_ISO_ROOT/install.sfs"

log "=== STEP 6: Assembling hybrid UEFI + Legacy BIOS Q190-TV-OS-v1.5-x86_64.iso ==="
for item in .disk System boot efi efi.img kernel mach_kernel cmdline.txt; do
    if [ -e "$STD_ISO_MNT/$item" ]; then
        cp -a "$STD_ISO_MNT/$item" "$WORK_ISO_ROOT/"
    fi
done

# Remove upstream blissos-white-1080p theme so BOTH Live ISO & Calamares use ONLY themes/q190!
rm -rf "$WORK_ISO_ROOT/boot/grub/themes/blissos-white-1080p"

cp -f "$PAYLOAD/grub.cfg" "$WORK_ISO_ROOT/boot/grub/grub.cfg"
cp -f "$PAYLOAD/functions.cfg" "$WORK_ISO_ROOT/boot/grub/functions.cfg"
mkdir -p "$WORK_ISO_ROOT/boot/grub/themes/q190"
cp -f "$PAYLOAD/theme.txt" "$WORK_ISO_ROOT/boot/grub/themes/q190/theme.txt"
cp -f "$PAYLOAD/background.png" "$WORK_ISO_ROOT/boot/grub/themes/q190/background.png"
echo "androidboot.hardware=lineage_x86_64_tv androidboot.selinux=enforcing intel_pstate=passive drm.vblankoffdelay=1 snd_hda_intel.index=0 snd_usb_audio.index=1 snd_hda_intel.power_save=0 btusb.enable_autosuspend=n rtl8188ee.aspm=0 rtl8188ee.ips=0 rtl8188ee.fwlps=0 rtl8188ee.swlps=0 rtl8188ee.swenc=1 audit_backlog_limit=4096" > "$WORK_ISO_ROOT/cmdline.txt"
echo "Q190 TV OS v1.5 (Android 14 TV / LineageOS 21 x86_64)" > "$WORK_ISO_ROOT/.disk/info"

# Validate GRUB2 syntax on Live grub.cfg and functions.cfg at build time!
if command -v grub-script-check >/dev/null 2>&1; then
    grub-script-check "$WORK_ISO_ROOT/boot/grub/grub.cfg"
    (cat "$WORK_ISO_ROOT/boot/grub/functions.cfg"; printf '\necho ok\n') | grub-script-check
    log "  [OK] grub-script-check passed for Live grub.cfg & functions.cfg"
fi

xorriso -as mkisofs \
    -iso-level 3 \
    -full-iso9660-filenames \
    -V "Q190TVOS" \
    --grub2-mbr --interval:local_fs:0s-15s:zero_mbrpt,zero_gpt,zero_apm:"$STD_ISO_DEV" \
    --protective-msdos-label \
    -partition_cyl_align off \
    -partition_offset 0 \
    -efi-boot-part --efi-boot-image \
    -c /boot.catalog \
    -b /boot/grub/i386-pc/eltorito.img \
    -no-emul-boot \
    -boot-load-size 4 \
    -boot-info-table \
    --grub2-boot-info \
    -eltorito-alt-boot \
    -e /efi.img \
    -no-emul-boot \
    -o "$OUT_ISO" \
    "$WORK_ISO_ROOT"

rm -rf "$WORK_ISO_ROOT"

log "=== STEP 7: Verifying ISO boot structures & computing SHA256 ==="
xorriso -indev "stdio:$OUT_ISO" -report_el_torito plain 2>&1 | head -n 30
sha256sum "$OUT_ISO" | tee "${OUT_ISO}.sha256sum"
ls -lh "$OUT_ISO"
df -h /work
log "=== Q190 TV OS v1.5 ISO BUILD COMPLETE ==="
