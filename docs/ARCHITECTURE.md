# System Architecture & Custom Components

Q190 TV OS v1.5 (Final) is an opinionated, bare-metal-hardened Android 14 TV distribution built on **LineageOS 21.0 TV (`x86_64`)** and **Linux 6.18.18-zenith+**, purpose-engineered for the **Lenovo IdeaCentre Q190** (8 GB DDR3, Intel Sandy Bridge / Ivy Bridge, 17 W slim desktop chassis).

---

## 1. End-to-End Boot & Runtime Architecture

```mermaid
flowchart TD
    A["UEFI (GPT) / Legacy BIOS (MBR)<br/>GRUB2 Q190 Obsidian Theme · 3s Auto-Boot"] --> B["Linux 6.18.18-zenith+<br/>Early Trimmed Intel Microcode CPIO (0x206a7 / 0x306a9)"]
    B --> C["Custom Initrd (100ms ROOTWAIT)<br/>q190-fbsplash (/dev/fb0) + Explicit erofs/ext4 Mounts"]
    C --> D["EROFS system.efs (LZ4)<br/>SELinux Enforcing Policy v30 (Rounds 1-11 via secilc)"]
    D --> E["early-init & post-fs<br/>LIBVA_DRIVER_NAME=crocus · q190-hw-detect.sh early<br/>q190-sysopt (<5ms CPUID/PCI) · q190-wifi-mux --once"]
    E --> F["post-fs-data<br/>q190-selfheal.sh early (3-boot Safe-Graphics Watchdog)<br/>init.zram.q190.sh (2 GB LZ4 ZRAM + MGLRU)"]
    F --> G["Android Framework + Graphics/Media<br/>Mesa Crocus + i915 VA-API · HWC/Codec2 in top-app<br/>Native x86_64 GMS + armeabi-v7a Play Store (0 SIGILL)"]
    G --> H["boot_completed=1 (Non-Blocking Daemons)"]
    H --> I["q190-resmgrd<br/>Kernel CPU/GPU/RAM/Cgroup-v2 Freezer + Video Boost"]
    H --> J["q190-wifi-mux<br/>External USB Wi-Fi Priority + Internal RTL8188EE Fallback"]
    H --> K["CleanYourTV v3.8-q190-v1.5<br/>Sole Privileged OS TV Shell (Catapult Removed)"]
```

---

## 2. Custom Native C Binaries (`device/lenovo/q190_tv/native/`)

All four native C binaries are statically compiled with **`-march=x86-64-v2 -mno-avx -mno-avx2`** and audited via `objdump -d` to guarantee **`avx_ops = 0`** across every Q190 Celeron, Pentium, and Core i3 SKU:

| Binary | Install Path | Size | Role |
|---|---|---|---|
| **`q190-fbsplash`** | `initrd:/sbin/q190-fbsplash` | `58.5 KB` | Zero-dependency direct `/dev/fb0` mmap graphical boot splash (32/24/16 bpp, UEFI `efifb` + BIOS `vesafb`) with live progress stages and graphical fatal error screen. |
| **`q190-sysopt`** | `/vendor/bin/q190-sysopt` | `54.5 KB` | Sub-5 ms runtime CPUID/PCI/storage profiler (`--probe`, `--tune-early`, `--tune-cpusets`, `--bind-mount`, `--report`). Never executes AVX instructions; binds empty BT XML cleanly when no HCI dongle is attached. |
| **`q190-resmgrd`** | `/vendor/bin/q190-resmgrd` | `95.4 KB` | Persistent bare-metal kernel resource manager daemon (`< 4 MB` RSS). Orchestrates CPUFreq, Intel i915 GPU frequency floor, MGLRU, Linux PSI (`/proc/pressure/*`), `VIDEO_BOOST`, automatic App-Leave restriction (`process_madvise(MADV_PAGEOUT)` + Cgroup v2 freezer), 84 °C / 76 °C thermal hysteresis, USB HID zero-autosuspend, and live USB BT hotplug. |
| **`q190-su`** | `/system/xbin/su` (`4750`) | `50.9 KB` | Opt-in SELinux-Enforcing `su` binary gated on `persist.sys.root_access` (default `0` = locked). Preserves Android 14 APEX ICU variables (`ANDROID_I18N_ROOT`, `ANDROID_TZDATA_ROOT`, `ANDROID_ART_ROOT`) after `clearenv()` so tools like `sqlite3` work without linker/ICU errors. |

