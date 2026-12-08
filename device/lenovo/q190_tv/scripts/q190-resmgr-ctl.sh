#!/system/bin/sh
# =============================================================================
# Q190 TV OS v1.5 - Kernel Resource Manager Companion Helper (Binder/AMS)
# =============================================================================
# Invoked asynchronously by /vendor/bin/q190-resmgrd on state transitions:
#   init-policy               : enable aggressive cgroup v2 freezer & zero-bloat defaults
#   restrict-app <pkg> <pid>  : trim GPU/RAM, set restricted standby & make UID idle -> Freezer
#   restore-app <pkg>         : restore active standby bucket on foreground return
#   close-app <pkg>           : force-stop a non-essential user app cleanly (frees 100% RAM/CPU)
#   close-all <pkg1> ...      : force-stop all listed non-essential user apps cleanly
#   trim-gms <pid>            : gently trim idle background GMS memory without breaking services
#   bt-hotplug <1|0>          : activate/standby Bluetooth stack on live HCI hotplug
# =============================================================================

CMD="$1"
ARG1="$2"
ARG2="$3"

is_protected_pkg() {
    case "$1" in
        ""|.*|android|android.*|com.gathin.tvhome|com.android.systemui|com.android.tv.settings|com.android.settings|com.android.bluetooth|com.android.inputmethod*|com.google.android.inputmethod*|com.google.android.gms|com.google.android.gsf|com.google.process.*|com.google.android.onetimeinitializer|com.google.android.ext.*|com.google.android.adservices*|com.google.android.webview|com.google.android.overlay*|com.google.android.packageinstaller|com.google.android.configupdater|com.google.android.partnersetup|com.google.android.syncadapters*|com.google.android.backuptransport|com.android.providers*|com.android.networkstack*|com.android.permissioncontroller|com.android.packageinstaller|com.android.shell|com.android.adservices*|com.android.ext.*|com.android.healthconnect*|com.android.managedprovisioning|com.android.ondevicepersonalization*|com.android.statementservice|com.android.cellbroadcast*|com.android.externalstorage|com.android.printspooler|com.android.traceur|com.android.captiveportallogin|com.android.dynsystem|com.android.ons|com.android.se|com.android.pacprocessor|com.android.proxyhandler|com.android.sharedstoragebackup|com.android.localtransport|com.android.calllogbackup|com.android.keychain|com.android.certinstaller|com.android.tv.feedbackconsent|com.android.tv.provision|com.android.backupconfirm|com.android.companiondevicemanager|com.android.defcontainer|com.android.devicelockcontroller|com.android.hotwordenrollment*|com.android.intentresolver|com.android.internal.*|com.android.location.*|com.android.mms.*|com.android.modulemetadata|com.android.phone|com.android.rkpdapp|com.android.role.*|com.android.safetycenter*|com.android.sdksandbox|com.android.server.*|com.android.soundpicker|com.android.storagemanager|com.android.vpndialogs|com.android.wallpaper*|com.android.webview|org.lineageos.updater|org.lineageos.setupwizard|org.lineageos.overlay*|org.lineageos.profiles|org.lineageos.lineageparts|org.lineageos.settings*|xtr.keymapper)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

