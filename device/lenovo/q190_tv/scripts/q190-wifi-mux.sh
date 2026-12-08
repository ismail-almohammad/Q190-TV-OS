#!/system/bin/sh
# Q190 TV OS v1.5 - Dual-WiFi Auto-Switcher (External USB Wi-Fi priority, automatic Internal fallback)
# Supports ANY Linux-supported USB Wi-Fi adapter (mt7601u, mt76/mt7921u, rtw88, rtw89, rtl8xxxu, ath9k_htc, etc.)

export PATH=/system/bin:/vendor/bin:/system/xbin

DIAG_DIR="/data/misc/q190"
LOG_FILE="$DIAG_DIR/wifi-mux.log"
PID_FILE="$DIAG_DIR/wifi-mux.pid"
TAG="Q190-WIFI-MUX"

log_msg() {
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "boot")
    if [ -d "$DIAG_DIR" ]; then
        echo "[$ts] $1" >> "$LOG_FILE" 2>/dev/null || true
        if [ -f "$LOG_FILE" ] && [ "$(wc -l < "$LOG_FILE" 2>/dev/null || echo 0)" -gt 250 ]; then
            tail -n 120 "$LOG_FILE" > "${LOG_FILE}.tmp" 2>/dev/null && mv "${LOG_FILE}.tmp" "$LOG_FILE" 2>/dev/null || true
        fi
    fi
    log -t "$TAG" -p i "$1" 2>/dev/null || true
}

is_wifi_sta_iface() {
    local n="$1"
    [ -d "/sys/class/net/$n/wireless" ] || return 1
    [ -L "/sys/class/net/$n/device" ] || return 1
    case "$n" in
        mon*|p2p*|ap*|dummy*) return 1 ;;
    esac
    return 0
}

is_usb_iface() {
    local devpath
    devpath=$(readlink -f "/sys/class/net/$1/device" 2>/dev/null)
    case "$devpath" in
        */usb*) return 0 ;;
        *) return 1 ;;
    esac
}

get_iface_drv() {
    basename "$(readlink "/sys/class/net/$1/device/driver" 2>/dev/null)" 2>/dev/null || echo "unknown"
}

disable_usb_autosuspend_for() {
    local devpath parent
    devpath=$(readlink -f "/sys/class/net/$1/device" 2>/dev/null)
    parent="${devpath%/*}"
    [ -w "$parent/power/control" ] && echo on > "$parent/power/control" 2>/dev/null || true
}

tune_active_wlan0() {
    local mode="$1"
    local drv
    [ -d /sys/class/net/wlan0 ] || return 0
    drv=$(get_iface_drv wlan0)
    [ "$mode" = "USB external" ] && disable_usb_autosuspend_for wlan0
    iw dev wlan0 set power_save off >/dev/null 2>&1 || true
    setprop vendor.q190.wifi.driver "$drv ($mode, power_save=off)" 2>/dev/null || true
}

wifi_was_enabled() {
    local st
    st=$(settings get global wifi_on 2>/dev/null || echo "1")
    [ "$st" != "0" ]
}

stop_android_wifi() {
    svc wifi disable >/dev/null 2>&1 || true
    local i=0
    while [ "$i" -lt 10 ]; do
        [ "$(getprop init.svc.wpa_supplicant 2>/dev/null)" != "running" ] && break
        sleep 0.5
        i=$((i + 1))
    done
    sleep 0.8
}

start_android_wifi_and_tune() {
    local mode="$1"
    local drv
    drv=$(get_iface_drv wlan0)
    setprop vendor.q190.wifi.driver "$drv ($mode, power_save=off)" 2>/dev/null || true
    sleep 0.4
    svc wifi enable >/dev/null 2>&1 || true
    local i=0
    local retried=0
    while [ "$i" -lt 18 ]; do
        sleep 0.5
        if [ "$(getprop init.svc.wpa_supplicant 2>/dev/null)" = "running" ]; then
            if [ -d /sys/class/net/wlan0 ]; then
                iw dev wlan0 set power_save off >/dev/null 2>&1 || true
            fi
            break
        fi
        if [ "$i" -eq 8 ] && [ "$retried" = "0" ]; then
            retried=1
            log_msg "wpa_supplicant not up yet after 4s, retrying svc wifi enable"
            svc wifi enable >/dev/null 2>&1 || true
        fi
        i=$((i + 1))
    done
}

find_ifaces() {
    USB_IF=""
    INT_IF=""
    WLAN0_KIND="none"
    local d n
    for d in /sys/class/net/*; do
        [ -d "$d" ] || continue
        n="${d##*/}"
        is_wifi_sta_iface "$n" || continue
        if is_usb_iface "$n"; then
            if [ "$n" = "wlan0" ]; then
                WLAN0_KIND="usb"
            else
                [ -z "$USB_IF" ] && USB_IF="$n"
            fi
        else
            if [ "$n" = "wlan0" ]; then
                WLAN0_KIND="int"
            else
                [ -z "$INT_IF" ] && INT_IF="$n"
            fi
        fi
    done
}

