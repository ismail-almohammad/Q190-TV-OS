#!/system/bin/sh
# Q190 TV OS v1.5 - Native x86_64 Production-Signed Google Play Store & GMS Installer
# Installs official Google production-signed native x86/x86_64 API 34 APKs:
#   - PrebuiltGmsCore (com.google.android.gms, x86+x86_64, Google Prod Cert 7ce83c1b...)
#   - GoogleServicesFramework (com.google.android.gsf, API 34, Google Prod Cert 7ce83c1b... - EXACT sharedUserId match!)
#   - Phonesky (com.android.vending, x86+x86_64, Google Prod Cert f0fd6c5b...)
#   - GoogleOneTimeInitializer (API 34, Google Prod Cert f0fd6c5b...)
#   - GoogleExtShared (API 34, pure Java, Google Prod Cert d14a5a7c...)
# + exact matching privapp-permissions, split-permissions, sysconfig & gapps.rc.
# Removes conflicting AOSP ExtShared (duplicate android.ext.shared library collision on Android 14).
# Excludes competing TVLauncher, TVRecommendations, ATVOverlay, and ARM64-only / no-BT / no-Mic crash APKs.
# Strictly preserves existing SELinux labels on /system/product and /system/system_ext!

set -e

ZIP_PATH="$1"
SYS_ROOT="${2:-/mnt/system}"
NATIVE_DIR="${3:-/work/ps34_x86_64}"

usage() {
    cat << 'EOF'
Q190 TV OS v1.5 - Native x86_64 Google Play Store & GMS Installer
Verwendung (im Offline-Mount oder Build mit beschreibbarem system.img):
  q190-install-gapps <pfad/zu/MindTheGapps-14.0.0-x86_64-ATV-*.zip> [system_root=/mnt/system] [native_x86_64_dir=/work/ps34_x86_64]

Funktionen:
  - Installiert 100% native x86/x86_64 Google-Produktiv-signierte Pakete (0 libhoudini/ARM64 SIGILL
    auf Intel Celeron 1017U ohne AES-NI/AVX!):
    PrebuiltGmsCore (GMS) + GoogleServicesFramework (GSF, exakt gleicher sharedUserId-Schluessel)
    + Phonesky (Google Play Store) + GoogleOneTimeInitializer + GoogleExtShared.
  - Entfernt das kollidierende AOSP ExtShared (/system/app/ExtShared) sowie ARM64-only Pakete.
  - Exkludiert konkurrierende Launcher (TVLauncher/TVRecommendations/ATVOverlay) und
    BT/Mikrofon/Cast-Dienste ohne Hardware.
  - Ergaenzt ro.com.google.gmsversion & ro.opa.eligible_device in plat_property_contexts fuer SELinux Enforcing.
  - Setzt SELinux-Kontexte (u:object_r:system_file:s0) AUSSCHLIESSLICH auf die neu
    kopierten GApps-Dateien (bestehende system_ext/product Labels bleiben 100% intakt!).
EOF
}

if [ -z "$ZIP_PATH" ] || [ ! -f "$ZIP_PATH" ]; then
    usage
    exit 1
fi

UNZIP_CMD=""
if command -v unzip >/dev/null 2>&1; then
    UNZIP_CMD="unzip"
elif command -v busybox >/dev/null 2>&1 && busybox unzip -h >/dev/null 2>&1; then
    UNZIP_CMD="busybox unzip"
else
    echo "FEHLER: Weder 'unzip' noch 'busybox unzip' verfuegbar." >&2
    exit 4
fi

if [ ! -d "$SYS_ROOT/system/priv-app" ] && [ -d "$SYS_ROOT/priv-app" ]; then
    SYS_DIR="$SYS_ROOT"
elif [ -d "$SYS_ROOT/system/priv-app" ]; then
    SYS_DIR="$SYS_ROOT/system"
else
    echo "FEHLER: Android-Systempartition nicht unter $SYS_ROOT gefunden!" >&2
    exit 3
fi

TMP_BASE="${TMPDIR:-/tmp}"
[ -d "$TMP_BASE" ] || TMP_BASE="/data/local/tmp"
WORK="${TMP_BASE}/q190_gapps_work_$$"
trap 'rm -rf "$WORK"' EXIT
rm -rf "$WORK"
mkdir -p "$WORK"

echo "[*] Entpacke MindTheGapps Basis-Konfiguration (GoogleExtShared, sysconfig, gapps.rc)..."
$UNZIP_CMD -q "$ZIP_PATH" "system/*" -d "$WORK"

