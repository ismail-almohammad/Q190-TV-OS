# Developer, Customization & Build Guide

Everything a maintainer or contributor needs to read, understand, modify, and rebuild **Q190 TV OS v1.5 (Final)** from source or via the reproducible ISO repack pipeline.

---

## 1. Repository Structure

```text
Q190-TV-OS/
├── README.md                          # Project overview, specs, benchmarks & quickstart
├── LICENSE                            # License summary (Apache-2.0 / GPL-2.0)
├── .gitignore                         # Ignores build outputs, ISOs, keystores (*.jks), .gradle
├── docs/                              # Complete technical documentation
│   ├── ARCHITECTURE.md                # Boot chain, native C daemons, CleanYourTV shell, CLI tools
│   ├── KERNEL_AND_DRIVERS.md          # Every kernel option, cmdline flag, rtl8188ee 5-patch & Wi-Fi mux
│   ├── SELINUX_ENFORCING.md           # Rounds 1-11 SELinux Enforcing policy & secilc compilation
│   ├── HARDWARE_MATRIX.md             # Bare-metal Q190 support matrix & real benchmarks
│   ├── BUILD_AND_MODIFY.md            # This guide (customizing & rebuilding)
│   ├── INSTALL_GUIDE_DE.md            # German USB flashing & installation guide
│   └── CHANGELOG.md                   # Complete v1.0 -> v1.5 release history
├── bootable/aaropa/                   # Bootloader & installers (UEFI GPT + Legacy BIOS MBR)
│   ├── grub/                          # grub.cfg & functions.cfg (silent/verbose/safe/recovery)
│   ├── grub-theme/                    # 1920x1080 Obsidian Sapphire GRUB2 theme (theme.txt + background.png)
│   ├── initrd/scripts/5-recovery      # Repaired Recovery boot script (Issues #5 & #8)
│   └── installer/                     # German TUI installer (q190-install-tui.sh) + Calamares 10_q190
├── device/lenovo/q190_tv/             # Complete AOSP/LineageOS 21 Device Tree
│   ├── AndroidProducts.mk             # Product registration
│   ├── BoardConfig.mk                 # silvermont ISA, Mesa Crocus, kernel cmdline, sepolicy
│   ├── device.mk                      # Packages, copy files, 8 GB RAM / LMKD / SF properties
│   ├── lineage_q190_tv.mk             # lineage_q190_tv target definition
│   ├── init.q190.rc                   # Vendor init lifecycle & services (resmgrd, wifi_mux, bootcomplete)
│   ├── bootanimation/                 # 1280x720@30fps dark-obsidian bootanimation.zip
│   ├── configs/                       # Codec2 capabilities XML & Q190 thermald profile
│   ├── input/                         # M5 Dual-Mode Air Mouse keylayout (M5.kl) & IDC (M5.idc)
│   ├── kernel/                        # q190_defconfig.fragment & patches/0001-rtl8188ee-*.patch
│   ├── native/                        # Zero-AVX C sources (q190-resmgrd, q190-sysopt, q190-fbsplash, q190-su) + Android.bp
│   ├── permissions/                   # Privileged & default XML allowlists for CleanYourTV
│   ├── scripts/                       # All 11 Q190 system/vendor scripts (hw-detect, wifi-mux, selfheal, CLI tools)
│   └── sepolicy/vendor/               # Audited Rounds 1-11 SELinux Enforcing CIL + file_contexts + .te
├── keys/
│   └── q190-release.x509.pem          # Public RSA-4096 certificate (private .jks is NEVER committed!)
├── local_manifests/
│   └── q190_tv.xml                    # Pinned LineageOS 21 TV x86_64 upstream manifest overlay
├── packages/apps/CleanYourTV/         # Sole integrated OS TV shell (Gradle Java 17 + 346 JUnit tests)
└── scripts/
    ├── build_q190_iso_repack.sh       # Fast reproducible Linux/Alpine hybrid ISO build pipeline
    └── build_aosp_full.sh             # Full from-scratch AOSP/LineageOS 21 compile pipeline
```

---

## 2. How to Modify Key Subsystems

### 2.1 Building & Testing CleanYourTV (`packages/apps/CleanYourTV`)
Requirements: **JDK 17** + **Android SDK Platform 34 / Build-Tools 34**.
```bash
cd packages/apps/CleanYourTV
# Optional: supply your own release keystore at ../../keys/q190-release.jks (or debug-sign automatically)
export Q190_KS_PASS="your-keystore-password"
./gradlew assembleRelease testReleaseUnitTest --no-daemon
```
- Output APK: `packages/apps/CleanYourTV/app/build/outputs/apk/release/app-release.apk`
- Custom Q190 classes live in `app/src/main/java/com/gathin/tvhome/Q190*.java`.

### 2.2 Compiling Native Zero-AVX C Binaries (`device/lenovo/q190_tv/native/`)
**CRITICAL ISA RULE:** Every native binary MUST be compiled with `-march=x86-64-v2 -mno-avx -mno-avx2` and verified with `objdump`:
```bash
gcc -Wall -Wextra -O3 -flto -static -march=x86-64-v2 -mtune=ivybridge -mno-avx -mno-avx2 \
    -o q190-resmgrd device/lenovo/q190_tv/native/q190-resmgrd.c

# Mandatory Zero-AVX audit (MUST print 0!):
objdump -d q190-resmgrd | grep -cE '\b(ymm|zmm|v(mov|add|sub|mul|xor|pxor|pand|por)[a-z]*)\b'
```

