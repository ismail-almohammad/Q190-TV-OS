# Changelog

All notable engineering milestones from initial bring-up to the final **Q190 TV OS v1.5** release.

---

## v1.5 (Final) — 2026-12-08
**Status:** Final bare-metal-hardened release — development complete.

### Added
- **Dual-WiFi Auto-Switcher (`q190-wifi-mux.sh` + `init.q190.rc`):** Prioritizes any attached Linux USB Wi-Fi adapter (verified live with MediaTek `MT7601U`: `14.4–20.1 Mbps`, `2.5 ms` ping, `0%` loss) as `wlan0` on boot and hotplug (`~7 s`), with automatic fallback to internal `rtl8188ee` on unplug (`~9 s`) and continuous periodic `power_save=off` + USB autosuspend protection.
- **5-Patch `rtl8188ee.ko` Kernel Driver Fix:** Added both upstream kernel C patch (`0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch`) and deterministic ISO repack binary patcher (`SHA-256: 6e8ad4df...`): fixes upstream `HW_VAR_ACK_PREAMBLE` bitwise-OR bug (`0x66a |= 0xFD -> &= 0xFD`), disables broken 1T1R EEPROM antenna diversity, locks RF switch to `MAIN_ANT` (`PIN01`), skips watchdog antenna diversity, and enables firmware hardware rate adaptation (**9× faster LAN TCP TX**: `2.05 -> 18.41 Mbps`, `0%` ping loss).
- **SELinux Enforcing Round-11 (`q190_enforcing.cil`):** Scoped least-privilege rules for `q190_wifi_mux` (`init` `net_admin` / `netlink_route_socket` / `wifi_service` / `sysfs_net` + `iw` netlink & pipe FD) — **0 SELinux AVCs** across hotplug switches.
- **Celeron 1017U Zero-AES-NI Play Store Fix (`q190-install-gapps.sh`):** Replaces ARM64-only `Tubesky` (`39.4.25`, which crashed with `SIGILL` on `AESENC` after Google login) with official Google production-signed **`armeabi-v7a` Android TV `Tubesky` `49.2.23-31`** (`versionCode 84922318`) + `android.permission.GET_APP_METADATA` & `android.permission.READ_SYSTEM_GRAMMATICAL_GENDER` privapp allowlist entries and automated ABI build assertion.
- **CleanYourTV `v3.8-q190-v1.5` (`versionCode 21`):** Updated Q190 System Info & v1.5 branding; all `346/346` JUnit tests passing.
- **Updated v1.5 Final GRUB2 Obsidian Background (`1920×1080`)** and complete structured GitHub documentation suite (`docs/`).

---

## v1.4 — 2026-12-07
- Integrated **native `x86_64` Google Production-Signed GMS + GSF + OneTimeInitializer** (eliminating ARM64 `PrebuiltGmsCorePano` `SIGILL` on Celeron 1017U) + `Q190AccountTypePickerActivity` bridge for Android TV Settings sign-in.
- Added **Open-Apps Manager** in CleanYourTV (`FORCE_STOP_PACKAGES`, `REAL_GET_TASKS`, `REMOVE_TASKS`, `PACKAGE_USAGE_STATS`).
- Patched Calamares `bootcfg/main.py` (`GRUB_TIMEOUT=3`, `GRUB_RECORDFAIL_TIMEOUT=3`, `GRUB_DEFAULT=0`, `GRUB_SAVEDEFAULT=false`, `GRUB_DISABLE_OS_PROBER=true`) so graphical SSD installs never hang GRUB.
- SELinux Enforcing Round-10 (`bootanim` memfd tmpfs, HWC/Allocator `sys_nice`, `appdomain` `sysfs_gpu`).

## v1.3 / v1.3.1 — 2026-12-06
- **Bare-Metal Lenovo Q190 Fixes:** Fixed `vendor.boot-hal-1-2` SELinux Enforcing loop on installed A/B SSDs, added canonical `(genfscon sysfs "/devices/pci0000:00/0000:00:02.0" sysfs_gpu)` + `proc_q190_i915` for Mesa Crocus, resolved `SurfaceFlinger` `primeShaderCache()` 64 s Watchdog deadlock (`service.sf.prime_shader_cache=0`), moved `hwcomposer@2.4` & `allocator@4.0` to `cpuctl/top-app`, and decoupled `init.sh bootcomplete` via `exec_background`.
- Removed broken out-of-tree `wl.ko` & `pcspkr.ko` and rebuilt clean `depmod` tables; fixed `q190-su` APEX ICU environment restoration and `q190-play-cert` read-only `sqlite3` lookup.
- Added `q190-boot-mode` CLI and dynamic no-HCI Bluetooth bind-mount masking (`q190-sysopt --bind-mount`).

## v1.2 — 2026-12-04
- Introduced persistent native Zero-AVX C kernel resource manager daemon (`/vendor/bin/q190-resmgrd`) with MGLRU, PSI, `VIDEO_BOOST`, Cgroup v2 app-leave freezer (`process_madvise(MADV_PAGEOUT)`), and 84 °C / 76 °C thermal hysteresis.
- Full **M5 Dual-Mode 2.4G (`620a:0407`) + BT 5.2 Air Mouse** support (`M5.kl`, `M5.idc`, `Generic.kl`, `Q190AirMouseCompat.java`, `btusb.enable_autosuspend=n`).
- Fixed Linux 6.18 cgroup v1 -> v2 mismatch in `cgroups.json` & `task_profiles.json` and fixed Legacy BIOS MBR graphical GRUB2 installation.

## v1.1 — 2026-12-04
- Implemented native `/dev/fb0` graphical boot splash (`q190-fbsplash`), sub-5 ms CPUID profiler (`q190-sysopt`), trimmed Early Intel CPU Microcode CPIO (`0x206a7` / `0x306a9`), Intel Gen6/Gen7 VA-API (`crocus_drv_video.so` + `i965` symlink), and Rounds 1–5 SELinux Enforcing policy (`secilc`).

## v1.0 — 2026-12-04
- Initial LineageOS 21 TV `x86_64` (`20260331`, Linux `6.18.18-zenith+`) port for Lenovo IdeaCentre Q190: replaced `Catapult` with `CleanYourTV`, patched `libhoudini.so` (32/64-bit) Sept 2026 expiration timebomb, built German GPT/MBR TUI installer, and hardened default security (`persist.sys.root_access=0`, `ro.adb.secure=1`).
