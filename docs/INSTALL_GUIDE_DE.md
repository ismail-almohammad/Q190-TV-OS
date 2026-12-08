# Q190 TV OS v1.5 (Final) – USB-Installations- & Benutzeranleitung (Deutsch)

> **Zielsystem:** Lenovo IdeaCentre Q190 (alle Varianten: Celeron 887 / 1007U / 1017U, Pentium 2117U / 2127U, Core i3-2365M / i3-3217U, 8 GB DDR3 RAM, SATA SSD/HDD)  
> **Basis:** Android 14 TV (LineageOS 21.0 TV `x86_64`, Kernel `6.18.18-zenith+`), **SELinux Enforcing**, **CleanYourTV v3.8-q190-v1.5**, **`q190-resmgrd`**, **Dual-WiFi Auto-Switcher (`q190-wifi-mux`)**, **5-Patch `rtl8188ee.ko`**, **Celeron-sicherer Google Play Store (`x86_64` GMS + `armeabi-v7a` Tubesky)**  
> **Boot-Modus:** Hybrid **UEFI (64-Bit GPT)** & **Legacy BIOS / CSM (MBR)** – beide mit grafischem Q190-GRUB2-Menü & stillem Smart-TV-Start

---

## 1. Voraussetzungen

- **USB-Stick:** mindestens **4 GB** (empfohlen: 8–32 GB). Alle Daten auf dem USB-Stick werden beim Schreiben gelöscht.
- **Finales Release-Abbild & Prüfsumme:**
  - `Q190-TV-OS-v1.5-x86_64.iso`
  - `Q190-TV-OS-v1.5-x86_64.iso.sha256sum`
- **Eingabe:** USB-Tastatur oder **M5 Dual-Mode Air Mouse (`620a:0407`)** – Plug & Play ab BIOS/GRUB inkl. 58-Tasten-Mini-QWERTY.
- **Optional für maximale WLAN-Geschwindigkeit:** Beliebiger Linux-kompatibler USB-WLAN-Stick (z. B. MediaTek `MT7601U`, `MT7612U`, `MT7921U`, Realtek `RTW88/RTW89`, Atheros `ath9k_htc`) – wird automatisch priorisiert!

---

## 2. Prüfsumme verifizieren

```powershell
# Windows (PowerShell)
Get-FileHash -Algorithm SHA256 .\Q190-TV-OS-v1.5-x86_64.iso
Get-Content .\Q190-TV-OS-v1.5-x86_64.iso.sha256sum
```

```bash
# Linux / macOS
sha256sum -c Q190-TV-OS-v1.5-x86_64.iso.sha256sum
```

---

## 3. Bootfähigen USB-Stick erstellen

- **Rufus (Windows):** `Q190-TV-OS-v1.5-x86_64.iso` auswählen → **START** → unbedingt **„Im DD-Abbild-Modus schreiben“** wählen.
- **balenaEtcher (Windows/Linux/macOS):** ISO wählen → USB-Stick wählen → **Flash**.
- **Linux `dd`:**
  ```bash
  sudo dd if=Q190-TV-OS-v1.5-x86_64.iso of=/dev/sdX bs=4M status=progress conv=fsync && sync
  ```

---

## 4. BIOS-/UEFI-Einstellungen am Lenovo IdeaCentre Q190

1. USB-Stick in einen USB-Port stecken (bevorzugt rückseitiger USB-2.0-Port).
2. Beim Einschalten wiederholt **`F1`** / **`F2`** drücken:
   - **Security → Secure Boot:** **`Disabled`**
   - **Startup → UEFI/Legacy Boot:** **`Both`** (`UEFI First` + CSM `Enabled`; auch `UEFI Only` für GPT oder `Legacy Only` für MBR möglich)
   - **Devices → SATA Mode:** **`AHCI`**
3. Mit **`F10`** speichern, beim Neustart **`F12`** drücken und den USB-Stick wählen.

---

## 5. Installation auf interne SSD/HDD (Empfohlen: Schnell-Installer)

1. Im Q190-GRUB2-Menü **`Q190 TV OS v1.5 - Schnell-Installer (Deutscher Textmodus, GPT/MBR)`** wählen *(alternativ steht auch der grafische Calamares-Installer zur Verfügung)*.
2. Ziel-SSD/HDD auswählen (der Boot-USB-Stick wird automatisch ausgeblendet).
3. Partitionsschema wählen: **`[1] GPT`** *(empfohlen für UEFI + Hybrid-BIOS)* oder **`[2] MBR / DOS`**.
4. Mit **`JA`** bestätigen, Abschluss abwarten, USB-Stick abziehen und neu starten.