---

## 3. Integrated OS Home Shell (`packages/apps/CleanYourTV/`)

Q190 TV OS removes the upstream `Catapult` launcher and `LineageSetupWizard`, integrating a stripped, ultra-lightweight fork of **CleanYourTV (`com.gathin.tvhome`, `v3.8-q190-v1.5`, `versionCode 21`, `346/346` JUnit tests passing)** directly as `/system/system_ext/priv-app/CleanYourTV/CleanYourTV.apk`:

- **True OS Shell Integration:** Removed `CATEGORY_LEANBACK_LAUNCHER` (never duplicates itself in the app drawer), disabled 6 third-party launcher workaround services (`HomeKeyService`, `InputKeyService`, `GuardRevival`, `GuardConfig`, `ProbeActivity`, `HomeSettingsActivity`), pinned with `ro.HOME_APP_ADJ=1`, and AOT-compiled natively (`cmd package compile -m speed com.gathin.tvhome`).
- **Gen6/Gen7 Low-Overhead Defaults:** `glow_snap=true` (eliminates ~40 full-screen repaints per key press), `advanced_effects=false`, `focus_overshoot=false`, `module_cards=false` (~2 MB Java Heap).
- **Custom Q190 OS Modules (`Q190*.java`):**
  - `Q190SystemInfoActivity.java`: Live hardware dashboard displaying CPU profile, Intel microcode, Intel i915/VA-API, RAM/ZRAM, active Wi-Fi driver (live `USB external` vs `internal` status from `vendor.q190.wifi.driver`), `q190-resmgrd` mode, SELinux status, and thermals.
  - `Q190AccountTypePickerActivity.java`: Bridges Android TV Settings `CHOOSE_ACCOUNT_TYPE` cleanly to native `x86_64` Google Play Services sign-in.
  - `Q190AirMouseCompat.java`: Adds hover-to-focus, right-click -> Back, and ESC -> Back for the M5 Dual-Mode Air Mouse.
  - **Quick Settings & Open-Apps Manager:** 4 built-in Obsidian/Midnight/Aurora/Cinema themes, live `q190-resmgrd` profile selector (`Auto` / `Kino & Video` / `Max. Leistung` / `Leise / Eco`), and instant background app termination (`FORCE_STOP_PACKAGES` / `REMOVE_TASKS`).

---

## 4. Init Lifecycle & System Scripts (`device/lenovo/q190_tv/`)

### Boot Execution Order (`init.q190.rc`)

1. **`on early-init`:** Exports `LIBVA_DRIVERS_PATH=/vendor/lib64` and `LIBVA_DRIVER_NAME=crocus` *before* `class hal` starts `c2-ffmpeg-service`.
2. **`on post-fs`:** Executes `/vendor/bin/q190-hw-detect.sh early` (sub-5 ms `q190-sysopt`, temporary boot CPU performance boost, Bluetooth no-HCI mask mount, early `q190-wifi-mux.sh --once`).
3. **`on post-fs-data`:** Fixes upstream `0660 -> 0770` permissions on `/data/vendor/thermal-daemon` and launches `q190-selfheal.sh early` asynchronously (`exec_background`).
4. **`on property:sys.boot_completed=1`:** Starts three non-blocking services in parallel:
   - `q190_resmgrd` — persistent kernel resource manager daemon.
   - `q190_bootcomplete` — oneshot hardware/WLAN/audio/self-heal finalizer (hands CPU governor back to `schedutil`, tunes audio ELD, verifies system health, and resets `unhealthy_boot_count=0`).
   - `q190_wifi_mux` — persistent Dual-WiFi hotplug & power-save guard daemon.

### Administration CLI Tools (`/system/bin/` & `/vendor/bin/`)

