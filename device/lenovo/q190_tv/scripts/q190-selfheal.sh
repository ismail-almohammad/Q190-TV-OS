#!/system/bin/sh
# Q190 TV OS v1.5 (Final) - Bounded Local Self-Diagnostics & Controlled Self-Healing Watchdog
# Fixes v1.2 bugs:
#  - Checks ALL /dev/dri/card[0-9] (never falsely trips when i915 is on card1 after simpledrm card0)
#  - Resets Safe-Graphics failure counter whenever graphics (SurfaceFlinger + DRM) are healthy
#    so transient non-graphics warnings (THERMAL_HIGH, netd, etc.) NEVER disable Intel i915!
#  - Calls sync after resetting unhealthy_boot_count=0 so sudden TV power loss never loses the reset.

DIAG_DIR="/data/misc/q190"
DIAG_LOG="$DIAG_DIR/diag.log"
BOOT_CNT_FILE="$DIAG_DIR/unhealthy_boot_count"
SAFE_FLAG="$DIAG_DIR/safe_graphics.flag"
RETRY_DIR="$DIAG_DIR/retries"
MAX_SVC_RETRIES=3
LOG_TAG="Q190-SELFHEAL"

mkdir -p "$DIAG_DIR" "$RETRY_DIR" 2>/dev/null || true
chmod 0755 "$DIAG_DIR" 2>/dev/null || true

log_diag() {
    local msg
    msg="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null) [Q190-SELFHEAL] $1"
    echo "$msg" >> "$DIAG_LOG" 2>/dev/null || true
    chmod 0644 "$DIAG_LOG" 2>/dev/null || true
    /system/bin/log -t "$LOG_TAG" -p i "$1" 2>/dev/null || true
}

trim_log() {
    if [ -f "$DIAG_LOG" ] && [ "$(wc -l < "$DIAG_LOG" 2>/dev/null || echo 0)" -gt 500 ]; then
        tail -n 250 "$DIAG_LOG" > "${DIAG_LOG}.tmp" 2>/dev/null && mv "${DIAG_LOG}.tmp" "$DIAG_LOG" 2>/dev/null || true
    fi
}

bounded_restart_service() {
    local svc="$1"
    local rfile="$RETRY_DIR/${svc}.cnt"
    local cnt=0
    [ -f "$rfile" ] && cnt=$(cat "$rfile" 2>/dev/null || echo 0)
    case "$cnt" in *[!0-9]*|"") cnt=0 ;; esac
    if [ "$cnt" -ge "$MAX_SVC_RETRIES" ]; then
        log_diag "LIMIT: Service '$svc' reached max controlled restarts ($MAX_SVC_RETRIES) - skipping to prevent restart loop"
        return 1
    fi
    cnt=$((cnt + 1))
    echo "$cnt" > "$rfile" 2>/dev/null || true
    log_diag "HEAL: Controlled restart #$cnt/$MAX_SVC_RETRIES for service '$svc'"
    start "$svc" >/dev/null 2>&1 || true
    sleep 2
    [ "$(getprop "init.svc.${svc}" 2>/dev/null)" = "running" ]
}

detect_drm_card() {
    local c drv
    for c in /dev/dri/card[0-9]; do
        [ -c "$c" ] || continue
        drv=""
        local cname="${c##*/}"
        if [ -L "/sys/class/drm/${cname}/device/driver" ]; then
            drv=$(basename "$(readlink "/sys/class/drm/${cname}/device/driver" 2>/dev/null)" 2>/dev/null || true)
        elif [ -r "/sys/class/drm/${cname}/device/uevent" ]; then
            drv=$(grep '^DRIVER=' "/sys/class/drm/${cname}/device/uevent" 2>/dev/null | head -n1 | cut -d= -f2)
        fi
        case "$drv" in
            *simple*|"") continue ;;
            *) echo "${c} (${drv})"; return 0 ;;
        esac
    done
    for c in /dev/dri/card[0-9] /dev/dri/renderD128; do
        if [ -c "$c" ]; then
            echo "$c"
            return 0
        fi
    done
    return 1
}

