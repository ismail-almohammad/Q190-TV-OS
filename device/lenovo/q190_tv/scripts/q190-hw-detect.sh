#!/system/bin/sh
# Q190 TV OS v1.5 (Final) - Adaptive Hardware Profile, Native CPUID Tuning, Dual-WiFi & BT 5.2 Manager
# Uses native /vendor/bin/q190-sysopt (x86_64-v2, zero AVX2) for sub-5ms profiling,
# boot CPU performance boost -> schedutil handoff, early Dual-WiFi Auto-Switcher (--once),
# 5-patch RTL8188EE stability, zero wl.ko taint, toybox-safe mount -o bind no-BT suppression,
# USB HID/Audio/BT autosuspend guard, and HDA/DRM tuning.

LOG_TAG="Q190-HW"
DIAG_DIR="/data/misc/q190"
HW_LOG="$DIAG_DIR/hw-profile.txt"
SYSOPT="/vendor/bin/q190-sysopt"

log_info() {
    /system/bin/log -t "$LOG_TAG" -p i "$1" 2>/dev/null || true
    echo "[Q190-HW] $1" > /dev/kmsg 2>/dev/null || true
}

set_prop() {
    setprop "$1" "$2" 2>/dev/null || true
}

set_ro_prop() {
    [ -z "$(getprop "$1" 2>/dev/null)" ] && setprop "$1" "$2" 2>/dev/null || true
}

modprobe_if_needed() {
    local mod="$1"
    shift
    local norm
    norm=$(echo "$mod" | tr '-' '_')
    [ -d "/sys/module/$norm" ] && return 0
    modprobe "$mod" "$@" 2>/dev/null || true
}

