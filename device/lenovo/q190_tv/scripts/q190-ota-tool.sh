#!/system/bin/sh
# Q190 TV OS v1.5 - Signed Update Verification & Safe A/B Rollback Tool
# Fail-closed RSA-4096/X.509 signature check (never downgrades to unsigned sha256sum).

PUBKEY="/system/etc/security/q190-release.x509.pem"
BOOT_CFG="/boot/grub/android.cfg"

# Guarded one-shot SELinux transition via /system/xbin/su (direct execvp, zero shell interpolation)
if [ -z "${Q190_SU_REEXEC:-}" ] && [ "$(id -u 2>/dev/null)" = "0" ] && [ -x /system/xbin/su ]; then
    _ctx=$(id -Z 2>/dev/null || true)
    case "$_ctx" in
        *u:r:su:*|*u:r:init:*) ;;
        *)
            export Q190_SU_REEXEC=1
            exec /system/xbin/su 0 /system/bin/q190-ota-tool "$@"
            ;;
    esac
fi

usage() {
    cat << 'EOF'
Q190 TV OS v1.5 - Signiertes Update- & Rollback-Werkzeug
Verwendung:
  q190-ota-tool status
  q190-ota-tool verify <update.zip> <update.zip.sig>
  q190-ota-tool rollback
  q190-ota-tool safe-graphics-on|safe-graphics-off
EOF
}

check_boot_rw() {
    if [ "$(id -u 2>/dev/null)" != "0" ]; then
        echo "FEHLER: Root-Rechte erforderlich." >&2
        exit 1
    fi
    if [ ! -d /boot/grub ] || [ ! -w /boot/grub ]; then
        echo "FEHLER: /boot/grub ist nicht beschreibbar (im Live-Modus nicht persistent)." >&2
        exit 1
    fi
}

show_status() {
    local slot ver
    slot=$(getprop ro.boot.slot_suffix)
    ver=$(getprop ro.q190.version)
    echo "Q190 OTA & Rollback Status:"
    echo "  OS Version:   ${ver:-Q190 TV OS v1.5}"
    echo "  Active Slot:  ${slot:-single-slot}"
    echo "  Release Key:  $([ -f "$PUBKEY" ] && echo "PRESENT ($PUBKEY)" || echo "MISSING")"
    if command -v bootctl >/dev/null 2>&1 && [ -n "$slot" ]; then
        echo "  Bootctrl:"
        bootctl get-current-slot 2>/dev/null || true
    fi
}

verify_pkg() {
    local pkg="$1" sig="$2"
    if [ ! -f "$pkg" ] || [ ! -f "$sig" ]; then
        echo "FEHLER: Paket oder Signaturdatei fehlt." >&2
        exit 1
    fi
    if [ ! -f "$PUBKEY" ]; then
        echo "FEHLER: Oeffentlicher Q190-Release-Schluessel fehlt ($PUBKEY)." >&2
        exit 2
    fi
    if ! command -v openssl >/dev/null 2>&1; then
        echo "FEHLER: Kryptographische Signaturpruefung (openssl) ist nicht verfuegbar." >&2
        echo "        Update wird aus Sicherheitsgruenden (Fail-Closed) abgelehnt." >&2
        exit 4
    fi
    local tmp_base="/data/local/tmp"
    [ -d "$tmp_base" ] || tmp_base="${TMPDIR:-/tmp}"
    local tmp_pub="${tmp_base}/q190_pub_$$.pem"
    trap 'rm -f "$tmp_pub"' EXIT
    openssl x509 -pubkey -noout -in "$PUBKEY" > "$tmp_pub" || { echo "FEHLER: Schluessel-Extraktion fehlgeschlagen." >&2; exit 2; }
    if openssl dgst -sha256 -verify "$tmp_pub" -signature "$sig" "$pkg"; then
        rm -f "$tmp_pub"
        trap - EXIT
        echo "[OK] Signaturpruefung bestanden (SHA256-RSA4096)."
        return 0
    else
        rm -f "$tmp_pub"
        trap - EXIT
        echo "FEHLER: Ungueltige Signatur! Update wird aus Sicherheitsgruenden abgelehnt." >&2
        exit 3
    fi
}

do_rollback() {
    local cur target
    cur=$(getprop ro.boot.slot_suffix)
    if [ "$cur" = "_a" ]; then target=1; elif [ "$cur" = "_b" ]; then target=0; else
        echo "Hinweis: Kein A/B-Slot aktiv. Aktiviere Safe-Graphics-Fallback stattdessen."
        check_boot_rw
        echo 'set q190_safe_gfx="nomodeset HWACCEL=0"' > /boot/grub/q190_safe.cfg || { echo "FEHLER: Schreibfehler in /boot/grub/q190_safe.cfg" >&2; exit 1; }
        sync
        return 0
    fi
    if command -v bootctl >/dev/null 2>&1; then
        bootctl set-active-boot-slot "$target" || { echo "FEHLER: bootctl fehlgeschlagen." >&2; exit 4; }
        echo "[OK] Rollback auf Slot $target aktiviert. Bitte neu starten."
    else
        echo "FEHLER: bootctl nicht verfuegbar." >&2
        exit 4
    fi
}

case "$1" in
    status|"") show_status ;;
    verify) verify_pkg "$2" "$3" ;;
    rollback) do_rollback ;;
    safe-graphics-on)
        check_boot_rw
        echo 'set q190_safe_gfx="nomodeset HWACCEL=0"' > /boot/grub/q190_safe.cfg || { echo "FEHLER: Schreibfehler in /boot/grub/q190_safe.cfg" >&2; exit 1; }
        chmod 0644 /boot/grub/q190_safe.cfg 2>/dev/null || true
        sync
        echo "[OK] Safe-Graphics-Modus fuer naechsten Neustart aktiviert."
        ;;
    safe-graphics-off)
        check_boot_rw
        rm -f /boot/grub/q190_safe.cfg || { echo "FEHLER: Loeschfehler bei /boot/grub/q190_safe.cfg" >&2; exit 1; }
        sync
        echo "[OK] Standard-Hardwarebeschleunigung wiederhergestellt."
        ;;
    *) usage; exit 1 ;;
esac
exit 0