case "$CMD" in
    init-policy)
        # 0. Guarantee Android TV provisioning flags are set even if early boot PM was still warming up
        #    (REQUIRED for Android TV Google Play Store TvMainActivity & AddAccountWithTypeActivity!)
        settings put global device_provisioned 1 >/dev/null 2>&1 || true
        settings put secure user_setup_complete 1 >/dev/null 2>&1 || true
        settings put secure tv_user_setup_complete 1 >/dev/null 2>&1 || true

        # 1. Balanced Linux Kernel Cgroup v2 App Freezer (15s debounce: freezes idle apps without Binder ANRs!)
        settings put global cached_apps_freezer enabled >/dev/null 2>&1 || true
        cmd device_config put activity_manager_native_boot use_freezer true >/dev/null 2>&1 || true
        cmd device_config put activity_manager_native_boot freeze_debounce_timeout 15000 >/dev/null 2>&1 || true
        # Keep system/GMS/PlayStore cache healthy (12 on 8 GB Q190) while q190-resmgrd caps user apps cleanly!
        cmd device_config put activity_manager max_cached_processes 12 >/dev/null 2>&1 || true
        cmd device_config put activity_manager bg_auto_restrict_abusive_apps true >/dev/null 2>&1 || true
        cmd device_config put activity_manager enable_app_hibernation true >/dev/null 2>&1 || true
        cmd device_config put activity_manager background_activity_starts_enabled false >/dev/null 2>&1 || true
        cmd device_config put activity_manager fg_to_bg_fgs_grace_duration 10000 >/dev/null 2>&1 || true

        # 2. Disable pointless fixed-TV background radio/telemetry scans (saves CPU wakeups & RAM)
        settings put global wifi_scan_always_enabled 0 >/dev/null 2>&1 || true
        settings put global ble_scan_always_enabled 0 >/dev/null 2>&1 || true
        settings put global send_action_app_error 0 >/dev/null 2>&1 || true
        settings put global network_recommendations_enabled 0 >/dev/null 2>&1 || true
        settings put global upload_apk_enable 0 >/dev/null 2>&1 || true

        # 3. M5 Dual-Mode Air Mouse + 58-Key Mini-QWERTY defaults
        settings put secure show_ime_with_hard_keyboard 0 >/dev/null 2>&1 || true
        if [ "$(settings get system pointer_speed 2>/dev/null)" = "null" ]; then
            settings put system pointer_speed 0 >/dev/null 2>&1 || true
        fi

        # 4. Deferred low-priority native x86_64 ART AOT compilation of CleanYourTV on installed disks only
        # NOTE: Invoke 'cmd' directly from init (never via 'nice' toolbox wrapper -> avoids toolbox execute_no_trans AVC!)
        if [ ! -f /data/misc/q190/.home_aot_done ] && [ "$(getprop ro.boot.live 2>/dev/null)" != "true" ]; then
            (
                sleep 90
                mkdir -p /data/misc/q190 2>/dev/null || true
                cmd package compile -m speed-profile com.gathin.tvhome >/dev/null 2>&1 \
                    && touch /data/misc/q190/.home_aot_done
            ) &
        fi
        ;;

    restrict-app)
        PKG="$ARG1"
        PID="$ARG2"
        [ -n "$PKG" ] || exit 0
        [ "$PKG" = "com.android.vending" ] && exit 0
        is_protected_pkg "$PKG" && exit 0
        # Drop GPU textures, bitmaps & caches cleanly
        if [ -n "$PID" ] && [ -d "/proc/$PID" ]; then
            am send-trim-memory "$PID" COMPLETE >/dev/null 2>&1 || true
        fi
        # Silent strict background lockdown (uses 'rare' + RUN_ANY_IN_BACKGROUND ignore
        # to avoid Android 14's noisy "in den BESCHRAENKT-Bucket gelegt" system Toast!)
        cmd appops set "$PKG" RUN_ANY_IN_BACKGROUND ignore >/dev/null 2>&1 || true
        am set-standby-bucket "$PKG" rare >/dev/null 2>&1 || true
        # Immediately transition UID to idle so Android 14 Cgroup v2 Freezer freezes it to 0% CPU
        # (automatically exits idle the instant user re-opens the app - zero stale state!)
        am make-uid-idle --user 0 "$PKG" >/dev/null 2>&1 || true
        ;;

    restore-app)
        PKG="$ARG1"
        [ -n "$PKG" ] || exit 0
        cmd appops set "$PKG" RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1 || true
        am set-standby-bucket "$PKG" active >/dev/null 2>&1 || true
        ;;

    close-app)
        PKG="$ARG1"
        [ -n "$PKG" ] || exit 0
        is_protected_pkg "$PKG" && exit 0
        cmd appops set "$PKG" RUN_ANY_IN_BACKGROUND ignore >/dev/null 2>&1 || true
        am set-standby-bucket "$PKG" rare >/dev/null 2>&1 || true
        am force-stop "$PKG" >/dev/null 2>&1 || true
        ;;

    close-all)
        shift
        for PKG in "$@"; do
            [ -n "$PKG" ] || continue
            is_protected_pkg "$PKG" && continue
            cmd appops set "$PKG" RUN_ANY_IN_BACKGROUND ignore >/dev/null 2>&1 || true
            am set-standby-bucket "$PKG" rare >/dev/null 2>&1 || true
            am force-stop "$PKG" >/dev/null 2>&1 || true
        done
        ;;

    trim-gms)
        PID="$ARG1"
        if [ -n "$PID" ] && [ -d "/proc/$PID" ]; then
            am send-trim-memory "$PID" MODERATE >/dev/null 2>&1 || true
        fi
        ;;

    bt-hotplug)
        /system/bin/sh /vendor/bin/q190-hw-detect.sh bt-sync >/dev/null 2>&1 || true
        if [ "$ARG1" = "1" ]; then
            svc bluetooth enable >/dev/null 2>&1 || true
        fi
        ;;

    *)
        exit 0
        ;;
esac
exit 0