# Strict USB Bluetooth HCI check: Class=e0 (Wireless), SubClass=01 (RF), Protocol=01 (Bluetooth)
# Prevents false matches on USB RNDIS phone tethering (e0/01/03)!
has_bt_hardware() {
    if ls /sys/class/bluetooth/hci* >/dev/null 2>&1; then
        return 0
    fi
    local ifc cls sub proto
    for ifc in /sys/bus/usb/devices/*:*; do
        [ -r "$ifc/bInterfaceClass" ] || continue
        cls=$(cat "$ifc/bInterfaceClass" 2>/dev/null)
        [ "$cls" = "e0" ] || continue
        sub=$(cat "$ifc/bInterfaceSubClass" 2>/dev/null)
        proto=$(cat "$ifc/bInterfaceProtocol" 2>/dev/null)
        if [ "$sub" = "01" ] && [ "$proto" = "01" ]; then
            return 0
        fi
    done
    return 1
}

run_early() {
    # Temporary boot-time CPU boost (1.60 GHz max on Celeron 1017U) -> switches to schedutil at boot_completed
    for gov in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        [ -w "$gov" ] && echo performance > "$gov" 2>/dev/null || true
    done

    # Load Intel package thermal & RAPL modules EARLY (before thermal-daemon starts!)
    modprobe_if_needed x86_pkg_temp_thermal
    modprobe_if_needed intel_rapl_msr
    if grep -qw mwait /proc/cpuinfo 2>/dev/null; then
        modprobe_if_needed intel_powerclamp
    fi

    local probe_out=""
    if [ -x "$SYSOPT" ]; then
        probe_out=$("$SYSOPT" --tune-early 2>/dev/null)
    fi

    local cpu_model="" cpu_profile="Q190-Adaptive-x86_64" cpu_threads="2" cpu_ucode="unknown" cpu_isa=""
    local gpu_gen="0" gpu_model="Generic Graphics" vaapi="software (FFmpeg/Codec2)"
    local eth_chip="none" wifi_chip="none" st_type="Unknown" st_sched="default"

    IFS='
'
    for line in $probe_out; do
        case "$line" in
            CPU_MODEL=*)     cpu_model="${line#*=}" ;;
            CPU_PROFILE=*)   cpu_profile="${line#*=}" ;;
            CPU_THREADS=*)   cpu_threads="${line#*=}" ;;
            CPU_MICROCODE=*) cpu_ucode="${line#*=}" ;;
            CPU_ISA=*)       cpu_isa="${line#*=}" ;;
            GPU_GEN=*)       gpu_gen="${line#*=}" ;;
            GPU_MODEL=*)     gpu_model="${line#*=}" ;;
            VAAPI_DRIVER=*)  vaapi="${line#*=}" ;;
            ETH_CHIP=*)      eth_chip="${line#*=}" ;;
            WIFI_CHIP=*)     wifi_chip="${line#*=}" ;;
            STORAGE_TYPE=*)  st_type="${line#*=}" ;;
            STORAGE_SCHED=*) st_sched="${line#*=}" ;;
        esac
    done
    unset IFS

    set_ro_prop ro.q190.cpu.model "${cpu_model:-Unknown x86_64}"
    set_ro_prop ro.q190.cpu.cores "$cpu_threads"
    set_ro_prop ro.q190.cpu.isa "${cpu_isa:-sse4.2=yes,avx2=no}"
    set_ro_prop ro.q190.cpu.microcode "$cpu_ucode"
    set_ro_prop ro.q190.hw.profile "$cpu_profile"
    set_ro_prop ro.q190.gpu.gen "$gpu_gen"
    set_ro_prop ro.q190.gpu.model "$gpu_model"
    set_ro_prop ro.q190.vaapi.driver "$vaapi"
    [ "$eth_chip" != "none" ] && set_ro_prop ro.q190.eth.chip "$eth_chip"
    [ "$wifi_chip" != "none" ] && set_ro_prop ro.q190.wifi.chip "$wifi_chip"
    set_prop vendor.q190.storage.type "$st_type"
    set_prop vendor.q190.storage.scheduler "$st_sched"
    set_ro_prop ro.q190.storage.type "$st_type"
    set_ro_prop ro.q190.storage.scheduler "$st_sched"

    # Disable USB autosuspend immediately on boot for HID receivers (M5 2.4G XING WEI 620a:0407), USB Audio & BT dongles
    for ifc in /sys/bus/usb/devices/*:*/bInterfaceClass; do
        [ -r "$ifc" ] || continue
        cls=$(cat "$ifc" 2>/dev/null)
        if [ "$cls" = "03" ] || [ "$cls" = "e0" ] || [ "$cls" = "01" ]; then
            devdir="${ifc%:*/*}"
            [ -w "$devdir/power/control" ] && echo "on" > "$devdir/power/control" 2>/dev/null || true
            [ -w "$devdir/power/wakeup" ] && echo "enabled" > "$devdir/power/wakeup" 2>/dev/null || true
        fi
    done

    # Configure Intel Gen6/Gen7 GPU + True Zero-Copy VA-API DRM PRIME (or clean software fallback)
    if grep -q 'HWACCEL=0' /proc/cmdline 2>/dev/null; then
        set_prop media.sf.hwaccel 0
        set_prop debug.ffmpeg-codec2.hwaccel.drm 0
        set_prop vendor.q190.vaapi.drm "disabled (Safe-Graphics)"
    elif [ "$gpu_gen" = "6" ]; then
        set_prop vendor.hwc.drm.avoid_using_alpha_bits_for_framebuffer 1
        set_prop vendor.hwc.drm.disable_planes 1
        set_ro_prop ro.opengles.version 196608
        set_ro_prop ro.hardware.vulkan pastel
        set_prop debug.renderengine.backend skiaglthreaded
        set_prop media.sf.hwaccel 1
        set_prop debug.ffmpeg-codec2.hwaccel.drm 1
        set_prop persist.ffmpeg-codec2.pixel_format YUV_420
        set_prop vendor.q190.vaapi.drm "enabled (Gen6 crocus/i965 DRM-PRIME)"
    elif [ "$gpu_gen" = "7" ]; then
        set_prop vendor.hwc.drm.avoid_using_alpha_bits_for_framebuffer 1
        set_prop vendor.hwc.drm.disable_planes 1
        set_ro_prop ro.opengles.version 196608
        set_prop debug.renderengine.backend skiaglthreaded
        set_prop media.sf.hwaccel 1
        set_prop debug.ffmpeg-codec2.hwaccel.drm 1
        set_prop persist.ffmpeg-codec2.pixel_format YUV_420
        set_prop vendor.q190.vaapi.drm "enabled (Gen7 crocus/i965 DRM-PRIME)"
    elif [ "$gpu_gen" = "9" ]; then
        set_prop media.sf.hwaccel 1
        set_prop debug.ffmpeg-codec2.hwaccel.drm 1
        set_prop vendor.q190.vaapi.drm "enabled (Gen8+ iHD)"
    else
        set_prop media.sf.hwaccel 0
        set_prop debug.ffmpeg-codec2.hwaccel.drm 0
        set_prop vendor.q190.vaapi.drm "software (no Intel i915)"
    fi

    # Pre-check Bluetooth HCI / USB BT dongle early (on post-fs, BEFORE system_server starts!)
    # CRITICAL: Android toybox mount requires '-o bind' (NOT GNU '--bind'!).
    # If NO BT hardware exists at boot, mask BT feature XMLs so BluetoothManagerService doesn't
    # SIGABRT crash-loop in HciHalHidl. Any USB BT 5.2 dongle attached at boot keeps full BT 5.2 active!
    if has_bt_hardware; then
        modprobe_if_needed btusb
        modprobe_if_needed btrtl
        modprobe_if_needed btintel
        modprobe_if_needed btbcm
        set_prop vendor.q190.bt.state "ready (HCI/USB-BT detected)"
    else
        if [ -f /vendor/etc/q190_no_bt_perm.xml ]; then
            if [ -x "$SYSOPT" ]; then
                "$SYSOPT" --bind-mount /vendor/etc/q190_no_bt_perm.xml /vendor/etc/permissions/android.hardware.bluetooth.xml 2>/dev/null || true
                "$SYSOPT" --bind-mount /vendor/etc/q190_no_bt_perm.xml /vendor/etc/permissions/android.hardware.bluetooth_le.xml 2>/dev/null || true
            else
                mount -o bind /vendor/etc/q190_no_bt_perm.xml /vendor/etc/permissions/android.hardware.bluetooth.xml 2>/dev/null || true
                mount -o bind /vendor/etc/q190_no_bt_perm.xml /vendor/etc/permissions/android.hardware.bluetooth_le.xml 2>/dev/null || true
            fi
        fi
        stop vendor.bluetooth-default 2>/dev/null || true
        set_prop vendor.q190.bt.state "standby (no BT hardware at boot; plug USB BT dongle)"
    fi

    # Early Dual-WiFi Auto-Switcher (prioritize external USB Wi-Fi as wlan0 before WifiManager starts)
    if [ -x /vendor/bin/q190-wifi-mux.sh ]; then
        /system/bin/sh /vendor/bin/q190-wifi-mux.sh --once 2>/dev/null || true
    fi

    # Export active boot display mode (verbose debug vs silent Smart-TV boot)
    if grep -q 'Q190_SPLASH=1' /proc/cmdline 2>/dev/null; then
        set_prop vendor.q190.boot.mode "silent (Stiller TV-Start)"
    else
        set_prop vendor.q190.boot.mode "verbose (Boot-Ausgabe sichtbar)"
    fi

    log_info "Profile=$cpu_profile | CPU=$cpu_model ($cpu_threads thr, ucode=$cpu_ucode) | GPU=$gpu_model (Gen=$gpu_gen)"
}