early_boot_mark() {
    rm -rf "$RETRY_DIR"/* 2>/dev/null || true
    local cnt=0
    [ -f "$BOOT_CNT_FILE" ] && cnt=$(cat "$BOOT_CNT_FILE" 2>/dev/null || echo 0)
    case "$cnt" in *[!0-9]*|"") cnt=0 ;; esac
    cnt=$((cnt + 1))
    echo "$cnt" > "$BOOT_CNT_FILE" 2>/dev/null || true
    log_diag "Boot attempt #$cnt started"

    if [ "$cnt" -ge 3 ]; then
        log_diag "WARNING: $cnt consecutive incomplete/graphics-failed boots -> arming Safe-Graphics fallback"
        echo "1" > "$SAFE_FLAG" 2>/dev/null || true
        setprop vendor.q190.selfheal.status "SAFE_GRAPHICS_ARMED"
        [ -z "$(getprop ro.q190.selfheal.status 2>/dev/null)" ] && setprop ro.q190.selfheal.status "SAFE_GRAPHICS_ARMED" 2>/dev/null || true
        if grep -q ' /boot ' /proc/mounts 2>/dev/null && [ -d /boot/grub ] && [ -w /boot/grub ]; then
            echo 'set q190_safe_gfx="nomodeset HWACCEL=0"' > /boot/grub/q190_safe.cfg 2>/dev/null || true
            sync
        fi
    fi
}

check_thermal_safety() {
    local max_mc=0 t
    for z in /sys/class/thermal/thermal_zone*/temp; do
        [ -r "$z" ] || continue
        t=$(cat "$z" 2>/dev/null || echo 0)
        case "$t" in
            *[!0-9]*|"") continue ;;
        esac
        [ "$t" -gt "$max_mc" ] && [ "$t" -lt 130000 ] && max_mc="$t"
    done
    if [ "$max_mc" -ge 95000 ]; then
        log_diag "THERMAL WARN: Peak package temp ${max_mc} mC >= 95C; enforcing conservative powersave governor"
        for gov in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
            [ -w "$gov" ] && echo powersave > "$gov" 2>/dev/null || true
        done
        return 1
    fi
    return 0
}