reconcile_once() {
    local allow_bounce="$1"
    local err=""
    find_ifaces

    # Case A: External USB is already wlan0, internal appeared as wlan1 -> tuck internal away cleanly without bouncing wlan0
    if [ "$WLAN0_KIND" = "usb" ] && [ -n "$INT_IF" ] && [ "$INT_IF" != "wlan_int" ]; then
        log_msg "USB active on wlan0 ($(get_iface_drv wlan0)); renaming internal $INT_IF -> wlan_int"
        ip link set "$INT_IF" down >/dev/null 2>&1 || true
        err=$(ip link set "$INT_IF" name wlan_int 2>&1)
        if [ $? -eq 0 ]; then
            tune_active_wlan0 "USB external"
            log_msg "Renamed internal $INT_IF -> wlan_int cleanly"
            return 0
        else
            log_msg "WARN: failed to rename internal $INT_IF -> wlan_int: $err (backing off 15s)"
            [ "$allow_bounce" = "1" ] && sleep 15
            return 1
        fi
    fi

    # Case B: Internal is wlan0, external USB Wi-Fi present -> promote USB to wlan0!
    if [ "$WLAN0_KIND" = "int" ] && [ -n "$USB_IF" ]; then
        local ext_drv int_drv had_wifi=0
        ext_drv=$(get_iface_drv "$USB_IF")
        int_drv=$(get_iface_drv wlan0)
        log_msg "External USB Wi-Fi detected ($USB_IF, drv=$ext_drv) while internal ($int_drv) on wlan0 -> promoting"
        if [ "$allow_bounce" = "1" ]; then
            sleep 1
            [ -d "/sys/class/net/$USB_IF" ] || { log_msg "USB iface $USB_IF vanished during debounce, aborting"; return 0; }
            if wifi_was_enabled; then
                had_wifi=1
                stop_android_wifi
            fi
        fi

        ip link set wlan0 down >/dev/null 2>&1 || true
        ip link set "$USB_IF" down >/dev/null 2>&1 || true

        if [ -d /sys/class/net/wlan_int ]; then
            ip link set wlan_int down >/dev/null 2>&1 || true
            ip link set wlan_int name wlan_int_old >/dev/null 2>&1 || true
        fi

        err=$(ip link set wlan0 name wlan_int 2>&1)
        if [ $? -eq 0 ]; then
            err=$(ip link set "$USB_IF" name wlan0 2>&1)
            if [ $? -eq 0 ]; then
                tune_active_wlan0 "USB external"
                log_msg "SWITCHED TO EXTERNAL USB: wlan0=$ext_drv, wlan_int=$int_drv"
                [ "$had_wifi" = "1" ] && start_android_wifi_and_tune "USB external"
                return 0
            else
                log_msg "WARN: $USB_IF rename failed ($err), restoring wlan_int -> wlan0"
                ip link set wlan_int name wlan0 >/dev/null 2>&1 || true
                [ "$had_wifi" = "1" ] && start_android_wifi_and_tune "internal"
                return 1
            fi
        else
            log_msg "ERR: failed to rename wlan0 -> wlan_int: $err"
            [ "$had_wifi" = "1" ] && start_android_wifi_and_tune "internal"
            [ "$allow_bounce" = "1" ] && sleep 10
            return 1
        fi
    fi

    # Case C: wlan0 vanished (external USB unplugged!) -> promote another USB or fallback to internal wlan_int!
    if [ "$WLAN0_KIND" = "none" ]; then
        local target="" mode="" had_wifi=0
        if [ -n "$USB_IF" ]; then
            target="$USB_IF"
            mode="USB external"
        elif [ -n "$INT_IF" ]; then
            target="$INT_IF"
            mode="internal"
        else
            return 0
        fi
        log_msg "wlan0 missing -> promoting $target ($(get_iface_drv "$target"), $mode) to wlan0"
        if [ "$allow_bounce" = "1" ]; then
            sleep 0.6
            [ -d "/sys/class/net/$target" ] || return 0
            [ -d "/sys/class/net/wlan0" ] && return 0
            if wifi_was_enabled; then
                had_wifi=1
                stop_android_wifi
            fi
        fi

        ip link set "$target" down >/dev/null 2>&1 || true
        err=$(ip link set "$target" name wlan0 2>&1)
        if [ $? -eq 0 ]; then
            tune_active_wlan0 "$mode"
            log_msg "FALLBACK/PROMOTED: wlan0=$(get_iface_drv wlan0) ($mode)"
            [ "$had_wifi" = "1" ] && start_android_wifi_and_tune "$mode"
            return 0
        else
            log_msg "ERR: failed to promote $target -> wlan0: $err"
            [ "$allow_bounce" = "1" ] && sleep 10
            return 1
        fi
    fi

    return 0
}

if [ "$1" = "--once" ]; then
    reconcile_once 0
    exit $?
fi

mkdir -p "$DIAG_DIR" 2>/dev/null || true
if [ -f "$PID_FILE" ]; then
    OLD_PID=$(cat "$PID_FILE" 2>/dev/null)
    if [ -n "$OLD_PID" ] && [ "$OLD_PID" != "$$" ]; then
        kill "$OLD_PID" 2>/dev/null || true
    fi
fi
echo "$$" > "$PID_FILE" 2>/dev/null || true

log_msg "q190-wifi-mux daemon started (pid=$$, wlan0=$(get_iface_drv wlan0))"
reconcile_once 1

# Ensure active wlan0 gets power_save=off and USB autosuspend=off right after boot
find_ifaces
if [ "$WLAN0_KIND" = "usb" ]; then
    tune_active_wlan0 "USB external"
elif [ "$WLAN0_KIND" = "int" ]; then
    tune_active_wlan0 "internal"
fi

_ps_tick=0
while true; do
    sleep 1.5
    reconcile_once 1
    _ps_tick=$((_ps_tick + 1))
    if [ "$_ps_tick" -ge 10 ]; then
        _ps_tick=0
        if [ -d /sys/class/net/wlan0 ]; then
            if iw dev wlan0 get power_save 2>/dev/null | grep -qi 'Power save: on'; then
                iw dev wlan0 set power_save off >/dev/null 2>&1 || true
                log_msg "Re-applied power_save=off on wlan0 (prevented Android WifiService power-save stall)"
            fi
            if is_usb_iface wlan0; then
                disable_usb_autosuspend_for wlan0
            fi
        fi
    fi
done