setup_wlan_drivers() {
    local wifi_chip active_drv=""
    wifi_chip=$(getprop ro.q190.wifi.chip 2>/dev/null || true)

    # Unblock rfkill for WLAN & Bluetooth cleanly
    for rk in /sys/class/rfkill/rfkill*; do
        [ -r "$rk/type" ] || continue
        local rkt
        rkt=$(cat "$rk/type" 2>/dev/null)
        if [ "$rkt" = "wlan" ] || [ "$rkt" = "bluetooth" ]; then
            [ -w "$rk/state" ] && echo 1 > "$rk/state" 2>/dev/null || true
        fi
    done

    # Load exact Lenovo Q190 PCI WLAN driver with power-save/ASPM disabled (never load broken wl.ko!)
    case "$wifi_chip" in
        *BCM4313*)
            if [ ! -d /sys/class/net/wlan0 ]; then
                modprobe_if_needed bcma
                modprobe_if_needed brcmsmac
            fi
            ;;
        *RTL8188EE*)
            modprobe_if_needed rtl8188ee aspm=0 ips=0 fwlps=0 swlps=0 swenc=1
            ;;
        *RTL8188CE*)
            modprobe_if_needed rtl8192ce ips=0 fwlps=0 swenc=1
            ;;
        *AR9xxx*)
            modprobe_if_needed ath9k ps_enable=0
            ;;
        *Intel*)
            modprobe_if_needed iwlwifi power_save=0
            ;;
    esac

    # Disable aggressive driver power saving on already-loaded Realtek/Intel/RTW88 modules
    for p in \
        /sys/module/rtl8188ee/parameters/ips \
        /sys/module/rtl8188ee/parameters/fwlps \
        /sys/module/rtl8188ee/parameters/swlps \
        /sys/module/rtl8192ce/parameters/ips \
        /sys/module/rtl8192ce/parameters/fwlps \
        /sys/module/iwlwifi/parameters/power_save \
        /sys/module/iwlmvm/parameters/power_scheme; do
        [ -w "$p" ] && echo 0 > "$p" 2>/dev/null || true
    done
    [ -w /sys/module/rtw88_core/parameters/disable_lps_deep ] && echo Y > /sys/module/rtw88_core/parameters/disable_lps_deep 2>/dev/null || true
    [ -w /sys/module/rtw88_pci/parameters/disable_aspm ] && echo Y > /sys/module/rtw88_pci/parameters/disable_aspm 2>/dev/null || true

    # Turn off nl80211 Wi-Fi power_save on wlan0 if present (prevents 6 MBit/s stalls & IPTV buffering)
    if [ -d /sys/class/net/wlan0 ]; then
        active_drv=$(basename "$(readlink /sys/class/net/wlan0/device/driver 2>/dev/null)" 2>/dev/null || echo "wlan0")
        if command -v iw >/dev/null 2>&1; then
            iw dev wlan0 set power_save off 2>/dev/null || true
        fi
        case "$(getprop vendor.q190.wifi.driver 2>/dev/null)" in
            *"USB external"*|*"internal"*) ;;
            *) set_prop vendor.q190.wifi.driver "$active_drv (power_save=off, aspm=0)" ;;
        esac
        log_info "WLAN active on wlan0 via driver '$active_drv' (power_save=off)"
    else
        set_prop vendor.q190.wifi.driver "${wifi_chip:-none (Ethernet / USB-WLAN ready)}"
    fi
}