verify_health_bootcomplete() {
    trim_log
    local issues=""
    local gfx_ok=1

    # 1. Core daemon health with bounded controlled self-healing (max 3 retries)
    for svc in surfaceflinger audioserver netd q190_resmgrd q190_wifi_mux; do
        if [ "$(getprop "init.svc.${svc}" 2>/dev/null)" != "running" ]; then
            log_diag "WARN: Core service '$svc' not running -> attempting controlled heal"
            if ! bounded_restart_service "$svc"; then
                issues="${issues}${svc}_DOWN "
                [ "$svc" = "surfaceflinger" ] && gfx_ok=0
            fi
        fi
    done

    # 2. CleanYourTV sole HOME launcher & Android TV provisioning + Issue #17 frame-rate-switch guard
    # ALWAYS mark device_provisioned / user_setup_complete / tv_user_setup_complete = 1 on boot
    # (required by Android TV Google Play Store TvMainActivity and TvSettings AddAccountWithTypeActivity!).
    settings put global device_provisioned 1 >/dev/null 2>&1 || true
    settings put secure user_setup_complete 1 >/dev/null 2>&1 || true
    settings put secure tv_user_setup_complete 1 >/dev/null 2>&1 || true
    settings put secure match_content_frame_rate 0 >/dev/null 2>&1 || true

    local home_ok=0 tries=0
    while [ "$tries" -lt 20 ]; do
        if pm path com.gathin.tvhome >/dev/null 2>&1; then
            home_ok=1
            break
        fi
        tries=$((tries + 1))
        sleep 1
    done
    if [ "$home_ok" = "1" ]; then
        cmd package set-home-activity com.gathin.tvhome/.MainActivity >/dev/null 2>&1 || true
    elif [ -f /system/system_ext/priv-app/CleanYourTV/CleanYourTV.apk ]; then
        log_diag "INFO: CleanYourTV APK present; PackageManager still warming up"
    else
        issues="${issues}HOME_MISSING "
        log_diag "ERROR: com.gathin.tvhome package missing!"
    fi

    # 3. Check DRM/GPU driver status (checks ALL /dev/dri/card[0-9], NOT just card0!)
    local drm_info=""
    if drm_info=$(detect_drm_card); then
        setprop vendor.q190.drm.device "$drm_info" 2>/dev/null || true
    elif ! grep -q 'HWACCEL=0' /proc/cmdline 2>/dev/null; then
        issues="${issues}NO_DRM_CARD "
        gfx_ok=0
        log_diag "WARN: No /dev/dri/card* or renderD128 present without HWACCEL=0"
    else
        drm_info="Safe-Graphics (HWACCEL=0)"
        setprop vendor.q190.drm.device "$drm_info" 2>/dev/null || true
    fi

    # 4. Thermal safety check
    if ! check_thermal_safety; then
        issues="${issues}THERMAL_HIGH "
    fi

    # 5. SELinux Enforcing baseline export
    local se="unknown"
    [ -r /sys/fs/selinux/enforce ] && se=$(cat /sys/fs/selinux/enforce 2>/dev/null)
    if [ "$se" = "1" ]; then
        setprop vendor.q190.selinux.mode "Enforcing"
        [ -z "$(getprop ro.q190.selinux.mode 2>/dev/null)" ] && setprop ro.q190.selinux.mode "Enforcing" 2>/dev/null || true
    elif [ "$se" = "0" ]; then
        setprop vendor.q190.selinux.mode "Permissive"
        [ -z "$(getprop ro.q190.selinux.mode 2>/dev/null)" ] && setprop ro.q190.selinux.mode "Permissive" 2>/dev/null || true
        log_diag "NOTICE: SELinux mode=0 (expected 1=Enforcing)"
    else
        setprop vendor.q190.selinux.mode "Unknown"
        [ -z "$(getprop ro.q190.selinux.mode 2>/dev/null)" ] && setprop ro.q190.selinux.mode "Unknown" 2>/dev/null || true
    fi

    # Reset Safe-Graphics failure counter whenever graphics (SurfaceFlinger + DRM) are healthy!
    if [ "$gfx_ok" = "1" ]; then
        echo "0" > "$BOOT_CNT_FILE" 2>/dev/null || true
        rm -f "$SAFE_FLAG" 2>/dev/null || true
        if grep -q ' /boot ' /proc/mounts 2>/dev/null && [ -w /boot/grub/q190_safe.cfg ]; then
            rm -f /boot/grub/q190_safe.cfg 2>/dev/null || true
        fi
        sync
    fi

    if [ -z "$issues" ]; then
        setprop vendor.q190.selfheal.status "OK"
        [ -z "$(getprop ro.q190.selfheal.status 2>/dev/null)" ] && setprop ro.q190.selfheal.status "OK" 2>/dev/null || true
        log_diag "Health check PASSED (SF/Audio/Net=UP, DRM=${drm_info}, Home=CleanYourTV, SELinux=$se)"
    else
        setprop vendor.q190.selfheal.status "WARN:${issues}"
        [ -z "$(getprop ro.q190.selfheal.status 2>/dev/null)" ] && setprop ro.q190.selfheal.status "WARN:${issues}" 2>/dev/null || true
        log_diag "Health check finished with warnings: $issues"
    fi
}

case "$1" in
    early)        early_boot_mark ;;
    bootcomplete) verify_health_bootcomplete ;;
    check)        verify_health_bootcomplete ;;
    *)            verify_health_bootcomplete ;;
esac
exit 0
