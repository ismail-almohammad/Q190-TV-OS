# Kernel, Drivers, Patches & Boot Options Reference

This document provides the complete technical specification of **every kernel modification, kernel configuration option, boot command-line parameter, driver binary/source patch, firmware adjustment, and runtime sysctl/sysfs tuning** applied in **Q190 TV OS v1.5 (Final)**.

---

## 1. Base Kernel & ISA Target

| Property | Value |
|---|---|
| **Base Kernel** | `Linux 6.18.18-zenith+` (`android-generic/kernel-zenith`, LineageOS-TV-x86 `20260331`) |
| **Target Architecture** | `x86_64-v2` (`SSE4.2`, `POPCNT`, `SSSE3`, `SSE4.1`) — **zero AVX / AVX2 / AES-NI requirements** |
| **Supported Q190 CPUs** | Intel Celeron 887 / 1007U / 1017U, Pentium 2117U / 2127U (no AVX1, no AVX2, no AES-NI), Core i3-2365M / i3-3217U (no AVX2) |
| **Module Signing / Modversions** | `# CONFIG_MODULE_SIG is not set`, `# CONFIG_MODVERSIONS is not set` |
| **Mandatory Security** | `CONFIG_SECURITY_SELINUX=y`, `CONFIG_SECURITY_SELINUX_BOOTPARAM_VALUE=1`, `CONFIG_DEFAULT_SECURITY_SELINUX=y` |

---

## 2. Kernel Command-Line Options (`BOARD_KERNEL_CMDLINE` & GRUB2)

All boot entries in [`bootable/aaropa/grub/grub.cfg`](../bootable/aaropa/grub/grub.cfg), [`bootable/aaropa/installer/10_q190`](../bootable/aaropa/installer/10_q190), [`device/lenovo/q190_tv/BoardConfig.mk`](../device/lenovo/q190_tv/BoardConfig.mk), and `cmdline.txt` pass the following verified Lenovo Q190 hardware flags:

```text
androidboot.hardware=lineage_x86_64_tv
androidboot.selinux=enforcing
intel_pstate=passive
drm.vblankoffdelay=1
snd_hda_intel.index=0
snd_usb_audio.index=1
snd_hda_intel.power_save=0
btusb.enable_autosuspend=n
rtl8188ee.aspm=0
rtl8188ee.ips=0
rtl8188ee.fwlps=0
rtl8188ee.swlps=0
rtl8188ee.swenc=1
audit_backlog_limit=4096
```

### Parameter Breakdown

| Kernel Option | Subsystem | Purpose on Lenovo IdeaCentre Q190 |
|---|---|---|
| `androidboot.hardware=lineage_x86_64_tv` | Android Init | Selects the LineageOS TV x86_64 hardware init and fstab profile. |
| `androidboot.selinux=enforcing` | Security / LSM | Enforces Android 14 SELinux policy v30 from PID 1 boot onward. |
| `intel_pstate=passive` | CPUFreq | Uses `intel_pstate` in passive mode paired with Linux `schedutil` governor — works uniformly across Celeron/Pentium (no Turbo) and Core i3 models with deterministic UI frame-burst latency. |
| `drm.vblankoffdelay=1` | Intel `i915` DRM | Reduces vblank power-off delay for smooth 60 Hz HDMI/VGA presentation on Sandy/Ivy Bridge. |
| `snd_hda_intel.index=0` | ALSA Audio | Pins Intel Panther Point HDMI + Realtek ALC662 HDA to ALSA Card 0 so USB remotes/dongles can never hijack primary audio. |
| `snd_usb_audio.index=1` | ALSA Audio | Reserves ALSA Card 1 for optional USB microphones, headsets, or USB DACs. |
| `snd_hda_intel.power_save=0` | ALSA Audio | Disables HDA codec runtime power-save to eliminate HDMI audio pops, wake-up clipping, and lost PCM sync. |
| `btusb.enable_autosuspend=n` | USB Bluetooth | Prevents USB BT 5.0/5.2 dongles (Realtek RTL8761B/BU/CU, Intel, Broadcom) from dropping BLE HOGP Air Mouse remotes during idle. |
| `rtl8188ee.aspm=0` | PCIe Wi-Fi | Disables PCIe L0s/L1 ASPM on the 2013 Q190 BIOS bridge (`00:1c.2` -> `03:00.0`), preventing link freezes and high-latency stalls. |
| `rtl8188ee.ips=0` | PCIe Wi-Fi | Disables Inactive Power Save (IPS) on Realtek RTL8188EE. |
| `rtl8188ee.fwlps=0` | PCIe Wi-Fi | Disables Firmware Leisure Power Save (FWLPS) on Realtek RTL8188EE. |
| `rtl8188ee.swlps=0` | PCIe Wi-Fi | Disables Software Leisure Power Save (SWLPS) on Realtek RTL8188EE. |
| `rtl8188ee.swenc=1` | PCIe Wi-Fi | Forces reliable mac80211 software CCMP/AES encryption (live bare-metal benchmarks proved `swenc=0` collapses to `76 KB/s` after a few minutes). |
| `audit_backlog_limit=4096` | Audit / SELinux | Prevents early-boot audit ring buffer drops during initial SELinux policy loading. |