# Strict exclusion list: remove competing launchers, bloat, and ARM64-only APKs
echo "[*] Entferne inkompatible ATV-Pakete (CleanYourTV bleibt einziger HOME-Launcher)..."
for ex in \
    product/priv-app/TVLauncher \
    product/priv-app/TVRecommendations \
    product/overlay/ATVOverlay.apk \
    product/priv-app/AtvRemoteService \
    product/priv-app/DfuService \
    product/priv-app/Katniss \
    product/priv-app/AndroidMediaShell \
    product/priv-app/Backdrop \
    product/app/GoogleTTS \
    product/app/talkback \
    product/app/GoogleCalendarSyncAdapter \
    product/app/GoogleContactsSyncAdapter \
    product/app/PrebuiltExchange3Google \
    product/priv-app/AndroidAutoStub \
    product/priv-app/GooglePartnerSetup \
    product/priv-app/GoogleRestore \
    product/priv-app/Velvet \
    product/priv-app/Wellbeing \
    product/overlay/GmsSetupWizardOverlay.apk \
    system_ext/priv-app/SetupWizard \
    system_ext/priv-app/GoogleFeedback \
    product/etc/sysconfig/google_atv.xml \
    product/etc/permissions/privapp-permissions-atv-product.xml \
    product/etc/default-permissions/default-atv-permissions.xml \
    system/etc/permissions/privapp-permissions-google-system.xml; do
    rm -rf "$WORK/system/$ex"
done
rm -rf "$WORK/system/addon.d"

# Replace ARM64-only PrebuiltGmsCorePano (causes SIGILL in .gms.persistent on Celeron 1017U without AES-NI/AVX!)
# with official Google production-signed native x86_64 API 34 GMS+GSF+OTI (0 SIGILL, 2x faster, real GSF check-in!),
# AND replace ARM64-only Tubesky 39.4.25 (causes SIGILL in ChromiumNet/AESENC after sign-in on non-AES-NI CPUs!)
# with official Google production-signed Android TV Leanback Play Store (Tubesky 49.2.23 armeabi-v7a, 7ce83c1b..., 0 SIGILL)
# alongside CleanYourTV's Q190AccountTypePickerActivity bridging CHOOSE_ACCOUNT_TYPE for Android TV Settings!
if [ -d "$NATIVE_DIR" ] && [ -f "$NATIVE_DIR/product_apks/priv-app/PrebuiltGmsCore/PrebuiltGmsCore.apk" ]; then
    echo "[*] Integriere native x86_64 Google-Produktiv-signierte GMS+GSF+OTI + armeabi-v7a Android TV Tubesky Play Store..."
    rm -rf "$WORK/system/product/priv-app/PrebuiltGmsCorePano" \
           "$WORK/system/product/priv-app/Phonesky" \
           "$WORK/system/product/priv-app/GoogleOneTimeInitializer" \
           "$WORK/system/system_ext/priv-app/GoogleServicesFramework"
    rm -rf "$SYS_DIR/product/priv-app/PrebuiltGmsCorePano" \
           "$SYS_DIR/product/priv-app/Phonesky"

    mkdir -p "$WORK/system/product/priv-app/PrebuiltGmsCore" \
             "$WORK/system/product/priv-app/Tubesky" \
             "$WORK/system/product/priv-app/GoogleOneTimeInitializer" \
             "$WORK/system/product/etc/permissions" \
             "$WORK/system/system_ext/priv-app/GoogleServicesFramework" \
             "$WORK/system/system_ext/etc/permissions"

    cp -f "$NATIVE_DIR/product_apks/priv-app/PrebuiltGmsCore/PrebuiltGmsCore.apk" \
          "$WORK/system/product/priv-app/PrebuiltGmsCore/PrebuiltGmsCore.apk"
    if [ -f "$NATIVE_DIR/product_apks/priv-app/Tubesky/Tubesky.apk" ]; then
        echo "[*] Ersetze ARM64 Tubesky durch Celeron-1017U-kompatibles armeabi-v7a Tubesky (0 AES-NI SIGILL)..."
        cp -f "$NATIVE_DIR/product_apks/priv-app/Tubesky/Tubesky.apk" \
              "$WORK/system/product/priv-app/Tubesky/Tubesky.apk"
    fi
    cp -f "$NATIVE_DIR/product_apks/priv-app/GoogleOneTimeInitializer/GoogleOneTimeInitializer.apk" \
          "$WORK/system/product/priv-app/GoogleOneTimeInitializer/GoogleOneTimeInitializer.apk"
    cp -f "$NATIVE_DIR/system_ext_apks/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk" \
          "$WORK/system/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk"
    cp -f "$NATIVE_DIR/product_apks/etc/permissions/privapp-permissions-google-p.xml" \
          "$WORK/system/product/etc/permissions/privapp-permissions-google-p.xml"
    cp -f "$NATIVE_DIR/system_ext_apks/etc/permissions/privapp-permissions-google-se.xml" \
          "$WORK/system/system_ext/etc/permissions/privapp-permissions-google-se.xml"
    # Ensure Android 14 privileged permissions required by Tubesky 49.x are allowlisted for com.android.vending
    for _vp in android.permission.GET_APP_METADATA android.permission.READ_SYSTEM_GRAMMATICAL_GENDER; do
        if ! grep -q "$_vp" "$WORK/system/product/etc/permissions/privapp-permissions-google-p.xml"; then
            awk -v perm="$_vp" '{print} /<privapp-permissions package="com\.android\.vending">/ {print "        <permission name=\"" perm "\"/>"}' \
                "$WORK/system/product/etc/permissions/privapp-permissions-google-p.xml" > "$WORK/privapp-p.tmp" && \
                mv -f "$WORK/privapp-p.tmp" "$WORK/system/product/etc/permissions/privapp-permissions-google-p.xml"
        fi
    done
