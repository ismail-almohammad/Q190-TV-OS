<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/q190-banner-dark.svg">
    <img src="docs/assets/q190-banner-light.svg" alt="Q190 TV OS v1.5 Final — Android 14 TV for Lenovo IdeaCentre Q190" width="880">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/ismail-almohammad/Q190-TV-OS/releases/tag/v1.5"><img src="https://img.shields.io/badge/release-v1.5%20Final-2563eb?style=for-the-badge" alt="Release v1.5 Final"></a>
  <img src="https://img.shields.io/badge/Android-14%20TV%20(API%2034)-16a34a?style=for-the-badge" alt="Android 14 TV">
  <img src="https://img.shields.io/badge/Kernel-6.18.18--zenith%2B-0891b2?style=for-the-badge" alt="Kernel 6.18.18-zenith+">
  <img src="https://img.shields.io/badge/SELinux-Enforcing%20(0%20AVCs)-059669?style=for-the-badge" alt="SELinux Enforcing">
  <img src="https://img.shields.io/badge/ISA-x86__64--v2%20(0%20AVX)-7c3aed?style=for-the-badge" alt="x86_64-v2 Zero-AVX">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0%20%2F%20GPL--2.0-475569?style=for-the-badge" alt="License"></a>
</p>

> **Q190 TV OS v1.5 (Final)** is a production-hardened, bare-metal-verified **Android 14 TV** operating system (based on **LineageOS 21.0 TV `x86_64`** & **Linux `6.18.18-zenith+`**) specifically engineered for the **Lenovo IdeaCentre Q190** slim desktop PC (`Intel Sandy Bridge / Ivy Bridge`, `8 GB DDR3`, no `AVX2`, no `AES-NI`).
>
> Development is **complete** with **v1.5 Final** — verified on real bare-metal Lenovo IdeaCentre Q190 (`Celeron 1017U`) hardware and exact-ISA QEMU emulation (`avx=off, avx2=off, aes=off, rdrand=off`).

---

## Documentation Hub

| Guide | What It Covers |
|---|---|
| **[Kernel, Drivers & Boot Options](docs/KERNEL_AND_DRIVERS.md)** | Every kernel `CONFIG_*` option, all GRUB/cmdline parameters, the 5-patch `rtl8188ee.ko` driver fix (C patch + exact byte offsets), Dual-WiFi Auto-Switcher, `wl.ko` removal, trimmed Intel microcode, Linux 6.18 cgroup v2 alignment & runtime sysctl tuning |
| **[System Architecture](docs/ARCHITECTURE.md)** | Boot chain diagram, Zero-AVX native C daemons (`q190-resmgrd`, `q190-sysopt`, `q190-fbsplash`, `q190-su`), `CleanYourTV` OS shell integration, M5 Air Mouse input stack & CLI reference |
| **[SELinux Enforcing & Licensing](docs/SELINUX_ENFORCING.md)** | Audited Rounds 1–11 least-privilege CIL policy, `secilc` compilation, SP-HAL & `sysfs_gpu` labeling, default-secure root/ADB policy & open-source licenses |
| **[Hardware Matrix & Benchmarks](docs/HARDWARE_MATRIX.md)** | Full Lenovo IdeaCentre Q190 CPU/GPU/Wi-Fi/BT/Audio verification matrix and real bare-metal speed measurements |
| **[Developer & Build Guide](docs/BUILD_AND_MODIFY.md)** | Repository map, how to customize any subsystem, rebuild CleanYourTV / native binaries / hybrid ISO or full AOSP tree & QA checklist |
| **[USB-Installationsanleitung (DE)](docs/INSTALL_GUIDE_DE.md)** | Step-by-step German USB flashing (Rufus / Etcher / `dd`), Q190 UEFI/BIOS setup, Dual-WiFi & Google Play certification |
| **[Changelog](docs/CHANGELOG.md)** | Complete engineering history from `v1.0` through `v1.5 (Final)` |

---

## Highlights & Key Engineering Achievements