### Boot-Modus jederzeit umschalten (Stiller TV-Start ↔ Diagnose-Ausgabe)
Standard ab v1.5 ist der **stille Smart-TV-Start** ohne Kernel-Text (`Q190_SPLASH=1`):
```sh
q190-boot-mode status    # Aktuellen Modus anzeigen
q190-boot-mode silent    # Stiller Smart-TV-Start (Standard)
q190-boot-mode verbose   # Sichtbare Kernel-Ausgaben (Debugging)
```

---

## 6. Dual-WLAN Auto-Switch (USB-Priorität + Interner Fallback)

**Q190 TV OS v1.5** verwaltet externes und internes WLAN komplett automatisch im Hintergrund (`q190-wifi-mux`, unter **SELinux Enforcing**):

- **USB-WLAN-Stick eingesteckt:** Wird beim Boot und im laufenden Betrieb automatisch als `wlan0` priorisiert (**bis zu 6× schnellerer Download**, `14–20 Mbit/s` gemessen mit `MT7601U`, `2,5 ms` Ping, `0 %` Verlust). Die interne Karte bleibt sauber als `wlan_int` in Bereitschaft.
- **USB-WLAN-Stick abgezogen:** Automatischer Fallback nach **~9 Sekunden** auf die interne `RTL8188EE` (dank 5-Patch-Treiberfix mit fester MAIN-Antenne, `0 %` Ping-Verlust und **9× schnellerem Upload** bis `18,4 Mbit/s`).
- **USB-WLAN-Stick wieder eingesteckt:** Automatischer Rückwechsel nach **~7 Sekunden** auf den externen Adapter.
- **Power-Save-Schutz:** Deaktiviert WLAN-Stromsparmodus (`power_save=off`) und USB-Autosuspend dauerhaft automatisch. Manuelles Ausschalten von WLAN in den TV-Einstellungen wird respektiert.

---

## 7. Google Play Store & einmalige Geräte-Registrierung (`q190-play-cert`)

Q190 TV OS v1.5 enthält im privaten Komplett-ISO ein speziell für den **Intel Celeron 1017U (ohne AES-NI/AVX)** abgestimmtes Google-Paket:
- **Native `x86_64` Google Play Services (GMS) + GSF** + **`armeabi-v7a` Android TV Play Store (`Tubesky` `49.2.23`)** → **0 `SIGILL`-Abstürze** nach der Google-Anmeldung!
- Falls beim ersten Start *„Gerät nicht zertifiziert“* erscheint:
  1. Mit dem Internet verbinden und Play Store 1× öffnen (erzeugt nach 15–60 s die GSF Android-ID).
  2. GSF-ID strikt **read-only** auslesen:
     ```sh
     q190-root-ctl enable --confirm
     /system/xbin/su -c q190-play-cert status
     ```
  3. Die angezeigte dezimale ID unter **`https://www.google.com/android/uncertified/`** registrieren, 5–15 Min. warten, danach `/system/xbin/su -c q190-play-cert reset` (oder Neustart) und Root wieder schließen (`q190-root-ctl disable`).

---

## 8. Wichtige CLI-Befehle im Überblick

| Befehl | Funktion |
|---|---|
| `q190-boot-mode silent\|verbose\|status` | Stiller TV-Start ↔ sichtbare Boot-Konsole |
| `q190-root-ctl status\|enable --confirm\|disable` | Kontrolliertes Opt-in Rooted Debugging (Standard: aus) |
| `q190-root-ctl adb-net-on [port]\|adb-net-off` | Persistentes Netzwerk-ADB aktivieren / deaktivieren |
| `q190-play-cert status\|id\|checkin\|reset` | Google Play GSF-ID auslesen & Zertifizierungs-Hilfe |
| `q190-ota-tool status\|verify\|rollback\|safe-graphics-on\|off` | Signierte Updates, A/B-Rollback & Safe-Graphics |
| `/vendor/bin/q190-audio-setup.sh auto\|hdmi\|spdif\|analog` | Audioausgabe umschalten (HDMI / S/PDIF / 3,5 mm) |