### 2.3 Editing SELinux Enforcing Rules (`device/lenovo/q190_tv/sepolicy/vendor/q190_enforcing.cil`)
- Always follow least privilege — never add broad `untrusted_app` or `appdomain` write rules.
- Every rule is compiled and `neverallow`-checked automatically by Android 14's `/system/bin/secilc` during Step `1c8` of `scripts/build_q190_iso_repack.sh`.
- If you add a new binary in `/vendor/bin/hw/`, register its `_exec` context in both `vendor_file_contexts` and `build_q190_iso_repack.sh` Step `1c3`.

### 2.4 Modifying Kernel Boot Parameters or `rtl8188ee` Patches
- **Kernel cmdline:** Keep all 4 definitions synchronized:
  1. `device/lenovo/q190_tv/BoardConfig.mk` (`BOARD_KERNEL_CMDLINE`)
  2. `bootable/aaropa/grub/grub.cfg` (`Q190_HW_CORE`)
  3. `bootable/aaropa/installer/10_q190` (installed disk GRUB generator)
  4. `scripts/build_q190_iso_repack.sh` (`cmdline.txt`)
- **`rtl8188ee` kernel driver:** For full kernel builds, apply `device/lenovo/q190_tv/kernel/patches/0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch` to `kernel/x86/zenith`. For repack builds against LineageOS `20260331`, Step `1c4c` applies and SHA-256-verifies the identical 21-byte patch automatically.

### 2.5 Modifying the Dual-WiFi Auto-Switcher (`q190-wifi-mux.sh`)
- Script location: `device/lenovo/q190_tv/scripts/q190-wifi-mux.sh`
- Validates syntax at build time (`sh -n`) and runs under `u:r:init:s0` (`service q190_wifi_mux` in `init.q190.rc`).
- Logs runtime switch events to `/data/misc/q190/wifi-mux.log` (auto-rotated at 250 lines) and `logcat -s Q190-WIFI-MUX`.

---

## 3. Rebuilding the Final Hybrid ISO

### Option A: Fast Reproducible ISO Repack Pipeline (`scripts/build_q190_iso_repack.sh`, ~4 minutes)
Runs on any Linux host or Alpine Linux VM (`e2fsprogs`, `erofs-utils`, `xorriso`, `squashfs-tools`, `cpio`, `python3`, `grub`, `intel-ucode`, `attr`, `unzip`):
1. Mount upstream `lineage-21.0-20260331-UNOFFICIAL-x86_64_tv-signed.iso` at `/mnt/std_iso` (and expose raw device as `/dev/vdb` for MBR boot sector copy) and extract `system.efs` -> `/work/std_efs/system.img`.
2. Stage all payload files (CleanYourTV APK, 4 Zero-AVX native binaries, scripts, configs, CIL policy, GRUB assets) in `/work/q190_payload/`.
3. Choose Google Play Store mode:
   - **Open-Source Only (no proprietary Google APKs):**
     ```bash
     INCLUDE_GAPPS=0 bash scripts/build_q190_iso_repack.sh
     ```
   - **Personal End-User Build with Celeron-safe Play Store (`x86_64` GMS + `armeabi-v7a` Tubesky):**
     Provide `/work/MindTheGapps-14.0.0-x86_64-ATV-full-20250624_164100.zip` and `/work/ps34_x86_64/` (containing Google production-signed `x86_64` `PrebuiltGmsCore.apk`, `GoogleServicesFramework.apk`, `GoogleOneTimeInitializer.apk`, and `armeabi-v7a` `Tubesky.apk`), then run:
     ```bash
     INCLUDE_GAPPS=1 bash scripts/build_q190_iso_repack.sh
     ```
4. Output: `/work/Q190-TV-OS-v1.5-x86_64.iso` + `.sha256sum` (verified by `grub-script-check`, `secilc`, `e2fsck`, and `xorriso -report_el_torito`).

### Option B: Full From-Scratch AOSP / LineageOS 21 Build (`scripts/build_aosp_full.sh`)
Requires Ubuntu 22.04/24.04 x86_64, `>= 350 GB` free ext4 storage, and `>= 32 GB` RAM:
```bash
bash scripts/build_aosp_full.sh /path/to/aosp-tree
```
This initializes the pinned `lineage-21.0` manifest, installs `device/lenovo/q190_tv`, `packages/apps/CleanYourTV`, `bootable/aaropa`, applies `0001-rtl8188ee-*.patch` to `kernel/x86/zenith`, runs `lunch lineage_q190_tv-user && m iso_img`, and generates the signed ISO + SHA-256 checksum.

---

## 4. Mandatory QA Verification Checklist

Before tagging any custom build, verify on QEMU with the **exact Celeron 1017U ISA** (`-cpu IvyBridge,-avx,-avx2,-aes,-rdrand`):
1. `getenforce` returns **`Enforcing`** with **0 unexpected SELinux AVCs** (`dmesg | grep avc`).
2. `getprop ro.q190.version` returns **`Q190 TV OS v1.5`**.
3. `getprop init.svc.q190_resmgrd` and `getprop init.svc.q190_wifi_mux` both return **`running`**.
4. `sha256sum /system/lib/modules/*/kernel/drivers/net/wireless/realtek/rtlwifi/rtl8188ee/rtl8188ee.ko` equals `6e8ad4df8f1bfb7df8f3f2bf8ad85bf06114b61589f7ddf381dfa050857ff478`.
5. `cmd package resolve-activity -a android.intent.action.MAIN -c android.intent.category.HOME` resolves exclusively to **`com.gathin.tvhome/.MainActivity`**.
6. `ls /data/tombstones` is empty (`0` crashes, `0` `SIGILL` from GMS/Play Store/`libhoudini`).