- **100% SELinux Enforcing (`0` System AVCs):** Replaces upstream LineageOS-TV-x86 `Permissive` mode with an 11-round audited least-privilege policy (`precompiled_sepolicy` v30 compiled via Android 14 `secilc`), fixing installed SSD A/B `vendor.boot-hal-1-2` loops, canonical Intel `i915` `sysfs_gpu` (`0000:00:02.0`), and live Dual-WiFi switching without weakening third-party app sandboxes.
- **Dual-WiFi Auto-Switcher (`q190-wifi-mux`) + 5-Patch Internal `rtl8188ee.ko`:**
  - Automatically prioritizes **any attached Linux USB Wi-Fi adapter** as `wlan0` on boot and hotplug (`~7 s`, verified up to **`20.1 Mbps` / `2.5 ms` ping** with `MT7601U`), falling back automatically to the internal card on unplug (`~9 s`) while continuously enforcing `power_save=off` and disabling USB autosuspend.
  - Fixes 5 bare-metal bugs in Linux 6.18's `rtl8188ee.ko` (including the upstream `HW_VAR_ACK_PREAMBLE` bitwise-OR bug `0x66a |= 0xFD -> &= 0xFD`, single-antenna `MAIN_ANT` lock, and firmware hardware rate adaptation), delivering **`0%` packet loss** and **9× faster internal TCP upload (`2.05 -> 18.41 Mbps`)**.
- **Strict Zero-AVX / Zero-AES-NI Stability on Celeron 1017U:**
  - All 4 native C binaries (`q190-resmgrd`, `q190-sysopt`, `q190-fbsplash`, `q190-su`) are statically compiled with `-march=x86-64-v2 -mno-avx -mno-avx2` and `objdump`-audited (`avx_ops = 0`).
  - Patches `libhoudini.so` (32-bit & 64-bit) Sept 2026 expiration timebombs (`0xe6085` & `0x8a29a`).
  - Uses **native `x86_64` Google Play Services + GSF** paired with **`armeabi-v7a` Android TV Play Store (`Tubesky` `49.2.23`)**, permanently eliminating `AESENC` `SIGILL` crashes after Google account sign-in on non-AES-NI Celeron/Pentium CPUs.
- **Bare-Metal Kernel Resource Manager (`q190-resmgrd`):** Orchestrates Intel `i915` GPU boost, Multi-Gen LRU (MGLRU), 2 GB LZ4 ZRAM, `VIDEO_BOOST`, Binder-safe `process_madvise(MADV_PAGEOUT)` + Cgroup v2 app-leave freezing, and 84 °C / 76 °C thermal hysteresis for the 22 mm 17 W Q190 chassis.
- **Ultra-Light Integrated TV Shell (`CleanYourTV v3.8-q190-v1.5`):** Replaces `Catapult` as the sole privileged OS launcher (`346/346` JUnit tests passing), featuring 4 dark themes, live Q190 hardware/Wi-Fi telemetry, Open-Apps Manager, Quick Settings, and native M5 Air Mouse (`620a:0407`) support.
- **Hybrid UEFI (GPT) + Legacy BIOS (MBR) Boot & Installers:** Trimmed Early Intel CPU Microcode CPIO (`0x206a7` & `0x306a9`), native `/dev/fb0` graphical splash (`q190-fbsplash`), non-hanging 3-second GRUB2 Obsidian theme, German Fast TUI installer & patched Calamares graphical installer.

---

## Real Bare-Metal Wi-Fi Benchmarks (Lenovo IdeaCentre Q190)