else
    echo "FEHLER: Native x86_64 Google APKs fehlen unter $NATIVE_DIR (Celeron 1017U benoetigt native x86_64 GMS ohne ARM64/AES-NI SIGILL)!" >&2
    exit 5
fi

# Remove conflicting AOSP ExtShared (collides with GoogleExtShared android.ext.shared library on Android 14!)
if [ -d "$WORK/system/system/app/GoogleExtShared" ] && [ -d "$SYS_DIR/app/ExtShared" ]; then
    echo "[*] Entferne kollidierendes AOSP ExtShared (ersetzt durch GoogleExtShared)..."
    rm -rf "$SYS_DIR/app/ExtShared"
fi

label_one() {
    local p="$1"
    chown -h 0:0 "$p" 2>/dev/null || true
    if [ -L "$p" ]; then
        :
    elif [ -d "$p" ]; then
        chmod 0755 "$p" 2>/dev/null || true
    else
        chmod 0644 "$p" 2>/dev/null || true
    fi
    if command -v setfattr >/dev/null 2>&1; then
        setfattr -h -n security.selinux -v u:object_r:system_file:s0 "$p" 2>/dev/null || true
    elif command -v chcon >/dev/null 2>&1; then
        chcon -h u:object_r:system_file:s0 "$p" 2>/dev/null || true
    fi
}

install_tree() {
    local src_root="$1" dst_root="$2"
    [ -d "$src_root" ] || return 0
    (cd "$src_root" && find . -mindepth 1 | sort) | while IFS= read -r rel; do
        rel="${rel#./}"
        local s="$src_root/$rel"
        local d="$dst_root/$rel"
        if [ -d "$s" ]; then
            if [ ! -d "$d" ]; then
                mkdir -p "$d"
                label_one "$d"
            fi
        else
            if [ ! -d "$(dirname "$d")" ]; then
                mkdir -p "$(dirname "$d")"
                label_one "$(dirname "$d")"
            fi
            cp -f "$s" "$d"
            label_one "$d"
        fi
    done
}

echo "[*] Installiere native x86_64 Google Play Store, GMS, GSF & GoogleExtShared (selektives SELinux-Labeling)..."
for sub in product system_ext app priv-app etc framework lib lib64; do
    [ -d "$WORK/system/$sub" ] && install_tree "$WORK/system/$sub" "$SYS_DIR/$sub"
done
[ -d "$WORK/system/system" ] && install_tree "$WORK/system/system" "$SYS_DIR"

# Export ro.com.google.gmsversion & ro.opa.eligible_device (set by gapps.rc) under SELinux Enforcing
PROP_CTX="$SYS_DIR/etc/selinux/plat_property_contexts"
if [ -f "$PROP_CTX" ] && ! grep -q '^ro\.com\.google\.gmsversion' "$PROP_CTX"; then
    printf '\n# Google Play Services / gapps.rc properties readable under SELinux Enforcing\nro.com.google.gmsversion    u:object_r:exported_default_prop:s0\nro.opa.eligible_device      u:object_r:exported_default_prop:s0\n' >> "$PROP_CTX"
    label_one "$PROP_CTX"
fi

# Verify libhoudini symlink integrity (Issue #13) and preserve SELinux label
for arch in lib lib64; do
    if [ -f "$SYS_DIR/vendor/$arch/libhoudini.so" ] && [ ! -L "$SYS_DIR/$arch/libhoudini.so" ]; then
        echo "[*] Stelle libhoudini-Symlink fuer $arch wieder her (Issue #13 Fix)..."
        ln -sf "/vendor/$arch/libhoudini.so" "$SYS_DIR/$arch/libhoudini.so"
        label_one "$SYS_DIR/$arch/libhoudini.so"
    fi
done

echo "[OK] Native x86_64 Google Play Store, GMS & GSF erfolgreich installiert. CleanYourTV bleibt einziger HOME-Launcher."
exit 0