### Boot Console & Mode Options (GRUB2 & `/boot/grub/q190_bootmode.cfg`)

| Mode | Kernel Arguments | How to Select |
|---|---|---|
| **Silent Smart-TV Boot** *(Default v1.5)* | `quiet loglevel=0 vt.global_cursor_default=0 fbcon=nodefer console=tty3 Q190_SPLASH=1` | Default on Live & installed SSD; `q190-boot-mode silent` |
| **Verbose / Debug Console** | `console=tty0 loglevel=3 Q190_SPLASH=0` | GRUB menu or `q190-boot-mode verbose` |
| **Safe-Graphics Fallback** | `nomodeset HWACCEL=0` | GRUB menu, `q190-ota-tool safe-graphics-on`, or automatic after 3 failed boots |
| **Full Serial + Console Diagnostics** | `loglevel=7 androidboot.enable_console=1 console=tty0 console=ttyS0,115200 Q190_SPLASH=0` | GRUB *Diagnose-Modus* |
| **Emergency Permissive Fallback** | Same as Diagnostics + `androidboot.selinux=permissive` | GRUB *Notfall-Diagnose* |
| **Recovery Mode** | `androidboot.mode=recovery androidboot.force_normal_boot=0 Q190_SPLASH=0` | GRUB *Recovery- & Wiederherstellungsmodus* |
| **TUI / Automated Installer** | `INSTALL=install.sfs Q190_TUI_INSTALL=1` *(or `Q190_AUTO_INSTALL=1`)* | GRUB *Schnell-Installer* |

---

## 3. Kernel Defconfig Fragment (`device/lenovo/q190_tv/kernel/q190_defconfig.fragment`)

Applied on top of `kernel/x86/zenith` (`arch/x86/configs/android-x86_64_defconfig`) for full from-scratch kernel builds:

| Subsystem | Key `CONFIG_*` Options | Purpose |
|---|---|---|
| **CPU, Power & Thermal** | `CONFIG_X86_INTEL_PSTATE=y`, `CONFIG_X86_ACPI_CPUFREQ=y`, `CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y`, `CONFIG_INTEL_IDLE=y`, `CONFIG_SENSORS_CORETEMP=m`, `CONFIG_THERMAL=y`, `CONFIG_INTEL_POWERCLAMP=m`, `CONFIG_X86_PKG_TEMP_THERMAL=m` | Full Sandy/Ivy Bridge frequency scaling & 17W chassis thermal protection. |
| **Intel Gen6/Gen7 GPU** | `CONFIG_DRM_I915=m`, `CONFIG_DRM_FBDEV_EMULATION=y` | Intel HD 2000/3000/2500/4000 KMS + framebuffer handoff for `q190-fbsplash`. |
| **8 GB DDR3 RAM Optimization** | `CONFIG_ZRAM=y`, `CONFIG_ZRAM_BACKEND_LZ4=y`, `CONFIG_ZRAM_DEF_COMP_LZ4=y`, `CONFIG_ZRAM_DEF_COMP="lz4"`, `CONFIG_LRU_GEN=y`, `CONFIG_LRU_GEN_ENABLED=y` | Low-CPU 2 GB LZ4 ZRAM + Multi-Gen LRU (MGLRU) page reclamation. |
| **Storage & Filesystems** | `CONFIG_SATA_AHCI=y`, `CONFIG_BLK_DEV_SD=y`, `CONFIG_IOSCHED_BFQ=y`, `CONFIG_EXT4_FS=y`, `CONFIG_EROFS_FS=y`, `CONFIG_SQUASHFS=y`, `CONFIG_F2FS_FS=y` | SATA SSD/HDD support, EROFS system image, SquashFS installer. |
| **Gigabit Ethernet** | `CONFIG_R8169=m`, `CONFIG_REALTEK_PHY=m` | Realtek RTL8111F-CG (`10ec:8168`) onboard Gigabit LAN. |
| **Internal PCIe Wi-Fi** | `CONFIG_RTL8188EE=m`, `CONFIG_RTL8192CE=m`, `CONFIG_RTL8723AE=m`, `CONFIG_BRCMSMAC=m`, `CONFIG_BRCMFMAC=m`, `CONFIG_ATH9K=m`, `CONFIG_IWLWIFI=m`, `CONFIG_IWLMVM=m`, `CONFIG_IWLDVM=m` | All Lenovo Q190 factory FRU cards + Mini-PCIe upgrades. Out-of-tree `wl.ko` is explicitly excluded. |
| **External USB Wi-Fi** | `CONFIG_MT7601U=m`, `CONFIG_MT76x0U=m`, `CONFIG_MT76x2U=m`, `CONFIG_MT7921U=m`, `CONFIG_MT7925U=m`, `CONFIG_RTW88_8822BU=m`, `CONFIG_RTW88_8822CU=m`, `CONFIG_RTW88_8723DU=m`, `CONFIG_RTL8XXXU=m`, `CONFIG_ATH9K_HTC=m` | Plug-and-play external USB Wi-Fi sticks prioritized automatically by `q190-wifi-mux.sh`. |
| **Bluetooth 5.0 / 5.2** | `CONFIG_BT_HCIBTUSB=m`, `CONFIG_BT_RTL=m`, `CONFIG_BT_INTEL=m`, `CONFIG_BT_BCM=m`, `CONFIG_BT_ATH3K=m` | External USB BT dongles + BLE HOGP Air Mouse support. |
| **Audio** | `CONFIG_SND_HDA_INTEL=m`, `CONFIG_SND_HDA_CODEC_REALTEK=m`, `CONFIG_SND_HDA_CODEC_HDMI=m`, `CONFIG_SND_USB_AUDIO=m` | Realtek ALC662 analog/S/PDIF + Intel HDMI Audio + USB Audio. |
| **Card Reader & HID** | `CONFIG_MISC_RTSX=m`, `CONFIG_MISC_RTSX_PCI=m`, `CONFIG_MISC_RTSX_USB=m`, `CONFIG_MMC_REALTEK_PCI=m`, `CONFIG_MMC_REALTEK_USB=m`, `CONFIG_HID_GENERIC=y`, `CONFIG_USB_HID=y`, `CONFIG_HID_LOGITECH*=m`, `CONFIG_JOYSTICK_XPAD=m`, `CONFIG_RC_CORE=m` | Q190 6-in-1 Realtek card reader, M5 2.4G Air Mouse (`620a:0407`), N5902 keyboard, gamepads. |
| **Security** | `CONFIG_SECURITY_SELINUX=y`, `CONFIG_SECURITY_SELINUX_BOOTPARAM=y`, `CONFIG_SECURITY_SELINUX_BOOTPARAM_VALUE=1`, `CONFIG_DEFAULT_SECURITY_SELINUX=y` | Mandatory SELinux Enforcing. |

---

## 4. `rtl8188ee.ko` 5-Patch Kernel Driver Fix (Bare-Metal Verified)

Live bare-metal register diagnostics on a real **Lenovo IdeaCentre Q190** (`Realtek RTL8188EE 10ec:8179`, Lenovo FRU `20200218`) exposed **five kernel driver bugs/mismatches** in mainline Linux `6.18.18-zenith+`:

1. **Single-Antenna 1T1R Hardware Misdetection:** Hardware DPDT switch probing (`0x0870[9:8]=11`, `0x0860[9:8]`) proved that Q190 only connects **`MAIN_ANT` (`PIN01`, `0%` loss, `1.5–2.3 ms` RTT)** while **`AUX_ANT` (`PIN10`) has `100%` packet loss** (unconnected port). Stock `rtl8188ee` enabled `CGCS_RX_HW_ANTDIV` from EEPROM and periodically parked the RF switch on the dead `AUX` port.
2. **Upstream Bitwise-OR Register Typo in `hw.c:426` (`HW_VAR_ACK_PREAMBLE`):** Clearing bit 1 of `REG_TRXPTCL_CTL+2` (`0x066a`) used `reg_tmp |= 0xFD` instead of `reg_tmp &= 0xFD`, setting 7 unrelated control bits to `1` (`0x0e020000` -> `0x0eff0000`).
3. **Disabled Hardware Firmware Rate Adaptation (`trx.c:622`):** `rtl88ee_tx_fill_desc` forced `use_driver_rate = 1` (`0x04` in TX desc dword 0), bypassing the RTL8188EE firmware hardware rate-adaptation engine (`rtl8188efw.bin`) and trapping TCP upload at `2.05 Mbps`.

### Source Patch & Exact Deterministic Binary Offsets

- **Source Patch (for full kernel compiles):** [`device/lenovo/q190_tv/kernel/patches/0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch`](../device/lenovo/q190_tv/kernel/patches/0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch)
- **Automated ISO Repack Patcher (Step `1c4c` of [`scripts/build_q190_iso_repack.sh`](../scripts/build_q190_iso_repack.sh)):** Verifies stock SHA-256, ELF `.text` offset (`0x2ff0`), exact original x86_64 machine bytes, applies all 21 patched bytes, and asserts exact output SHA-256:

| # | Kernel Function (`file`) | File Offset (`.text=0x2ff0`) | Original Bytes | Patched Bytes | Effect |
|---|---|---|---|---|---|
| 1 | `rtl88ee_set_hw_reg` (`hw.c:426`) | `0x086c6` (1 B) | `0c fd` (`or al, 0xfd`) | `24 fd` (`and al, 0xfd`) | Fixes upstream `reg_tmp \|= 0xFD` bug on `REG_TRXPTCL_CTL+2` (`0x66a`). |
| 2 | `rtl88ee_read_eeprom_info` (`hw.c:1860`) | `0x0c20f` (8 B) | `b9 01 00 00 00 0f 45 c8` | `31 c9 90 90 90 90 90 90` | Forces `antenna_div_type = 0` (`antenna_div_cfg = 0`). |
| 3 | `rtl88ee_hw_init` (`hw.c:1122`) | `0x0a8fa` (1 B) | `74 0e` (`je +0x0e`) | `eb 0e` (`jmp +0x0e`) | Unconditionally selects `MAIN_ANT` (`PIN01`) instead of `AUX_ANT`. |
| 4 | `rtl88e_dm_watchdog` (`dm.c:1781`) | `0x055fd` (6 B) | `0f 87 a1 00 00 00` | `e9 82 f2 ff ff 90` | Skips `rtl88e_dm_antenna_diversity()` in the 2-second watchdog. |
| 5 | `rtl88ee_tx_fill_desc` (`trx.c:622`) | `0x14e37` (5 B) | `41 80 4e 03 04` | `90 90 90 90 90` | Sets `use_rate = 0` so RTL8188EE firmware RA handles TX rate fallback. |

- **Stock `rtl8188ee.ko` SHA-256:** `a0d287a3a6f07924e8bcf587e0004057cfca0ae1ba594fd33f438152ddb71877` (`207,744 B`)
- **Patched `rtl8188ee.ko` SHA-256:** `6e8ad4df8f1bfb7df8f3f2bf8ad85bf06114b61589f7ddf381dfa050857ff478` (`207,744 B`)
- **Measured Bare-Metal Impact on Q190:** Ping spikes dropped from `33.5 ms` to `1.6–3.4 ms` (`0%` loss), duplicate packets dropped to `0`, and pure LAN TCP upload jumped **9× (`2.05 Mbps` -> `18.41 Mbps`)**.

---

## 5. Dual-WiFi Auto-Switcher (`q190-wifi-mux.sh`)

