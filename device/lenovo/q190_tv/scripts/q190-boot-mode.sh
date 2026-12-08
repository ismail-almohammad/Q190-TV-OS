#!/system/bin/sh
# Q190 TV OS v1.5 - Boot Console Mode Switcher (Silent Smart-TV Mode <-> Debug Verbose)
# Writes /boot/grub/q190_bootmode.cfg so GRUB's default entry automatically uses
# the selected boot console style on every subsequent boot.

BOOTMODE_CFG="/boot/grub/q190_bootmode.cfg"

# Guarded one-shot SELinux transition via /system/xbin/su (direct execvp, zero shell interpolation)
if [ -z "${Q190_SU_REEXEC:-}" ] && [ "$(id -u 2>/dev/null)" = "0" ] && [ -x /system/xbin/su ]; then
    _ctx=$(id -Z 2>/dev/null || true)
    case "$_ctx" in
        *u:r:su:*|*u:r:init:*) ;;
        *)
            export Q190_SU_REEXEC=1
            exec /system/xbin/su 0 /system/bin/q190-boot-mode "$@"
            ;;
    esac
fi

usage() {
    cat << 'EOF'
Q190 TV OS v1.5 Boot-Anzeige Steuerung (Stiller TV-Start vs. Diagnose-Ausgabe)
Verwendung:
  q190-boot-mode status     Aktuellen Standard-Startmodus anzeigen
  q190-boot-mode silent     Stiller Smart-TV-Start ohne Kernel-Text (Standard v1.5)
  q190-boot-mode verbose    Boot-Zeilen sichtbar lassen (fuer Debugging)
EOF
}

show_status() {
    if [ -r "$BOOTMODE_CFG" ]; then
        if grep -q 'Q190_SPLASH=1' "$BOOTMODE_CFG" 2>/dev/null; then
            echo "Boot-Modus: silent (Stiller Smart-TV-Start ohne Kernel-Text)"
        else
            echo "Boot-Modus: verbose (Kernel- & Boot-Meldungen sichtbar)"
        fi
        cat "$BOOTMODE_CFG"
    else
        echo "Boot-Modus: silent (Standard v1.5 - $BOOTMODE_CFG noch nicht gesetzt)"
    fi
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

case "$1" in
    status|"")
        show_status
        ;;
    silent|tv|quiet)
        check_boot_rw
        cat > "$BOOTMODE_CFG" << 'EOF' || { echo "FEHLER: Konnte $BOOTMODE_CFG nicht schreiben." >&2; exit 1; }
# Q190 TV OS v1.5 - Stiller Smart-TV-Start (ohne Kernel-Text)
set Q190_CONSOLE_ARGS="quiet loglevel=0 vt.global_cursor_default=0 fbcon=nodefer console=tty3 Q190_SPLASH=1"
EOF
        chmod 0644 "$BOOTMODE_CFG" 2>/dev/null || true
        sync
        echo "OK: Standard-Bootmodus auf 'silent' (Stiller Smart-TV-Start ohne Kernel-Text) gesetzt."
        echo "    Beim naechsten Neustart startet Q190 TV OS direkt im stillen TV-Modus."
        ;;
    verbose|debug|console)
        check_boot_rw
        cat > "$BOOTMODE_CFG" << 'EOF' || { echo "FEHLER: Konnte $BOOTMODE_CFG nicht schreiben." >&2; exit 1; }
# Q190 TV OS v1.5 - Sichtbare Boot-Ausgabe (Diagnose/Debugging)
set Q190_CONSOLE_ARGS="console=tty0 loglevel=3 Q190_SPLASH=0"
EOF
        chmod 0644 "$BOOTMODE_CFG" 2>/dev/null || true
        sync
        echo "OK: Standard-Bootmodus auf 'verbose' (sichtbare Kernel-Bootmeldungen) gesetzt."
        ;;
    *)
        usage
        exit 1
        ;;
esac
exit 0
