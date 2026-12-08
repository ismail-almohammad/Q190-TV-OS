#!/bin/bash
# Q190 TV OS v1.5 - Deutscher interaktiver & automatisierter Installer (UEFI GPT & Legacy BIOS MBR)
# Target: Lenovo IdeaCentre Q190 (und kompatible x86_64-Systeme)
set -euo pipefail

export LANG=de_DE.UTF-8 2>/dev/null || true
SRC_DIR="/cdrom"
[ -f "/source/kernel" ] && SRC_DIR="/source"
[ -f "/cdrom/kernel" ] && SRC_DIR="/cdrom"

AUTO_DISK=""
AUTO_SCHEME=""
for arg in $(cat /proc/cmdline 2>/dev/null || true); do
    case "$arg" in
        Q190_AUTO_INSTALL=*) AUTO_DISK="${arg#*=}" ;;
        Q190_AUTO_SCHEME=*)  AUTO_SCHEME="${arg#*=}" ;;
    esac
done

IS_UEFI=0
[ -d /sys/firmware/efi ] && IS_UEFI=1

# Resolve live boot source backing block device(s) so the live USB/ISO disk is NEVER offered for wipe
get_live_source_disks() {
    local mp src base dev
    for mp in /cdrom /source /mnt; do
        src=$(awk -v m="$mp" '$2 == m {print $1; exit}' /proc/mounts 2>/dev/null || true)
        [ -n "$src" ] || continue
        case "$src" in
            /dev/loop*)
                local lbase="${src#/dev/}"
                local bf
                bf=$(cat "/sys/block/${lbase}/loop/backing_file" 2>/dev/null || true)
                [ -n "$bf" ] && src=$(df "$bf" 2>/dev/null | awk 'NR==2{print $1}' || true)
                ;;
        esac
        case "$src" in
            /dev/nvme*p[0-9]*|/dev/mmcblk*p[0-9]*) dev="${src%p[0-9]*}" ;;
            /dev/[a-z]*[0-9]*) dev=$(echo "$src" | sed -E 's/[0-9]+$//') ;;
            *) dev="$src" ;;
        esac
        base=$(basename "$dev" 2>/dev/null || true)
        [ -n "$base" ] && echo "$base"
    done
}

detect_hw_banner() {
    local cpu mem_mb gpu mode
    cpu=$(awk -F: '/^model name/ {sub(/^[ \t]+/, "", $2); print $2; exit}' /proc/cpuinfo 2>/dev/null || true)
    mem_mb=$(( $(awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null || echo 0) / 1024 ))
    gpu=$({ lspci 2>/dev/null || true; } | awk '/VGA|3D|Display/ {sub(/^[^:]*:[^:]*:[ \t]*/, ""); print; exit}' || true)
    mode=$([ "$IS_UEFI" = "1" ] && echo "UEFI (64-Bit)" || echo "Legacy BIOS (CSM)")
    clear 2>/dev/null || true
    cat << EOF
===========================================================================
                Q190 TV OS v1.5 - Installationsassistent
           Optimiert fuer Lenovo IdeaCentre Q190 (Android 14 TV)
===========================================================================
  Erkannte Hardware:
    CPU:       ${cpu:-Unbekannt}
    RAM:       ${mem_mb} MB
    Grafik:    ${gpu:-Standard-Grafik}
    Bootmodus: ${mode}
===========================================================================

EOF
}