Even with the 5-patch `rtl8188ee.ko` fix, the Q190's internal 1×1 2.4 GHz card sits inside a tight metallic 22 mm chassis near USB 2.4 GHz receivers (`-54 dBm` noise floor). Plugging in **any Linux-supported USB Wi-Fi adapter** (verified live with **MediaTek `MT7601U` `148f:7601`**; also supports `mt76x2u`, `mt7921u`, `rtw88_*u`, `rtw89_*u`, `rtl8xxxu`, `ath9k_htc`) boosts download speeds up to **6× (`3.3–6.5 Mbps` -> `14.4–20.1 Mbps`, `2.5 ms` ping, `0%` loss)**.

Because Android's `WifiService` hardcodes **`wlan0`**, Q190 TV OS v1.5 integrates a native SELinux-Enforcing multiplexer daemon ([`device/lenovo/q190_tv/scripts/q190-wifi-mux.sh`](../device/lenovo/q190_tv/scripts/q190-wifi-mux.sh)):

- **Early boot (`post-fs`):** `q190-hw-detect.sh` runs `q190-wifi-mux.sh --once` before `WifiManager` starts so an attached USB Wi-Fi stick immediately claims `wlan0` and the internal card is tucked cleanly aside as `wlan_int`.
- **Runtime Hotplug (`q190_wifi_mux` service in `init.q190.rc`):**
  - **USB Plugged In:** Debounces `1 s`, temporarily stops `wpa_supplicant` (only if `wifi_on != 0`), renames internal `wlan0 -> wlan_int` and external USB `wlan1 -> wlan0`, disables USB autosuspend (`power/control = on`) and `power_save off`, and restarts Android Wi-Fi (~7 s switchover).
  - **USB Unplugged:** Detects missing `wlan0`, promotes `wlan_int -> wlan0`, applies `power_save off`, and restores internal Wi-Fi automatically (~9 s fallback).
  - **Continuous Power-Save Guard (every ~15 s):** Monitors `iw dev wlan0 get power_save`; if Android's `WifiService` re-enables power save after screen idle or roaming, immediately enforces `iw dev wlan0 set power_save off` and USB `power/control = on` — eliminating 830 ms ping stalls without needing any separate userspace APK.
  - **Respects User Intent:** If the user manually turns Wi-Fi OFF in TV Settings (`settings get global wifi_on == 0`), the daemon never forces it back on.

---

## 6. Kernel Module Cleanup, Microcode Trimming & Platform Binary Patches

### 6.1 Removal of Broken `wl.ko` & `pcspkr.ko` + `modules.softdep` Fix
- **Out-of-tree `updates/wl.ko` removed:** Upstream LineageOS-TV-x86 shipped a tainted `wl.ko` with wildcard PCI aliases that hijacked Realtek cards and triggered `__warn_thunk` kernel warnings. Removed cleanly and `depmod` tables regenerated (`0` `wl` aliases; Broadcom BCM4313 uses mainline mac80211 `brcmsmac.ko`).
- **`pcspkr.ko` removed:** Eliminates boot-time blacklist error spam.
- **`modules.softdep` repaired:** Fixes 7 malformed 3-field upstream `cifs` lines (`softdep <mod> <dep>` -> `softdep <mod> pre: <dep>`).

### 6.2 Early Intel CPU Microcode CPIO (`initrd.img`)
- Stock `intel-ucode` (`14.9 MB`) is trimmed at ISO build time to 28 Intel Gen2–Gen9 CPU signatures (`1.68 MB`), explicitly asserting presence of Lenovo Q190 signatures:
  - **Sandy Bridge:** `0x206a7` (rev `0x2f`)
  - **Ivy Bridge:** `0x306a9` (rev `0x21`)
- Prepended as an uncompressed `newc` CPIO (`070701` at byte 0) before the gzipped initrd, cutting `initrd.img` from `~21 MB` to `~3.5–6.8 MB` for ~3× faster UEFI GRUB loading.

### 6.3 Linux 6.18 Cgroup v1 -> v2 Alignment
- `kernel-zenith` 6.18 builds with `# CONFIG_MEMCG_V1 is not set`. Upstream Android 14 `cgroups.json` and `task_profiles.json` attempted to mount legacy v1 `memory`/`cpuset` hierarchies, causing boot errors and broken task profiles.
- Step `1f2` prunes obsolete v1 `memory`/`cpuset` entries from `/system/etc/cgroups.json` and remaps all `task_profiles.json` actions to `/dev/cpuctl` (`cpu`), plus moves `hwcomposer@2.1-drmfb`, `hwcomposer@2.4`, `allocator@4.0-minigbm`, and `c2-ffmpeg` out of `system-background`/`ServiceCapacityLow` into `cpuctl/top-app` (`MaxPerformance`, `priority -8/-10`).

