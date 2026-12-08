# SELinux Enforcing Security Architecture & Licensing

Q190 TV OS v1.5 runs **100% SELinux Enforcing (`getenforce = Enforcing`)** with **zero system AVC denials** on both QEMU and bare-metal Lenovo IdeaCentre Q190 SSD installs, while keeping all third-party and privileged app sandboxes (`untrusted_app`, `isolated_app`, `priv_app`) strictly confined.

---

## 1. Security Posture Comparison

| Security Control | Upstream LineageOS 21 TV (`x86_64`) | Q190 TV OS v1.5 (Final) |
|---|---|---|
| **SELinux Mode** | `Permissive` (`0`) — 214+ unresolved platform AVCs | **`Enforcing` (`1`)** — compiled Android 14 `precompiled_sepolicy` v30 via `/system/bin/secilc` with **0 `neverallow` violations** |
| **Default Root Access** | `persist.sys.root_access=3` + broken `kernelsu.apk` | **`persist.sys.root_access=0`**, `kernelsu.apk` removed; explicit opt-in via `q190-root-ctl enable --confirm` |
| **Network ADB (Port 5555)** | Open in recovery | **Disabled by default** in both normal boot & recovery; `ro.adb.secure=1`; opt-in via `q190-root-ctl adb-net-on` |
| **Recovery / OTA Signing** | Test keys | Fail-closed RSA-4096/X.509 signature check (`/system/etc/security/q190-release.x509.pem`); private key never committed to source control |
| **App Sandbox Integrity** | Permissive (unconfined) | Strict AOSP Enforcing; only canonical `sysfs_gpu` (`0000:00:02.0`) and read-only `proc_q190_i915` exposed to `appdomain` for Mesa Crocus GPU rendering |

---

## 2. SELinux Policy Compilation Pipeline (`build_q190_iso_repack.sh` Step `1c3` & `1c8`)

1. **Confined Vendor HAL Binary Labeling (`vendor_file_contexts` + `setfattr`):** Upstream left 9 vendor HAL binaries unlabeled (`vendor_file`), causing init domain transitions to fail under Enforcing. Q190 assigns canonical `_exec` labels (`hal_drm_default_exec`, `hal_gatekeeper_default_exec`, `hal_graphics_allocator_default_exec`, `hal_graphics_composer_default_exec`, `hal_light_default_exec`, `mediacodec_exec`).
2. **Official AOSP Treble SP-HAL Labeling (`same_process_hal_file`):** Applies `u:object_r:same_process_hal_file:s0` across ~736 Vulkan, Mesa, Minigbm, DRM, libVA (`crocus_drv_video.so` / `i965_drv_video.so`), EGL, and `libhoudini` (32/64-bit) shared libraries.
3. **Widevine AIDL Service Contexts:** Registers `IDrmFactory/widevine` and `ICryptoFactory/widevine` as `hal_drm_service` in `vendor_service_contexts`.
4. **Property Contexts:** Exports `ro.q190.*`, `vendor.q190.*`, `ro.com.google.gmsversion`, and `ro.opa.eligible_device` as `exported_default_prop` so CleanYourTV and GMS can read runtime telemetry cleanly.
5. **Deterministic Policy Compilation:** Appends [`device/lenovo/q190_tv/sepolicy/vendor/q190_enforcing.cil`](../device/lenovo/q190_tv/sepolicy/vendor/q190_enforcing.cil) to `vendor_sepolicy.cil`, adds `firmware_load` to `(class system ...)` in `plat_sepolicy.cil`, and compiles `/system/vendor/etc/selinux/precompiled_sepolicy` inside a `chroot` using Android 14's native `/system/bin/secilc -m -M true -G -c 30 -N`.

---

## 3. Audited Least-Privilege Policy Rounds (1–11)

All rules live in [`device/lenovo/q190_tv/sepolicy/vendor/q190_enforcing.cil`](../device/lenovo/q190_tv/sepolicy/vendor/q190_enforcing.cil):