| Command | Location | Purpose |
|---|---|---|
| `q190-boot-mode status\|silent\|verbose` | `/system/bin/q190-boot-mode` | Switches installed GRUB default between Silent TV Splash (`Q190_SPLASH=1`) and Verbose Debug Console (`Q190_SPLASH=0`). |
| `q190-root-ctl status\|enable --confirm\|disable\|adb-net-on\|adb-net-off` | `/system/bin/q190-root-ctl` | Opt-in control of LineageOS Rooted Debugging (`adb_root` + `/system/xbin/su`) and persistent Network ADB while keeping SELinux Enforcing. |
| `q190-play-cert status\|id\|checkin\|reset` | `/system/bin/q190-play-cert` | Strictly read-only `sqlite3` reader for the Google Services Framework (GSF) Android-ID for official registration at `google.com/android/uncertified/`. |
| `q190-ota-tool status\|verify\|rollback\|safe-graphics-on\|off` | `/system/bin/q190-ota-tool` | Fail-closed RSA-4096/X.509 signature verifier (`/system/etc/security/q190-release.x509.pem`), A/B `bootctl` rollback, and Safe-Graphics toggle. |
| `q190-audio-setup.sh auto\|hdmi\|spdif\|analog` | `/vendor/bin/q190-audio-setup.sh` | Inspects ALSA ELD (`/proc/asound/card0/eld#*`), unmutes all `IEC958` indices, and switches output paths cleanly. |
| `q190-resmgr-ctl.sh` | `/vendor/bin/q190-resmgr-ctl.sh` | Helper invoked by `q190-resmgrd` for Android `am`/`appops`/`device_config` freezer & profile control. |
| `q190-wifi-mux.sh [--once]` | `/vendor/bin/q190-wifi-mux.sh` | Dual-WiFi external USB priority + internal RTL8188EE fallback + periodic `power_save=off` guard. |
| `q190-selfheal.sh early\|bootcomplete` | `/vendor/bin/q190-selfheal.sh` | Bounded service healer (max 3 retries) + 3-boot graphics-only Safe-Graphics fallback watchdog. |

---

## 5. Input, Audio & Media Stack

- **M5 Dual-Mode 2.4G + BT 5.2 Air Mouse (`device/lenovo/q190_tv/input/`):** Dedicated `M5.kl` and `M5.idc` deployed across `Vendor_620a_Product_0407` (`XING WEI 2.4G USB`), `BT-REMOTE`, `Air_Mouse`, and generic aliases + HID Consumer Control additions in `Generic.kl` (`0x0c0030` POWER, `0x0c0040` MENU, `0x0c0041` DPAD_CENTER, `0x0c0223` HOME, `0x0c0224` BACK).
- **Truthful Codec2 Media Capabilities (`configs/media_codecs_ffmpeg_c2_q190.xml`):**
  - **Hardware VA-API (`crocus_drv_video.so` + symlink `i965_drv_video.so`):** H.264/AVC (`1080p60`), MPEG-2 (`1080p60`), VC-1/WMV3 (`1080p60`).
  - **Crash-Free Software Decode (FFmpeg Codec2):** Accepts up to `3840x2160` for H.264/VP9/HEVC (no `CodecException` on 4K files) while advertising honest Q190 performance points (`1080p60` H.264, `1080p30`/`720p60` VP9/HEVC, `720p30` AV1) so streaming apps select smooth profiles automatically.

---

## 6. Hybrid Installer & Bootloader (`bootable/aaropa/`)

- **Dual UEFI (64-bit GPT) + Legacy BIOS (MBR) Hybrid ISO:** Assembled via `xorriso` with GRUB2 protective MBR + El-Torito BIOS (`eltorito.img`) + UEFI (`/efi.img`), syntax-checked at build time with `grub-script-check`.
- **Two Installers Included:**
  1. **German Fast TUI Installer (`installer/q190-install-tui.sh`):** Supports both **GPT (UEFI + Hybrid BIOS)** and **MBR (Legacy BIOS)** with graphical GRUB2 (`vbe`/`vga`/`efi_gop` + `unicode.pf2` + Q190 Obsidian theme) and 3-second non-hanging auto-boot.
  2. **Graphical Calamares Installer (`10_q190` + patched `bootcfg/main.py`):** Patched `GRUB_TIMEOUT=3`, `GRUB_RECORDFAIL_TIMEOUT=3`, `GRUB_DEFAULT=0`, `GRUB_SAVEDEFAULT=false`, `GRUB_DISABLE_OS_PROBER=true`, `efiBootloaderId: "Q190TVOS"`, 32 MB A/B kernel slots, and default silent `q190_bootmode.cfg`.