list_disks() {
    local live_devs d name size_gb model rot rem media
    live_devs=" $(get_live_source_disks | tr '\n' ' ') "
    for d in /sys/block/sd* /sys/block/nvme* /sys/block/vd* /sys/block/hd*; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        [ -f "$d/ro" ] && [ "$(cat "$d/ro" 2>/dev/null || echo 0)" = "1" ] && continue
        local sectors
        sectors=$(cat "$d/size" 2>/dev/null || echo 0)
        [ "$sectors" -lt 4194304 ] && continue
        case "$live_devs" in
            *" $name "*) continue ;;
        esac
        if grep -q "/dev/${name}" /proc/mounts 2>/dev/null && grep "/dev/${name}" /proc/mounts | grep -qE ' /cdrom | /source '; then
            continue
        fi
        size_gb=$(( sectors * 512 / 1024 / 1024 / 1024 ))
        model=$(tr -s ' ' < "$d/device/model" 2>/dev/null | sed 's/^[ \t]*//;s/[ \t]*$//' || echo "Laufwerk")
        rot=$(cat "$d/queue/rotational" 2>/dev/null || echo 0)
        rem=$(cat "$d/removable" 2>/dev/null || echo 0)
        media=$([ "$rot" = "0" ] && echo "SSD" || echo "HDD")
        [ "$rem" = "1" ] && media="USB!"
        echo "/dev/${name}|${size_gb} GB|${media}|${model}"
    done
}

select_target_disk() {
    if [ -n "$AUTO_DISK" ]; then
        TARGET_DISK="$AUTO_DISK"
        return 0
    fi
    local disks=()
    while IFS= read -r line; do
        [ -n "$line" ] && disks+=("$line")
    done < <(list_disks)

    if [ "${#disks[@]}" -eq 0 ]; then
        echo "FEHLER: Keine geeigneten internen Ziellaufwerke (>= 2 GB) gefunden!"
        echo "Bitte SATA-SSD/HDD pruefen und erneut versuchen."
        exit 1
    fi

    echo "Verfuegbare Ziellaufwerke:"
    echo "---------------------------------------------------------------------------"
    local idx=1
    for entry in "${disks[@]}"; do
        IFS='|' read -r dev sz med mod <<< "$entry"
        printf "  [%d] %-12s | %-8s | %-4s | %s\n" "$idx" "$dev" "$sz" "$med" "$mod"
        idx=$((idx + 1))
    done
    echo "  [0] Abbrechen (Keine Aenderungen vornehmen)"
    echo "---------------------------------------------------------------------------"
    echo -n "Bitte Nummer des Ziellaufwerks waehlen [1-${#disks[@]}]: "
    read -r choice
    if [ "$choice" = "0" ] || [ -z "$choice" ]; then
        echo "Installation abgebrochen. Es wurden keine Daten veraendert."
        exit 0
    fi
    if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt "${#disks[@]}" ]; then
        echo "Ungueltige Auswahl: '$choice'. Installation abgebrochen."
        exit 1
    fi
    local picked="${disks[$((choice - 1))]}"
    TARGET_DISK="${picked%%|*}"
}

select_scheme() {
    if [ -n "$AUTO_SCHEME" ]; then
        SCHEME="$AUTO_SCHEME"
        return 0
    fi
    local def_scheme
    def_scheme=$([ "$IS_UEFI" = "1" ] && echo "gpt" || echo "mbr")
    if [ -n "$AUTO_DISK" ]; then
        SCHEME="$def_scheme"
        return 0
    fi
    echo ""
    echo "Partitionsschema waehlen:"
    echo "  [1] GPT (Empfohlen fuer UEFI + Hybrid-BIOS-Boot auf Lenovo Q190)"
    echo "  [2] MBR / DOS (Klassischer Legacy-BIOS-Modus)"
    echo -n "Auswahl [Standard: $def_scheme]: "
    read -r sc
    case "$sc" in
        1|gpt|GPT) SCHEME="gpt" ;;
        2|mbr|MBR) SCHEME="mbr" ;;
        *) SCHEME="$def_scheme" ;;
    esac
}

