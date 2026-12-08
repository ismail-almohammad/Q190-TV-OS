# Hardware Support Matrix & Verified Bare-Metal Benchmarks

This matrix documents every subsystem of the **Lenovo IdeaCentre Q190** (`Machine Types 10115 / 6281`) with strict transparency: distinguishing features **bare-metal verified on a real Lenovo IdeaCentre Q190 (`Intel Celeron 1017U`, 8 GB DDR3, Intel HD Gen7, Realtek RTL8188EE + MediaTek MT7601U USB Wi-Fi, M5 2.4G Air Mouse)** from **QEMU-verified** and **architecturally unsupported** hardware limits.

---

## 1. Lenovo IdeaCentre Q190 CPU & ISA Matrix

All native Q190 binaries (`q190-fbsplash`, `q190-sysopt`, `q190-resmgrd`, `q190-su`) are compiled with `-march=x86-64-v2 -mno-avx -mno-avx2` and `objdump`-audited (`avx_ops = 0`).

| CPU Variant | Architecture | Cores / Threads | TDP | SSE4.2 | AES-NI | AVX1 | AVX2 | Q190 Profile | Verification Status |
|---|---|---|---|---|---|---|---|---|---|
| **Intel Celeron 1017U** | Ivy Bridge (Gen 7, 22 nm) | 2 / 2 @ 1.6 GHz | 17 W | Yes | **No** | **No** | **No** | `Q190-IVB-Celeron1017U` | **Bare-metal verified** (real Lenovo Q190 + exact QEMU ISA) |
| **Intel Celeron 887** | Sandy Bridge (Gen 6, 32 nm) | 2 / 2 @ 1.5 GHz | 17 W | Yes | No | No | No | `Q190-SNB-Celeron887` | QEMU `SandyBridge` (`avx=off,avx2=off`) verified |
| **Intel Celeron 1007U** | Ivy Bridge (Gen 7, 22 nm) | 2 / 2 @ 1.5 GHz | 17 W | Yes | No | No | No | `Q190-IVB-Celeron1007U` | Identical ISA to verified Celeron 1017U |
| **Intel Pentium 2117U / 2127U** | Ivy Bridge (Gen 7, 22 nm) | 2 / 2 @ 1.8–1.9 GHz | 17 W | Yes | No | No | No | `Q190-IVB-Pentium21x7U` | Identical ISA to verified Celeron 1017U |
| **Intel Core i3-2365M / i3-3217U** | Sandy / Ivy Bridge | 2 / 4 @ 1.4–1.8 GHz | 17 W | Yes | No | Yes | No | `Q190-SNB/IVB-Corei3` | QEMU `IvyBridge` (`avx=on,avx2=off`) verified |
| **AVX2 / Hardware Widevine L1** | — | — | — | — | — | — | — | — | **Not supported** (hardware limitation — never spoofed) |

---

## 2. Subsystem & Driver Verification Matrix

| Subsystem | Hardware / PCI-USB ID | Kernel Driver & Firmware | Q190 TV OS v1.5 Behavior | Status |
|---|---|---|---|---|
| **Intel HD Graphics (Gen 7 Ivy Bridge)** | `8086:0152/0156/0162/0166` | `i915`, Mesa `crocus`, `crocus_drv_video.so` (`i965` symlink) | Full OpenGL ES 3.2, `GRALLOC4_MINIGBM=1`, VA-API H.264/MPEG-2/VC-1, `sysfs_gpu` SELinux Enforcing, `hwcomposer@2.4` in `top-app` | **Bare-metal verified** |
| **Intel HD Graphics (Gen 6 Sandy Bridge)** | `8086:0102/0106/0112/0116/0122/0126` | `i915`, Mesa `crocus`, `vulkan.pastel.so` | Automatic sysfs PCI-ID Gen6 detection avoids `hasvk` crash; VA-API H.264 1080p60 | **Driver/policy verified** |
| **Safe-Graphics Fallback** | Any GPU / `HWACCEL=0 nomodeset` | Mesa `llvmpipe`, `hwcomposer@2.1-drmfb` | Automatic 3-failed-boot recovery via `q190-selfheal.sh` + GRUB 1-click entry | **QEMU & bare-metal verified** |
| **Internal Wi-Fi: Realtek RTL8188EE** | `10ec:8179` (Lenovo FRU `20200218`) | 5-patch `rtl8188ee.ko` (`6e8ad4df...`) + `rtl8188efw.bin.zst` | Fixed `MAIN_ANT` (`PIN01`), `0x66a &= 0xFD`, FW hardware RA, `aspm=0 ips=0 fwlps=0 swlps=0 swenc=1`, `power_save=off` | **Bare-metal verified** |
| **External USB Wi-Fi (Auto-Priority)** | Tested: MediaTek `MT7601U` (`148f:7601`); supports 25+ USB chips (`mt76*u`, `rtw88_*u`, `rtw89_*u`, `rtl8xxxu`, `ath9k_htc`) | Mainline Linux 6.18 modules + `/vendor/firmware/` + `q190-wifi-mux.sh` | Automatically claims `wlan0` on boot & hotplug (`~7 s`); unplugging falls back automatically to internal `rtl8188ee` (`~9 s`), 0 SELinux AVCs | **Bare-metal verified** |
| **Internal Wi-Fi: Broadcom BCM4313 / RTL8188CE** | `14e4:4727` (FRU `20002505`), `10ec:8176` (FRU `11200352`) | Mainline `brcmsmac.ko` (`wl.ko` deleted!), `rtl8192ce.ko` | Zero tainted `wl.ko` wildcard hijacking; firmware bundled & `depmod` rebuilt | **Image-verified** |
| **Gigabit Ethernet** | Realtek RTL8111F-CG (`10ec:8168`) | `r8169.ko` + `rtl_nic/rtl8168f-*.fw.zst` | Full Gigabit LAN, `fq_codel`, 16 MB TCP buffers | **Driver & QEMU `e1000` verified** |
| **USB Bluetooth 5.0 / 5.2** | Realtek `RTL8761B/BU/CU`, Intel, Broadcom | `btusb`, `btrtl`, `btintel`, `btbcm` + `rtl_bt/*` | `btusb.enable_autosuspend=n`, `uhid` group, clean no-HCI dynamic bind-mount masking (0 BT crashes without dongle) | **Bare-metal (no-HCI) & policy verified** |
| **M5 Dual-Mode 2.4G + BT 5.2 Air Mouse** | `620a:0407` (`XING WEI 2.4G USB`) + BLE HOGP | `Vendor_620a_Product_0407.kl/.idc`, `M5.kl/.idc`, `Generic.kl`, `Q190AirMouseCompat.java` | D-Pad, Home, Back, Menu, ESC/Right-click -> Back, hover-to-focus, 58-key QWERTY, zero USB autosuspend | **Bare-metal verified** |
| **Audio (HDMI + ALC662 + S/PDIF)** | Intel Panther Point HDMI + Realtek ALC662 | `snd_hda_intel.index=0`, `snd_usb_audio.index=1`, `power_save=0` | USB remotes never hijack Card 0; `q190-audio-setup.sh` unmutes all `IEC958` indices | **Bare-metal & QEMU verified** |
| **8 GB DDR3 + 2 GB LZ4 ZRAM + SATA SSD** | 8192 MB DDR3, Intel HM70/HM76 AHCI | `ro.config.low_ram=false`, MGLRU, `q190-resmgrd`, A/B `bootctl` | Installed UEFI-GPT SSD boots cleanly into Slot `_a` with `bootctl` `1/1`, 0 `vendor.boot-hal-1-2` errors | **Bare-metal & QEMU verified** |
| **Google Play Store + GMS (Celeron 1017U)** | Native `x86_64` GMS+GSF + `armeabi-v7a` Android TV `Tubesky` `49.2.23` | `q190-install-gapps.sh`, `q190-play-cert`, `libhoudini` (timebomb patched) | Account sign-in, Google Play sync (`HTTP 200`), app search & install — **0 `SIGILL`, 0 Tombstones** | **Bare-metal verified** |