| Round | Target Subsystems | Summary of Least-Privilege Additions |
|---|---|---|
| **Rounds 1–4** | Core Platform, HALs, ZRAM, Kernel Firmware | `init` `setenforce`, flattened APEX `system_bootstrap_lib_file`, kernel/ueventd `module_load` & `firmware_load`, `mediacodec`/`surfaceflinger`/`bootanim` GPU & tmpfs access, ZRAM `/dev/block/zram0`, `binfmt_misc` for `libhoudini`. |
| **Round 5** | Intel VA-API, `thermal-daemon`, Self-Heal | `mediacodec` `sysfs_gpu` read (enables VA-API detection in `c2.ffmpeg`), `thermal-daemon` `thermal-conf.xml` & Intel RAPL access, `tombstoned` ANR trace finalization, `init` `settings_service`. |
| **Round 6** | `q190-resmgrd` & BT 5.2 Air Mouse | Scoped `init` read/write to `proc_pressure_*`, `proc_dirty`, `sysfs_lru_gen_enabled`, `sysfs_devices_system_cpu`, `sysfs_gpu`, `cgroup_v2`, `sys_nice`/`sys_ptrace`; `uhid_device` for `hal_bluetooth_default` & `bluetooth`. |
| **Round 7** | Real Q190 Bare-Metal Capture | `surfaceflinger` `allowx` DRM/DMA-BUF/SYNC ioctls (`0x3e00..0x64ff`), HWC hotplug `netlink_kobject_uevent_socket`, LineageOS `adbroot`, `wpa_supplicant` `/dev/rfkill`, `init` dynamic no-BT `vendor_configs_file` bind-mount (`mounton`). |
| **Round 8 (8/8b/8c)** | Intel `i915` `sysfs_gpu` & Installed SSD A/B `bootctl` | Canonical `(genfscon sysfs "/devices/pci0000:00/0000:00:02.0" sysfs_gpu)` + dedicated read-only `proc_q190_i915` (`/proc/sys/dev/i915`) for Mesa Crocus; fixes `vendor.boot-hal-1-2` (`hal_bootctl_default`) loop on installed SSD (`/fstab.real`, `misc-device`, `/boot/grub/android.cfg`); silences benign `odrefresh`/GMS probes via `dontaudit`. |
| **Round 9–10** | TvSettings & BootAnimation Polish | Benign TvSettings probe `dontaudit`, `bootanim` memfd `tmpfs` write, HWC/Allocator `sys_nice`, `appdomain` `sysfs_gpu` read. |
| **Round 11 (v1.5 Final)** | Dual-WiFi Auto-Switcher (`q190-wifi-mux.sh`) | Scoped `init` `capability net_admin`, `netlink_route_socket`, `udp_socket` ioctls (`0x8900..0x89ff`) for `ip link set ... name wlan0/wlan_int`, `wifi_service` (`svc wifi`), `sysfs_net`; plus `iw` `net_admin` / `netlink_generic_socket` / `netlink_route_socket` / `init` pipe FD so hotplug switching runs with **0 AVCs under SELinux Enforcing**. |

---

## 4. Google Play Store & DRM Transparency

- **Non-Redistributed Proprietary Binaries:** The repository contains **zero proprietary Google APKs**. When building a personal end-user ISO with `INCLUDE_GAPPS=1`, [`q190-install-gapps.sh`](../device/lenovo/q190_tv/scripts/q190-install-gapps.sh) integrates the local MindTheGapps 14.0.0 ATV base + official Google production-signed native `x86_64` GMS/GSF + `armeabi-v7a` Android TV `Tubesky` (`49.2.23`).
- **100% Open-Source Build Mode:** Running `INCLUDE_GAPPS=0 bash scripts/build_q190_iso_repack.sh` produces a completely Google-free ISO with automated negative assertions against proprietary APKs.
- **No DRM Bypass / No Integrity Spoofing:** x86_64 PCs lack factory Widevine L1 OEM keyboxes. Q190 TV OS uses standard Widevine L3 and official Google uncertified device registration via `q190-play-cert` (`https://www.google.com/android/uncertified/`).

---

## 5. Open-Source Components & Licenses

| Component | Upstream Source | License |
|---|---|---|
| **Linux Kernel `6.18.18-zenith+` & `rtl8188ee` patch** | `LineageOS-TV-x86` / Linux mainline | GNU GPL v2 |
| **Android 14 (AOSP) & LineageOS 21 TV** | `LineageOS-TV-x86/android` (`lineage-21.0`) | Apache-2.0, GPLv2, BSD, MIT |
| **Intel CPU Microcode (`intel-ucode`)** | Alpine Linux `intel-ucode` | Intel Redistributable Microcode License |
| **GRUB2, Calamares & `bootable_aaropa`** | `LineageOS-TV-x86/bootable_aaropa` | GNU GPL v2 / v3 |
| **Mesa 3D (Crocus), Intel VA-API & FFmpeg Codec2** | Mesa3D, `intel-vaapi-driver`, `external_stagefright-plugins` | MIT / LGPL v2.1+ |
| **CleanYourTV (Q190 TV OS Edition)** | Fork of `Gathin23/cleanyourtv` | MIT / Open-Source (see font & icon licenses in `packages/apps/CleanYourTV/`) |
| **Q190 Device Tree, Native C Daemons, SELinux CIL & Scripts** | Original engineering (`Q190-TV-OS`) | Apache-2.0 (userspace) / GPL-2.0 (kernel patches) |
