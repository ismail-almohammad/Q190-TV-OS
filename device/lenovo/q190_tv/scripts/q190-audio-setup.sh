#!/system/bin/sh
# Q190 TV OS v1.5 - Audio Initialization & Live Output Switcher
# Dynamically resolves Intel HDA PCH card index & exact multi-HDMI ELD pin index
# (never breaks if USB Air Mouse mic shifts ALSA cards or TV is on HDMI 1/2!).

LOG_TAG="Q190-AUDIO"
log_info() {
    /system/bin/log -t "$LOG_TAG" -p i "$1" 2>/dev/null || true
}

find_hda_card() {
    local c=""
    if [ -r /proc/asound/cards ]; then
        c=$(awk '/HDA-Intel|HDA Intel|PCH/ && /^[[:space:]]*[0-9]+[[:space:]]+\[/ {print $1; exit}' /proc/asound/cards 2>/dev/null)
        if [ -z "$c" ] && [ -r /proc/asound/pcm ]; then
            c=$(awk '/playback/ {split($1,a,"-"); print a[1]+0; exit}' /proc/asound/pcm 2>/dev/null)
        fi
    fi
    echo "${c:-0}"
}

find_pcm_by_pattern() {
    local card="$1" pat="$2" defdev="$3" devnum=""
    if [ -r /proc/asound/pcm ]; then
        devnum=$(grep -E "^0?${card}-[0-9]+:.*(${pat}).*playback" /proc/asound/pcm 2>/dev/null | head -n1 | sed -E 's/^[0-9]+-0?([0-9]+):.*/\1/')
    fi
    echo "pcmC${card}D${devnum:-$defdev}p"
}

unmute_all_cards() {
    local c idx
    for c in $(grep '\[.*\]' /proc/asound/cards 2>/dev/null | awk '{print $1}'); do
        alsa_amixer -c "$c" sset Master 100% unmute >/dev/null 2>&1 || true
        alsa_amixer -c "$c" sset PCM 100% unmute >/dev/null 2>&1 || true
        alsa_amixer -c "$c" sset Front 100% unmute >/dev/null 2>&1 || true
        alsa_amixer -c "$c" sset Headphone 100% unmute >/dev/null 2>&1 || true
        alsa_amixer -c "$c" sset Speaker 100% unmute >/dev/null 2>&1 || true
        alsa_amixer -c "$c" sset 'Auto-Mute Mode' Disabled >/dev/null 2>&1 || true
        for idx in 0 1 2 3; do
            alsa_amixer -c "$c" sset "IEC958,$idx" unmute >/dev/null 2>&1 || true
            alsa_amixer -c "$c" sset "IEC958,$idx" on >/dev/null 2>&1 || true
        done
        alsa_amixer -c "$c" sset IEC958 unmute >/dev/null 2>&1 || true
        alsa_amixer -c "$c" sset IEC958 on >/dev/null 2>&1 || true
    done
}

detect_active_hdmi_pcm() {
    local eld card pin devnum
    for eld in /proc/asound/card*/eld#*; do
        [ -f "$eld" ] || continue
        if grep -q '^monitor_present[[:space:]]*1' "$eld" 2>/dev/null; then
            card=$(echo "$eld" | sed -E 's|.*/card([0-9]+)/.*|\1|')
            pin="${eld##*.}"
            devnum=""
            # Match exact multi-HDMI PCH pin (eld#3.0 -> HDMI 0, eld#3.1 -> HDMI 1, eld#3.2 -> HDMI 2)
            case "$pin" in
                [0-9]*)
                    devnum=$(grep -E "^0?${card}-[0-9]+:.*HDMI[[:space:]]+${pin}\b.*playback" /proc/asound/pcm 2>/dev/null | head -n1 | sed -E 's/^[0-9]+-0?([0-9]+):.*/\1/')
                    ;;
            esac
            if [ -z "$devnum" ]; then
                devnum=$(grep -E "^0?${card}-[0-9]+:.*HDMI.*playback" /proc/asound/pcm 2>/dev/null | head -n1 | sed -E 's/^[0-9]+-0?([0-9]+):.*/\1/')
            fi
            if [ -n "$devnum" ]; then
                echo "pcmC${card}D${devnum}p"
                return 0
            fi
        fi
    done
    return 1
}

apply_route() {
    local mode="${1:-auto}"
    local hda_card label="" pcm="" prev_pcm=""
    prev_pcm=$(getprop hal.audio.out 2>/dev/null || true)
    hda_card=$(find_hda_card)
    unmute_all_cards

    case "$mode" in
        hdmi)
            pcm=$(detect_active_hdmi_pcm) || pcm=$(find_pcm_by_pattern "$hda_card" "HDMI|DP" "3")
            setprop hal.audio.out "$pcm"
            label="HDMI ($pcm)"
            ;;
        spdif)
            pcm=$(find_pcm_by_pattern "$hda_card" "Digital|IEC958|SPDIF" "1")
            setprop hal.audio.out "$pcm"
            label="S/PDIF Optical ($pcm)"
            ;;
        analog)
            pcm=$(find_pcm_by_pattern "$hda_card" "ALC662|Analog" "0")
            setprop hal.audio.out "$pcm"
            label="Analog ALC662 3.5mm ($pcm)"
            ;;
        auto|*)
            if pcm=$(detect_active_hdmi_pcm); then
                setprop hal.audio.out "$pcm"
                label="HDMI Auto ($pcm)"
            else
                pcm=$(find_pcm_by_pattern "$hda_card" "ALC662|Analog" "0")
                setprop hal.audio.out "$pcm"
                label="ALC662 Analog / Default ($pcm)"
            fi
            ;;
    esac
    setprop vendor.q190.audio.active "$label"
    [ -z "$(getprop ro.q190.audio.active 2>/dev/null)" ] && setprop ro.q190.audio.active "$label" 2>/dev/null || true

    # If hal.audio.out changed while audioserver is already running, restart audio HAL to pick up new route
    if [ -n "$prev_pcm" ] && [ "$prev_pcm" != "$pcm" ] && [ "$(getprop init.svc.audioserver 2>/dev/null)" = "running" ]; then
        log_info "Audio route switched ($prev_pcm -> $pcm) -> restarting audioserver"
        stop audioserver 2>/dev/null || true
        start audioserver 2>/dev/null || true
    fi
    log_info "Audio route active (HDA card=$hda_card): $label"
}

apply_route "$1"
exit 0
