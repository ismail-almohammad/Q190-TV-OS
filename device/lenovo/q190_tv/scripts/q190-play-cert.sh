#!/system/bin/sh
# Q190 TV OS v1.5 - Google Play Zertifizierungs- & GSF-ID Assistent
# Liest die echte Google Services Framework (GSF) Android-ID strikt READ-ONLY aus
# (verhindert root-owned WAL/SHM Dateien & SELinux MCS Korruption) und zeigt die
# offizielle Google-Registrierungsseite fuer unzertifizierte Android-Geraete an.
# Hinweis: Keine Play-Integrity-Faelschung, kein DRM-Bypass (Widevine L3 auf x86_64 PC).

DB_PATH="/data/data/com.google.android.gsf/databases/gservices.db"
REG_URL="https://www.google.com/android/uncertified/"

usage() {
    cat << 'EOF'
Q190 TV OS v1.5 - Google Play Zertifizierung & GSF-ID Hilfe
Verwendung:
  q190-play-cert status    Status von Play Store/GMS/GSF & GSF Android-ID anzeigen
  q190-play-cert id        Nur die dezimale GSF Android-ID ausgeben (fuer Skripte)
  q190-play-cert checkin   GSF-Checkin anstossen (wenn Online & noch keine ID vorhanden)
  q190-play-cert reset     Play Store / GMS Cache leeren (nach Online-Registrierung)
EOF
}

read_gsf_id() {
    # Strikt READ-ONLY via sqlite3 + vollständige APEX-ICU-Umgebung (schnell, 0 app_process/linker Fehler,
    # verhindert root-owned WAL/SHM Dateien & SELinux MCS Korruption)
    if [ ! -f "$DB_PATH" ]; then
        return 1
    fi
    if [ ! -r "$DB_PATH" ]; then
        return 2
    fi
    if ! command -v sqlite3 >/dev/null 2>&1; then
        return 3
    fi
    export ANDROID_I18N_ROOT="${ANDROID_I18N_ROOT:-/apex/com.android.i18n}"
    export ANDROID_TZDATA_ROOT="${ANDROID_TZDATA_ROOT:-/apex/com.android.tzdata}"
    export ANDROID_ROOT="${ANDROID_ROOT:-/system}"
    export ANDROID_DATA="${ANDROID_DATA:-/data}"
    _id=$(sqlite3 "file:${DB_PATH}?mode=ro" "SELECT value FROM main WHERE name = 'android_id';" 2>/dev/null | tr -d '\r\n ')
    if [ -z "$_id" ]; then
        _id=$(sqlite3 -readonly "$DB_PATH" "SELECT value FROM main WHERE name = 'android_id';" 2>/dev/null | tr -d '\r\n ')
    fi
    if [ -n "$_id" ]; then
        echo "$_id"
        return 0
    fi
    return 4
}

CMD="${1:-status}"
case "$CMD" in
    id)
        if _id=$(read_gsf_id); then
            echo "$_id"
            exit 0
        else
            rc=$?
            case "$rc" in
                1) echo "NO_DB: gservices.db noch nicht erstellt (Internet verbinden & Play Store 1x oeffnen)" >&2 ;;
                2) echo "NO_PERM: Root-Rechte noetig (z.B. 'q190-root-ctl enable --confirm' + 'su -c q190-play-cert status')" >&2 ;;
                3) echo "NO_SQLITE3: /system/bin/sqlite3 nicht gefunden" >&2 ;;
                *) echo "NO_ID: android_id noch nicht zugewiesen (warte 30-60s nach Online-Checkin)" >&2 ;;
            esac
            exit 1
        fi
        ;;
    checkin)
        am broadcast -a android.provider.Telephony.SECRET_CODE -d android_secret_code://2432546 >/dev/null 2>&1 || true
        echo "[OK] GSF-Checkin-Broadcast gesendet. Warte 15-60s bei aktiver Internetverbindung und pruefe mit: q190-play-cert status"
        exit 0
        ;;
    reset)
        pm clear com.android.vending >/dev/null 2>&1 || true
        pm clear com.google.android.gms >/dev/null 2>&1 || true
        echo "[OK] Play Store & Play Services Daten geleert. Bitte Q190 neu starten (reboot)."
        exit 0
        ;;
    status)
        _has_play="FEHLT"
        _has_gms="FEHLT"
        _has_gsf="FEHLT"
        pm path com.android.vending >/dev/null 2>&1 && _has_play="INSTALLIERT"
        pm path com.google.android.gms >/dev/null 2>&1 && _has_gms="INSTALLIERT"
        pm path com.google.android.gsf >/dev/null 2>&1 && _has_gsf="INSTALLIERT"
        _gmsver=$(getprop ro.com.google.gmsversion 2>/dev/null)
        echo "================================================================="
        echo "  Q190 TV OS v1.5 - Google Play Store & Zertifizierungs-Status"
        echo "================================================================="
        echo "  Google Play Store (x86_64)  : $_has_play"
        echo "  Google Play Services (GMS)  : $_has_gms (gmsversion=${_gmsver:-n/a})"
        echo "  Google Services Framework   : $_has_gsf"
        echo "  SELinux Modus               : $(getenforce 2>/dev/null || echo unknown)"
        echo "  Widevine DRM (x86_64 PC)    : L3 (Standard ohne OEM-Hardware-Keybox)"
        echo "-----------------------------------------------------------------"
        if _id=$(read_gsf_id); then
            echo "  GSF Android-ID (dezimal)    : $_id"
            echo ""
            echo "  Offizielle Google-Registrierung (einmalig pro Geraet/Reset):"
            echo "    1. Oeffne am PC/Smartphone: $REG_URL"
            echo "    2. Mit Google-Konto anmelden & obige ID exakt einfuegen:"
            echo "         $_id"
            echo "    3. Auf 'Registrieren' klicken, 5-15 Minuten warten."
            echo "    4. Danach 'q190-play-cert reset' oder Q190 neu starten."
        else
            rc=$?
            case "$rc" in
                1) echo "  GSF Android-ID              : Noch nicht erzeugt (erst nach Online-Start / Play Store Start)" ;;
                2) echo "  GSF Android-ID              : Root erforderlich -> 'q190-root-ctl enable --confirm' & '/system/xbin/su -c q190-play-cert status'" ;;
                3) echo "  GSF Android-ID              : sqlite3 nicht verfuegbar" ;;
                *) echo "  GSF Android-ID              : Datenbank vorhanden, aber noch keine ID (Online-Checkin laeuft: 'q190-play-cert checkin')" ;;
            esac
            echo "  Registrierungs-URL          : $REG_URL"
        fi
        echo "================================================================="
        exit 0
        ;;
    *)
        usage
        exit 1
        ;;
esac