### 6.4 `libhoudini.so` Expiration Timebomb Patch & Non-AES-NI Play Store Fix
- **`libhoudini.so` Sept 2026 Timebomb Removal (Step `1c2`):**
  - 64-bit `/system/vendor/lib64/libhoudini.so` @ `0xe6085`: `0f83680d0000` -> `909090909090`
  - 32-bit `/system/vendor/lib/libhoudini.so` @ `0x8a29a`: `0f830b0d0000` -> `909090909090`
- **Celeron 1017U Zero-AES-NI Google Stack (`q190-install-gapps.sh`):**
  - Replaces ARM64-only `PrebuiltGmsCorePano` (which caused `SIGILL` on non-AES-NI CPUs) with official Google production-signed **native `x86_64` GMS + GSF + OneTimeInitializer**.
  - Replaces ARM64-only `Tubesky` (`39.4.25`, whose `ChromiumNet` executed ARM64 AES instructions translated by 64-bit `libhoudini` into x86 `AESENC` -> instant `SIGILL` after Play Store login) with official Google production-signed **`armeabi-v7a` Android TV Play Store (`Tubesky` `49.2.23-31`, `versionCode 84922318`)** plus `android.permission.GET_APP_METADATA` and `android.permission.READ_SYSTEM_GRAMMATICAL_GENDER` in `privapp-permissions-google-p.xml`.

---

## 7. Runtime Kernel Sysctl & Sysfs Tuning

Applied automatically at boot by [`init.zram.q190.sh`](../device/lenovo/q190_tv/scripts/init.zram.q190.sh), [`q190-hw-detect.sh`](../device/lenovo/q190_tv/scripts/q190-hw-detect.sh), [`q190-sysopt.c`](../device/lenovo/q190_tv/native/q190-sysopt.c), and [`q190-resmgrd.c`](../device/lenovo/q190_tv/native/q190-resmgrd.c):

| Parameter / Sysfs Path | Value | Reason |
|---|---|---|
| `/dev/block/zram0` (`comp_algorithm` / `disksize`) | `lz4` / `2048 MB` | Fast zero-stall swap complementing 8 GB DDR3 RAM. |
| `/sys/kernel/mm/lru_gen/enabled` & `min_ttl_ms` | `7` / `1000` | Enables Multi-Gen LRU (MGLRU) with 1 s thrashing protection. |
| `/proc/sys/vm/swappiness` | `25` *(10 in `VIDEO_BOOST`)* | Keeps active TV apps & media buffers in DDR3 RAM. |
| `/proc/sys/vm/page-cluster` | `0` | Optimal single-page ZRAM reads with zero read-amplification. |
| `/proc/sys/vm/vfs_cache_pressure` | `60` | Preserves filesystem dentries/inodes for instant launcher & Kodi browsing. |
| `/proc/sys/vm/watermark_boost_factor` | `0` | Prevents false compaction stalls during 1080p60 playback. |
| `/sys/kernel/mm/transparent_hugepage/enabled` | `madvise` | Eliminates background THP defrag jitter. |
| `/sys/block/sd*/queue/scheduler` & `read_ahead_kb` | SSD: `none`/`mq-deadline`, `128 KB`<br>HDD: `bfq`/`mq-deadline`, `512 KB` | Auto-detected from `/sys/block/sd*/queue/rotational`. |
| `/sys/class/drm/card*/gt_min_freq_mhz` | Boosted >= `RP1` during `VIDEO_BOOST` | Eliminates Gen6/Gen7 frame-pacing drops during video playback. |
| `/sys/class/thermal/thermal_zone*` + `thermal-conf.q190.xml` | Passive @ `76 °C`, Parallel @ `86 °C`, Hysteresis `84 °C / 76 °C`, Emergency `95 °C` | Protects the slim 22 mm 17 W Q190 chassis under sustained load. |
| `net.core.default_qdisc` / TCP buffers | `fq_codel`, 16 MB max buffers | Low-latency streaming & IPTV buffering stability. |
