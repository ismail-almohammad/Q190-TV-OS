#!/system/bin/sh
# Q190 TV OS v1.5 - Controlled Rooted Debugging (adb_root) & Network ADB Controller
# Works cleanly under SELinux Enforcing on Lenovo IdeaCentre Q190 (Ivy Bridge / Sandy Bridge)
# with strict uid=0 checks, guarded direct su execvp (no loop / no shell injection), and validated ports.

ADBROOT_FILE="/data/adbroot/enabled"

# Under SELinux Enforcing, the local serial console runs as uid=0 in u:r:shell:s0.
# Guarded one-shot transition via /system/xbin/su (direct execvp, zero shell interpolation!).
if [ -z "${Q190_SU_REEXEC:-}" ] && [ "$(id -u 2>/dev/null)" = "0" ] && [ -x /system/xbin/su ]; then
    _ctx=$(id -Z 2>/dev/null || true)
    case "$_ctx" in
        *u:r:su:*|*u:r:init:*) ;;
        *)
            export Q190_SU_REEXEC=1
            exec /system/xbin/su 0 /system/bin/q190-root-ctl "$@"
            ;;
    esac
fi

usage() {
    cat << 'EOF'
Q190 TV OS v1.5 Security, Root & ADB Controller
Usage:
  q190-root-ctl status
  q190-root-ctl enable --confirm      Enable LineageOS Rooted Debugging (adb root)
  q190-root-ctl disable               Disable Rooted Debugging
  q190-root-ctl adb-net-on [port]     Enable persistent Network ADB (port 1024..65535, default 5555)
  q190-root-ctl adb-net-off           Disable Network ADB persistently
EOF
}

require_root() {
    if [ "$(id -u 2>/dev/null)" != "0" ]; then
        echo "FEHLER: Root-Rechte erforderlich (fuehren Sie 'adb root' oder Root-Konsole aus)." >&2
        exit 1
    fi
}

show_status() {
    local ra se adb_port persist_port adb_sec adb_root_file adb_root_svc
    ra=$(getprop persist.sys.root_access)
    se=$(getenforce 2>/dev/null || cat /sys/fs/selinux/enforce 2>/dev/null || echo "unknown")
    adb_port=$(getprop service.adb.tcp.port)
    persist_port=$(getprop persist.adb.tcp.port)
    adb_sec=$(getprop ro.adb.secure)
    adb_root_svc=$(getprop service.adb.root)
    adb_root_file="0"
    [ -r "$ADBROOT_FILE" ] && adb_root_file=$(cat "$ADBROOT_FILE" 2>/dev/null || echo "0")
    echo "Q190 TV OS v1.5 Security & Root Status:"
    echo "  Rooted Debugging (/data/adbroot/enabled): ${adb_root_file} (1=Enabled, 0=Disabled)"
    echo "  Root Access (persist.sys.root_access):    ${ra:-0} (0=Disabled, 2=ADB, 3=ADB+Full)"
    echo "  Active ADB Root (service.adb.root):       ${adb_root_svc:-0}"
    echo "  SELinux Mode:                             $se"
    echo "  ADB Secure Auth (ro.adb.secure):          ${adb_sec:-1}"
    echo "  Network ADB Port (active / persist):      ${adb_port:-DISABLED} / ${persist_port:-DISABLED}"
}

case "$1" in
    status|"")
        show_status
        ;;
    enable)
        require_root
        if [ "$2" != "--confirm" ]; then
            echo "ERROR: Root activation requires explicit confirmation: q190-root-ctl enable --confirm" >&2
            exit 2
        fi
        mkdir -p /data/adbroot || { echo "FEHLER: Konnte /data/adbroot nicht anlegen." >&2; exit 1; }
        chmod 0700 /data/adbroot
        chown 0:0 /data/adbroot
        echo "1" > "$ADBROOT_FILE" || { echo "FEHLER: Konnte $ADBROOT_FILE nicht schreiben." >&2; exit 1; }
        chown 0:0 "$ADBROOT_FILE"
        chmod 0600 "$ADBROOT_FILE"
        chcon u:object_r:adbroot_data_file:s0 /data/adbroot "$ADBROOT_FILE" 2>/dev/null || true
        setprop persist.sys.root_access 2 || { echo "FEHLER: setprop persist.sys.root_access fehlgeschlagen." >&2; exit 1; }
        setprop service.adb.root 1 || true
        stop adbd 2>/dev/null || true
        start adbd 2>/dev/null || true
        echo "Rooted Debugging (adb root) enabled cleanly. SELinux remains Enforcing."
        ;;
    disable)
        require_root
        if [ -d /data/adbroot ]; then
            echo "0" > "$ADBROOT_FILE" || { echo "FEHLER: Konnte $ADBROOT_FILE nicht schreiben." >&2; exit 1; }
            chown 0:0 "$ADBROOT_FILE"
            chmod 0600 "$ADBROOT_FILE"
            chcon u:object_r:adbroot_data_file:s0 "$ADBROOT_FILE" 2>/dev/null || true
        fi
        setprop persist.sys.root_access 0 || { echo "FEHLER: setprop persist.sys.root_access fehlgeschlagen." >&2; exit 1; }
        setprop service.adb.root 0 || true
        stop adbd 2>/dev/null || true
        start adbd 2>/dev/null || true
        echo "Rooted Debugging disabled."
        ;;
    adb-net-on)
        require_root
        port="${2:-5555}"
        case "$port" in
            ''|*[!0-9]*)
                echo "FEHLER: Ungueltiger Port '$port' (erlaubt: 1024..65535)." >&2
                exit 2
                ;;
        esac
        if [ "$port" -lt 1024 ] || [ "$port" -gt 65535 ]; then
            echo "FEHLER: Port '$port' ausserhalb des gueltigen Bereichs (1024..65535)." >&2
            exit 2
        fi
        setprop persist.adb.tcp.port "$port" || { echo "FEHLER: setprop persist.adb.tcp.port fehlgeschlagen." >&2; exit 1; }
        setprop service.adb.tcp.port "$port" || { echo "FEHLER: setprop service.adb.tcp.port fehlgeschlagen." >&2; exit 1; }
        stop adbd 2>/dev/null || true
        start adbd 2>/dev/null || true
        echo "Persistent Network ADB enabled on port $port."
        ;;
    adb-net-off)
        require_root
        setprop persist.adb.tcp.port -1 || { echo "FEHLER: setprop persist.adb.tcp.port fehlgeschlagen." >&2; exit 1; }
        setprop service.adb.tcp.port -1 || true
        stop adbd 2>/dev/null || true
        start adbd 2>/dev/null || true
        echo "Network ADB disabled persistently."
        ;;
    *)
        usage
        exit 1
        ;;
esac
exit 0