load_optional_modules() {
    local eth_chip
    eth_chip=$(getprop ro.q190.eth.chip 2>/dev/null || true)
    case "$eth_chip" in *RTL8111F*) modprobe_if_needed r8169 ;; esac

    setup_wlan_drivers

    if has_bt_hardware; then
        modprobe_if_needed btusb
        modprobe_if_needed btrtl
        modprobe_if_needed btintel
        modprobe_if_needed btbcm
    fi
    if grep -qs '0x10ec' /sys/bus/pci/devices/*/vendor 2>/dev/null; then
        modprobe_if_needed rtsx_pci_sdmmc
    fi
    # Re-balance IRQs after rtl_pci / r8169 drivers have registered their interrupt lines
    [ -x "$SYSOPT" ] && "$SYSOPT" --tune-irqs 2>/dev/null || true
}

restore_persistent_adb_port() {
    local ap
    ap=$(getprop persist.adb.tcp.port 2>/dev/null || true)
    case "$ap" in
        ''|*[!0-9]*) return 0 ;;
    esac
    if [ "$ap" -ge 1024 ] && [ "$ap" -le 65535 ]; then
        if [ "$(getprop service.adb.tcp.port 2>/dev/null)" != "$ap" ]; then
            setprop service.adb.tcp.port "$ap" 2>/dev/null || true
            stop adbd 2>/dev/null || true
            start adbd 2>/dev/null || true
            log_info "Restored persistent Network ADB on port $ap"
        fi
    fi
}

tune_cpu_governor() {
    if [ ! -d /sys/devices/system/cpu/cpu0/cpufreq ]; then
        modprobe_if_needed acpi-cpufreq
    fi
    local avail target_gov=""
    if [ -f /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors ]; then
        avail=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors 2>/dev/null)
        for g in schedutil ondemand powersave performance; do
            case " $avail " in
                *" $g "*) target_gov="$g"; break ;;
            esac
        done
    fi
    if [ -n "$target_gov" ]; then
        for gov in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
            [ -w "$gov" ] && echo "$target_gov" > "$gov" 2>/dev/null || true
        done
        set_prop vendor.q190.cpu.governor "$target_gov"
        log_info "CPU governor set to $target_gov"
    fi
}

sync_bluetooth_state() {
    local has_hci="0" prev_hci="" state_file="$DIAG_DIR/.bt_hci_state"
    if ls /sys/class/bluetooth/hci* >/dev/null 2>&1; then
        has_hci="1"
    fi
    mkdir -p "$DIAG_DIR" 2>/dev/null || true
    [ -r "$state_file" ] && prev_hci=$(cat "$state_file" 2>/dev/null || true)
    if [ "$has_hci" = "$prev_hci" ]; then
        return 0
    fi
    echo "$has_hci" > "$state_file" 2>/dev/null || true

    if [ "$has_hci" = "1" ]; then
        start vendor.bluetooth-default 2>/dev/null || true
        pm enable com.android.bluetooth >/dev/null 2>&1 || true
        if grep -q 'android\.hardware\.bluetooth\.xml' /proc/mounts 2>/dev/null; then
            if [ -x "$SYSOPT" ]; then
                "$SYSOPT" --umount /vendor/etc/permissions/android.hardware.bluetooth.xml 2>/dev/null || true
                "$SYSOPT" --umount /vendor/etc/permissions/android.hardware.bluetooth_le.xml 2>/dev/null || true
            else
                umount /vendor/etc/permissions/android.hardware.bluetooth.xml 2>/dev/null || true
                umount /vendor/etc/permissions/android.hardware.bluetooth_le.xml 2>/dev/null || true
            fi
            set_prop vendor.q190.bt.state "USB-BT erkannt (Neustart fuer volle Aktivierung)"
            log_info "USB Bluetooth HCI hotplugged after no-BT boot -> reboot to activate Android BT feature"
        else
            set_prop vendor.q190.bt.state "enabled (HCI active · BLE 5.2 ready)"
            log_info "Bluetooth HCI detected -> BLE 5.2 active"
        fi
    else
        # Do NOT call 'pm disable com.android.bluetooth' (breaks next boot when a USB BT dongle is plugged in;
        # feature XML masking at post-fs already prevents HciHalHidl crash-loop cleanly!)
        if [ "$(settings get global bluetooth_on 2>/dev/null)" != "0" ]; then
            settings put global bluetooth_on 0 >/dev/null 2>&1 || true
        fi
        set_prop vendor.q190.bt.state "standby (no BT hardware at boot; plug USB BT dongle)"
    fi
}

case "$1" in
    early)
        run_early
        ;;
    bt-sync)
        if has_bt_hardware; then
            modprobe_if_needed btusb
            modprobe_if_needed btrtl
            modprobe_if_needed btintel
            modprobe_if_needed btbcm
        fi
        sync_bluetooth_state
        ;;
    bootcomplete-all)
        tune_cpu_governor
        mkdir -p "$DIAG_DIR" 2>/dev/null || true
        [ -x "$SYSOPT" ] && "$SYSOPT" --report "$HW_LOG" 2>/dev/null || true
        /system/bin/sh /vendor/bin/q190-audio-setup.sh auto
        /system/bin/sh /vendor/bin/q190-selfheal.sh bootcomplete
        load_optional_modules
        sync_bluetooth_state
        restore_persistent_adb_port
        ;;
    bootcomplete|*)
        tune_cpu_governor
        sync_bluetooth_state
        mkdir -p "$DIAG_DIR" 2>/dev/null || true
        [ -x "$SYSOPT" ] && "$SYSOPT" --report "$HW_LOG" 2>/dev/null || true
        ;;
esac
exit 0