| Benchmark | Stock LineageOS 21 (`RTL8188EE`) | Q190 v1.5 Internal (`5-Patch rtl8188ee`) | Q190 v1.5 External USB (`MT7601U` Auto-Switch) |
|---|---|---|---|
| **Gateway Ping / Loss** | `830 ms avg` (`40%` loss) | **`1.6–3.4 ms` (`0%` loss)** | **`2.5 ms` (`0%` loss)** |
| **Internet Download (Cloudflare)** | `0.2–1.0 Mbps` (stalls) | `5.2–6.6 Mbps` (`0` dups) | **`14.4–20.1 Mbps` (`2.51 MB/s`)** |
| **Pure LAN TCP Upload (`Q190 -> PC`)** | `2.05 Mbps` | **`18.41 Mbps` (9× faster)** | Full link speed |
| **Google Play Store Sign-In & Sync** | `SIGILL` crash / `87 s` timeouts | Stable (`0` crashes, `100–147 ms`) | **Instant (`21 ms` DNS, `119 ms` TTFB)** |

---

## Kernel Modifications & Options at a Glance

> Full technical breakdown, defconfig list, and exact byte offsets: **[docs/KERNEL_AND_DRIVERS.md](docs/KERNEL_AND_DRIVERS.md)**

- **Kernel Command Line (`GRUB2` / `BoardConfig.mk`):**
  ```text
  androidboot.hardware=lineage_x86_64_tv androidboot.selinux=enforcing intel_pstate=passive
  drm.vblankoffdelay=1 snd_hda_intel.index=0 snd_usb_audio.index=1 snd_hda_intel.power_save=0
  btusb.enable_autosuspend=n rtl8188ee.aspm=0 rtl8188ee.ips=0 rtl8188ee.fwlps=0
  rtl8188ee.swlps=0 rtl8188ee.swenc=1 audit_backlog_limit=4096
  ```
- **Kernel Driver Patches:**
  - `device/lenovo/q190_tv/kernel/patches/0001-rtl8188ee-q190-wifi-stability-and-ack-preamble-fix.patch` (5 bare-metal fixes; deterministic patched SHA-256 `6e8ad4df8f1bfb7df8f3f2bf8ad85bf06114b61589f7ddf381dfa050857ff478`).
  - Removed broken out-of-tree `updates/wl.ko` & `pcspkr.ko`, repaired 7 malformed `cifs` lines in `modules.softdep`, and regenerated `depmod` tables.
  - Prepended trimmed Early Intel CPU Microcode CPIO (`0x206a7 rev 0x2f` & `0x306a9 rev 0x21`) at byte 0 of `initrd.img`.
  - Remapped Android 14 `cgroups.json` / `task_profiles.json` for Linux 6.18 (`# CONFIG_MEMCG_V1 is not set`) and promoted `hwcomposer` & `c2-ffmpeg` into `cpuctl/top-app`.

---

## Project Layout

```text
├── bootable/aaropa/             # Hybrid UEFI+BIOS GRUB2 configs, Obsidian theme, TUI & Calamares installer
├── device/lenovo/q190_tv/       # Complete AOSP/LineageOS 21 device tree
│   ├── bootanimation/           # 1280x720@30fps dark-obsidian bootanimation.zip
│   ├── configs/                 # Truthful Intel Gen6/7 Codec2 XML & 17W thermald profile
│   ├── input/                   # M5 Dual-Mode 2.4G + BT 5.2 Air Mouse keylayout & IDC
│   ├── kernel/                  # q190_defconfig.fragment & 0001-rtl8188ee-*.patch
│   ├── native/                  # Zero-AVX C sources (q190-resmgrd, q190-sysopt, q190-fbsplash, q190-su)
│   ├── permissions/             # CleanYourTV privapp & default permission allowlists
│   ├── scripts/                 # hw-detect, wifi-mux, selfheal, audio, zram, root/boot/play/ota CLI tools
│   └── sepolicy/vendor/         # Audited Rounds 1-11 SELinux Enforcing CIL + file_contexts
├── docs/                        # Full architecture, kernel, SELinux, hardware, build & German install guides
├── keys/                        # Public RSA-4096 certificate (q190-release.x509.pem; private keys excluded)
├── local_manifests/             # Pinned LineageOS 21 TV x86_64 manifest overlay
├── packages/apps/CleanYourTV/   # Integrated Q190 TV OS Home shell (Java 17, 346 JUnit tests)
└── scripts/                     # build_q190_iso_repack.sh & build_aosp_full.sh
```