---

## 3. Real Bare-Metal Wi-Fi Benchmarks (Lenovo IdeaCentre Q190)

Measured directly on the real Lenovo IdeaCentre Q190 (2.4 GHz Wi-Fi 6 AP, Channel 11, `-50 dBm`, SELinux **Enforcing**):

| Metric | Stock LineageOS 21 (`RTL8188EE`, HW AntDiv + PS on) | Q190 v1.5 Internal (`5-Patch rtl8188ee.ko` + `PS off`) | Q190 v1.5 External USB (`MT7601U` via `q190-wifi-mux`) | Improvement |
|---|---|---|---|---|
| **Gateway Ping (Router)** | `830 ms avg` (spikes `1,388 ms`), **`40%` loss** | **`1.6–3.4 ms avg`**, **`0%` loss** | **`2.5 ms avg`**, **`0%` loss** | **~300× lower latency, 0% loss** |
| **Internet Download (Cloudflare 5–10 MB)** | `0.2–1.0 Mbps` (`28–120 KB/s`, stalls) | `5.2–6.6 Mbps` (`650–823 KB/s`, `0` dups) | **`14.4–20.1 Mbps` (`2.51 MB/s`, `1.99 s`)** | **Up to 20× faster than stock (6× vs internal)** |
| **Pure LAN TCP Upload (`Q190 -> PC`)** | `2.05 Mbps` (`250 KB/s`) | **`18.41 Mbps` (`2.25 MB/s`)** | Full link rate | **9× faster internal TX** |
| **Google Play CDN (`TTFB` / Icons)** | `87 s` timeouts / `UnknownHostException` | `100–147 ms` | **DNS `21 ms`, HTTPS `45 ms`, TTFB `119 ms`** | **Instant Play Store UI** |
| **Hotplug Switchover (Unplug / Re-plug)** | Manual reboot required / Wi-Fi dead | — | **Unplug -> Internal: `~9 s` · Re-plug -> USB: `~7 s`** | **Fully automatic, 0 AVCs** |

---

## 4. Static & Automated Verification Summary (v1.5 Final)

- **Native C Binaries (`objdump` Audit):** `q190-fbsplash` (`58,560 B`), `q190-sysopt` (`54,464 B`), `q190-resmgrd` (`95,448 B`), `q190-su` (`50,872 B`) — all **`avx_ops = 0`**.
- **CleanYourTV (`v3.8-q190-v1.5`, `versionCode 21`):** **`346 / 346` JUnit tests passed** (`0` failures, `0` errors), RSA-4096 signed (`628,429 B`).
- **Patched `rtl8188ee.ko`:** Deterministic SHA-256 `6e8ad4df8f1bfb7df8f3f2bf8ad85bf06114b61589f7ddf381dfa050857ff478`.
- **SELinux Policy (`secilc`):** Android 14 `precompiled_sepolicy` v30 (Rounds 1–11), **`0` `neverallow` violations**.
- **QEMU Exact Celeron 1017U ISA Verification (`avx=off,avx2=off,aes=off,rdrand=off`):** Verified live boot of the final `Q190-TV-OS-v1.5-x86_64.iso` (see [README.md](../README.md) for final ISO SHA-256 & verification results).