confirm_wipe() {
    [ -n "$AUTO_DISK" ] && return 0
    echo ""
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo "  ACHTUNG - UNWIDERRUFLICHER DATENVERLUST!"
    echo "  Das gesamte Ziellaufwerk $TARGET_DISK ($SCHEME) wird vollstaendig"
    echo "  geloescht und neu partitioniert! Alle vorhandenen Betriebssysteme,"
    echo "  Dateien und Partitionen auf $TARGET_DISK gehen verloren."
    echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
    echo -n "Zum Fortfahren exakt 'JA' eingeben (alles andere bricht ab): "
    read -r ans
    if [ "$ans" != "JA" ]; then
        echo "Installation sicher abgebrochen. Keine Aenderungen auf $TARGET_DISK."
        exit 0
    fi
}

part_path() {
    local dev="$1" num="$2"
    case "$dev" in
        *nvme*|*mmcblk*) echo "${dev}p${num}" ;;
        *) echo "${dev}${num}" ;;
    esac
}

install_system() {
    echo "[1/6] Bereinige und partitioniere $TARGET_DISK ($SCHEME)..."
    for mp in $(grep "^${TARGET_DISK}" /proc/mounts 2>/dev/null | awk '{print $2}' || true); do
        umount -f "$mp" 2>/dev/null || true
    done
    wipefs -a "$TARGET_DISK" >/dev/null 2>&1 || true

    local EFI_PART="" ROOT_PART=""
    if [ "$SCHEME" = "gpt" ]; then
        sfdisk "$TARGET_DISK" << 'SFDISK_GPT'
label: gpt
size=2M, type=21686148-6449-6E6F-744E-656564454649, name="biosboot"
size=256M, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="ESP"
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="Q190TVOS"
SFDISK_GPT
        EFI_PART=$(part_path "$TARGET_DISK" 2)
        ROOT_PART=$(part_path "$TARGET_DISK" 3)
    else
        sfdisk "$TARGET_DISK" << 'SFDISK_MBR'
label: dos
type=83, bootable
SFDISK_MBR
        ROOT_PART=$(part_path "$TARGET_DISK" 1)
    fi

    blockdev --rereadpt "$TARGET_DISK" 2>/dev/null || true
    partprobe "$TARGET_DISK" 2>/dev/null || true
    udevadm settle 2>/dev/null || sleep 2

    echo "[2/6] Formatiere Dateisysteme..."
    if [ -n "$EFI_PART" ]; then
        mkfs.vfat -F 32 -n Q190EFI "$EFI_PART"
    fi
    mkfs.ext4 -F -L Q190TVOS_SYS "$ROOT_PART"

    local T="/mnt/q190_target"
    mkdir -p "$T"
    mount "$ROOT_PART" "$T"
    mkdir -p "$T/q190/data" "$T/boot/grub"
    if [ -n "$EFI_PART" ]; then
        mkdir -p "$T/boot/efi"
        mount "$EFI_PART" "$T/boot/efi"
    fi

    echo "[3/6] Kopiere Q190 TV OS v1.5 Systemabbild, Kernel, Initrd & Recovery (A/B-bereit)..."
    cp -f "$SRC_DIR/kernel" "$T/q190/kernel_a"
    cp -f "$SRC_DIR/initrd.img" "$T/q190/initrd_a.img"
    cp -f "$SRC_DIR/ramdisk-recovery.img" "$T/q190/recovery_a.img"
    dd if=/dev/zero of="$T/q190/misc.img" bs=1M count=16 status=none

    local SYS_EXT=""
    if [ -f "$SRC_DIR/system.efs" ]; then
        cp -f "$SRC_DIR/system.efs" "$T/q190/system_a.efs"
        SYS_EXT="efs"
    elif [ -f "$SRC_DIR/system.img" ]; then
        cp -f "$SRC_DIR/system.img" "$T/q190/system_a.img"
        SYS_EXT="img"
    else
        echo "FEHLER: Weder system.efs noch system.img in $SRC_DIR gefunden!"
        exit 2
    fi

    echo "[4/6] Erstelle Q190 v1.5 fstab.android & GRUB2 Boot-Konfiguration..."
    local ROOT_UUID
    ROOT_UUID=$(blkid -s UUID -o value "$ROOT_PART")

    cat > "$T/q190/fstab.android" << EOF
\$FS/system\$SLOT.${SYS_EXT}  system\$SLOT
\$FS/kernel\$SLOT  kernel\$SLOT
\$FS/initrd\$SLOT.img  initrd\$SLOT
\$FS/recovery\$SLOT.img  recovery\$SLOT
\$FS/misc.img  misc
\$FS/data  userdata
\$FS/../boot  bootloader
EOF
    if [ -n "$EFI_PART" ]; then
        local EFI_UUID
        EFI_UUID=$(blkid -s UUID -o value "$EFI_PART")
        echo "UUID=${EFI_UUID}  esp  vfat  umask=0077  defaults" >> "$T/q190/fstab.android"
        echo "none  /sys/firmware/efi/efivars  efivarfs  defaults  defaults" >> "$T/q190/fstab.android"
    fi

    # Unquoted KEY=VAL syntax matches both GRUB2 'source' and Android bootctrl HAL parsing!
    cat > "$T/boot/grub/android.cfg" << 'EOF'
SLOT=_a
MODE=normal
EOF

    # Default to clean Silent Smart-TV boot (no kernel/ueventd text spam); switch anytime via: q190-boot-mode verbose
    cat > "$T/boot/grub/q190_bootmode.cfg" << 'EOF'
# Q190 TV OS v1.5 - Stiller Smart-TV-Start (ohne Kernel-Text, Standard)
# Fuer sichtbare Boot-Ausgabe (Debugging): q190-boot-mode verbose
set Q190_CONSOLE_ARGS="quiet loglevel=0 vt.global_cursor_default=0 fbcon=nodefer console=tty3 Q190_SPLASH=1"
EOF

    mkdir -p "$T/boot/grub/themes/q190" "$T/boot/grub/fonts"
    for candidate in "$SRC_DIR/boot/grub/themes/q190" "/cdrom/boot/grub/themes/q190" "/source/boot/grub/themes/q190"; do
        if [ -d "$candidate" ]; then
            cp -a "$candidate/." "$T/boot/grub/themes/q190/" 2>/dev/null || true
            break
        fi
    done
    for fcand in "$SRC_DIR/boot/grub/fonts/unicode.pf2" "/cdrom/boot/grub/fonts/unicode.pf2" "/source/boot/grub/fonts/unicode.pf2" "/usr/share/grub/unicode.pf2"; do
        if [ -f "$fcand" ]; then
            cp -f "$fcand" "$T/boot/grub/fonts/unicode.pf2" 2>/dev/null || true
            break
        fi
    done

    cat > "$T/boot/grub/grub.cfg" << EOF
insmod part_gpt
insmod part_msdos
insmod ext2
insmod fat
insmod gzio
insmod font
insmod png
insmod jpeg
if [ "\${grub_platform}" = "efi" ]; then
    insmod efi_gop
    insmod efi_uga
else
    insmod vbe
    insmod vga
    insmod video_bochs
    insmod video_cirrus
fi
insmod all_video
insmod gfxterm

set timeout_style=menu
set timeout=3
set default=0
set gfxmode=1920x1080x32,1280x720x32,1024x768x32,auto
set gfxpayload=keep
if [ -f \$prefix/fonts/unicode.pf2 ]; then
    loadfont \$prefix/fonts/unicode.pf2
fi
if terminal_output gfxterm; then
    if [ -f \$prefix/themes/q190/theme.txt ]; then
        set theme=\$prefix/themes/q190/theme.txt
    fi
else
    terminal_output console
fi

set SLOT="_a"
set MODE="normal"
if [ -f \$prefix/android.cfg ]; then
    source \$prefix/android.cfg
fi
set Q190_HW_CORE="root=/dev/ram0 androidboot.hardware=lineage_x86_64_tv intel_pstate=passive drm.vblankoffdelay=1 snd_hda_intel.index=0 snd_usb_audio.index=1 snd_hda_intel.power_save=0 btusb.enable_autosuspend=n rtl8188ee.aspm=0 rtl8188ee.ips=0 rtl8188ee.fwlps=0 rtl8188ee.swlps=0 rtl8188ee.swenc=1 audit_backlog_limit=4096"
set Q190_HW_ARGS="\$Q190_HW_CORE androidboot.selinux=enforcing"
set Q190_CONSOLE_ARGS="quiet loglevel=0 vt.global_cursor_default=0 fbcon=nodefer console=tty3 Q190_SPLASH=1"
set q190_safe_gfx=""
if [ -f \$prefix/q190_bootmode.cfg ]; then
    source \$prefix/q190_bootmode.cfg
fi
if [ -f \$prefix/q190_safe.cfg ]; then
    source \$prefix/q190_safe.cfg
fi

search --no-floppy --fs-uuid --set=root ${ROOT_UUID}

menuentry "Q190 TV OS v1.5" {
    set gfxpayload=keep
    linux /q190/kernel\$SLOT \$Q190_HW_ARGS \$Q190_CONSOLE_ARGS \$q190_safe_gfx androidboot.mode=\$MODE ROOT=UUID=${ROOT_UUID} SRC=/q190 androidboot.slot_suffix=\$SLOT androidboot.bootctrl_bootcfg=/boot/grub/android.cfg
    initrd /q190/initrd\$SLOT.img
}

menuentry "Q190 TV OS v1.5 - Start mit Boot-Ausgabe (Debugging)" {
    set gfxpayload=keep
    linux /q190/kernel\$SLOT \$Q190_HW_ARGS console=tty0 loglevel=3 Q190_SPLASH=0 \$q190_safe_gfx androidboot.mode=\$MODE ROOT=UUID=${ROOT_UUID} SRC=/q190 androidboot.slot_suffix=\$SLOT androidboot.bootctrl_bootcfg=/boot/grub/android.cfg
    initrd /q190/initrd\$SLOT.img
}

menuentry "Q190 TV OS v1.5 - Diagnose-Modus (Vollstaendige Bootlogs)" {
    set gfxpayload=keep
    linux /q190/kernel\$SLOT \$Q190_HW_ARGS loglevel=7 androidboot.enable_console=1 console=tty0 console=ttyS0,115200 Q190_SPLASH=0 androidboot.mode=normal ROOT=UUID=${ROOT_UUID} SRC=/q190 androidboot.slot_suffix=\$SLOT androidboot.bootctrl_bootcfg=/boot/grub/android.cfg
    initrd /q190/initrd\$SLOT.img
}

menuentry "Q190 TV OS v1.5 - Safe-Graphics-Modus (Fehlerbehebung)" {
    set gfxpayload=keep
    linux /q190/kernel\$SLOT \$Q190_HW_ARGS nomodeset HWACCEL=0 console=tty0 loglevel=3 Q190_SPLASH=0 androidboot.mode=normal ROOT=UUID=${ROOT_UUID} SRC=/q190 androidboot.slot_suffix=\$SLOT androidboot.bootctrl_bootcfg=/boot/grub/android.cfg
    initrd /q190/initrd\$SLOT.img
}

menuentry "Q190 TV OS v1.5 - Recovery- & Wiederherstellungsmodus" {
    set gfxpayload=keep
    linux /q190/kernel\$SLOT \$Q190_HW_ARGS Q190_SPLASH=0 console=tty0 loglevel=3 androidboot.mode=recovery androidboot.force_normal_boot=0 ROOT=UUID=${ROOT_UUID} SRC=/q190 androidboot.slot_suffix=\$SLOT androidboot.bootctrl_bootcfg=/boot/grub/android.cfg
    initrd /q190/initrd\$SLOT.img
}

menuentry "Q190 TV OS v1.5 - Notfall-Diagnose (SELinux Permissive)" {
    set gfxpayload=keep
    linux /q190/kernel\$SLOT \$Q190_HW_CORE androidboot.selinux=permissive loglevel=7 androidboot.enable_console=1 console=tty0 console=ttyS0,115200 Q190_SPLASH=0 androidboot.mode=normal ROOT=UUID=${ROOT_UUID} SRC=/q190 androidboot.slot_suffix=\$SLOT androidboot.bootctrl_bootcfg=/boot/grub/android.cfg
    initrd /q190/initrd\$SLOT.img
}

menuentry "Neustart" { reboot }
menuentry "Ausschalten" { halt }
EOF

    echo "[5/6] Installiere GRUB2 Bootloader (UEFI + Legacy BIOS)..."
    local grub_ok=0
    if [ -n "$EFI_PART" ]; then
        if grub-install --target=x86_64-efi --efi-directory="$T/boot/efi" --boot-directory="$T/boot" --removable --no-nvram --recheck 2>&1; then
            grub_ok=1
        fi
        # Also register named EFI/Q190TVOS bootloader entry on real UEFI systems (overrides stale NVRAM)
        if [ "$IS_UEFI" = "1" ] && [ -z "$AUTO_DISK" ]; then
            grub-install --target=x86_64-efi --efi-directory="$T/boot/efi" --boot-directory="$T/boot" --bootloader-id=Q190TVOS --recheck 2>&1 || true
        fi
        mkdir -p "$T/boot/efi/EFI/BOOT" "$T/boot/efi/EFI/Q190TVOS"
        for _ecfg in "$T/boot/efi/EFI/BOOT/grub.cfg" "$T/boot/efi/EFI/Q190TVOS/grub.cfg"; do
            cat > "$_ecfg" << EOF
search --no-floppy --fs-uuid --set=root ${ROOT_UUID}
set prefix=(\$root)/boot/grub
configfile \$prefix/grub.cfg
EOF
        done
    fi
    if grub-install --target=i386-pc --boot-directory="$T/boot" --recheck "$TARGET_DISK" 2>&1; then
        grub_ok=1
    fi
    if [ "$grub_ok" != "1" ]; then
        echo "FEHLER: GRUB2 Bootloader-Installation auf $TARGET_DISK fehlgeschlagen!" >&2
        sync
        [ -n "$EFI_PART" ] && umount "$T/boot/efi" 2>/dev/null || true
        umount "$T" 2>/dev/null || true
        exit 3
    fi

    echo "[6/6] Synchronisiere Datentraeger und schliesse Installation ab..."
    sync
    [ -n "$EFI_PART" ] && umount "$T/boot/efi" 2>/dev/null || true
    umount "$T" 2>/dev/null || true
    sync

    echo ""
    echo "==========================================================================="
    echo "  Q190 TV OS v1.5 WURDE ERFOLGREICH AUF $TARGET_DISK INSTALLIERT!"
    echo "  Partitionsschema: $SCHEME | Root-UUID: $ROOT_UUID"
    echo "  Standard-Start: Stiller Smart-TV-Start (ohne Kernel-Text)."
    echo "  Boot-Ausgabe (Debugging): Direkt im Bootmenue oder per 'q190-boot-mode verbose'."
    echo "  Bitte USB-Stick entfernen und den Lenovo Q190 neu starten."
    echo "==========================================================================="
    if [ -n "$AUTO_DISK" ]; then
        echo "Q190_AUTO_INSTALL_SUCCESS"
        poweroff -f 2>/dev/null || reboot -f 2>/dev/null || true
    else
        echo -n "Druecken Sie Enter zum Neustarten..."
        read -r _
        reboot
    fi
}

detect_hw_banner
select_target_disk
select_scheme
confirm_wipe
install_system