---

## Quick Start (Download, Install or Build)

- **Download Prebuilt Final ISO ([GitHub Release `v1.5`](https://github.com/ismail-almohammad/Q190-TV-OS/releases/tag/v1.5)):**
  Because GitHub Releases limits individual assets to 2 GiB, the verified `2.82 GiB` hybrid ISO is split into two parts (`partaa` + `partab`):
  ```powershell
  # Windows (PowerShell / CMD) — reassemble & verify SHA-256
  cmd /c copy /b Q190-TV-OS-v1.5-x86_64.iso.partaa+Q190-TV-OS-v1.5-x86_64.iso.partab Q190-TV-OS-v1.5-x86_64.iso
  Get-FileHash -Algorithm SHA256 .\Q190-TV-OS-v1.5-x86_64.iso
  ```
  ```bash
  # Linux / macOS — reassemble & verify SHA-256
  cat Q190-TV-OS-v1.5-x86_64.iso.part* > Q190-TV-OS-v1.5-x86_64.iso
  sha256sum -c Q190-TV-OS-v1.5-x86_64.iso.sha256sum
  ```
- **Install on Lenovo IdeaCentre Q190:** Follow **[docs/INSTALL_GUIDE_DE.md](docs/INSTALL_GUIDE_DE.md)** (flash `Q190-TV-OS-v1.5-x86_64.iso` in DD mode with Rufus / balenaEtcher / `dd`, disable Secure Boot, boot UEFI or Legacy BIOS, run *Schnell-Installer*).
- **Rebuild the ISO (Open-Source Only):**
  ```bash
  INCLUDE_GAPPS=0 bash scripts/build_q190_iso_repack.sh
  ```
- **Customize or Build Full AOSP:** See **[docs/BUILD_AND_MODIFY.md](docs/BUILD_AND_MODIFY.md)**.

---

## Final Release Verification (`v1.5`)

<!-- FINAL_RELEASE_META -->
- **ISO Filename:** `Q190-TV-OS-v1.5-x86_64.iso` (`3,026,776,064 bytes` / `2,886.6 MiB`, Hybrid UEFI GPT + Legacy BIOS MBR)
- **ISO SHA-256:** `387278805252aa570bd8c218e6434b41694b1dc263fd0468e595fad74905290d`
- **Live QEMU Exact Celeron 1017U ISA Verification (`avx=off, avx2=off, aes=off, rdrand=off`):**
  - `ro.q190.version = Q190 TV OS v1.5` · `getenforce = Enforcing` · **`0` SELinux AVCs**
  - `q190_resmgrd = running` · `q190_wifi_mux = running` · `selfheal = OK`
  - `CleanYourTV v3.8-q190-v1.5` (`versionCode 21`, `346/346` JUnit tests passed) sole default HOME
  - `com.android.vending` `49.2.23-31` (`armeabi-v7a`, `GET_APP_METADATA` + `READ_SYSTEM_GRAMMATICAL_GENDER` allowlisted) launched live with **`0` Tombstones** & **`0` `SIGILL`**
- **CleanYourTV APK:** `v3.8-q190-v1.5` (`628,429 B`, `SHA-256: 04e333953819399d1f7c1ca92c84187ef4e2a01871c85378f25515fdcada09ff`)
- **Native Zero-AVX Audit:** `q190-fbsplash`, `q190-sysopt`, `q190-resmgrd`, `q190-su` -> **`0` AVX/AVX2 instructions**
- **Patched `rtl8188ee.ko`:** `SHA-256: 6e8ad4df8f1bfb7df8f3f2bf8ad85bf06114b61589f7ddf381dfa050857ff478`
- **Android TV Play Store (Celeron 1017U Zero-AES-NI):** `com.android.vending` `49.2.23-31` (`armeabi-v7a`, `SHA-256: eb04c1b67259c3e702b16af8fcd9ab4c93edaba0d9c27f996de692faa436a57c`) + native `x86_64` GMS/GSF
