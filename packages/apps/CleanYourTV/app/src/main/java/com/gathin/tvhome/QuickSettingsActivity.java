package com.gathin.tvhome;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Bundle;
import android.provider.Settings;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

/**
 * Q190 TV OS v1.3 Quick Control Panel: instant remote & M5 Air Mouse access to Wi-Fi/LAN,
 * Bluetooth 5.2 pairing, Audio output, Display, Kernel Resource Manager profiles & instant
 * RAM optimization, Recent Apps, System Information, Design/Launcher Settings, and TV Settings.
 */
public final class QuickSettingsActivity extends Activity {
    private String currentProfile;

    @Override
    protected void attachBaseContext(android.content.Context base) {
        super.attachBaseContext(LauncherLocale.wrap(base));
    }

    @Override
    public boolean dispatchGenericMotionEvent(MotionEvent event) {
        if (Q190AirMouseCompat.handleSecondaryBack(event, this::finish)) return true;
        return super.dispatchGenericMotionEvent(event);
    }

    @Override
    public boolean onKeyUp(int keyCode, KeyEvent event) {
        if (Q190AirMouseCompat.isBackOrEscape(event) && !event.isCanceled()) {
            finish();
            return true;
        }
        return super.onKeyUp(keyCode, event);
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        setContentView(R.layout.activity_quick_settings);
        if (getResources().getBoolean(R.bool.rtl_menu_bar)) {
            View panel = findViewById(R.id.panel);
            if (panel != null && panel.getLayoutParams() instanceof android.widget.FrameLayout.LayoutParams) {
                android.widget.FrameLayout.LayoutParams position =
                        (android.widget.FrameLayout.LayoutParams) panel.getLayoutParams();
                position.gravity = android.view.Gravity.TOP | android.view.Gravity.LEFT;
                int inset = position.getMarginEnd();
                position.setMarginEnd(0);
                position.setMargins(inset, position.topMargin, 0, position.bottomMargin);
                panel.setLayoutParams(position);
            }
        }
        View scrim = findViewById(R.id.scrim);
        if (scrim != null) scrim.setOnClickListener(v -> finish());
        LinearLayout rows = findViewById(R.id.rows);
        if (rows == null) {
            finish();
            return;
        }

        int openCnt = Q190AirMouseCompat.readLiveOpenAppCount();
        int maxBg = Q190AirMouseCompat.readActiveMaxBgApps(this);
        String openBadge = openCnt + " / max. " + maxBg;
        addRow(rows, R.drawable.ic_recent, R.string.quick_close_apps, openBadge,
                new Intent(this, Q190RecentAppsActivity.class));
        addActionRow(rows, R.drawable.ic_apps, R.string.quick_close_all_apps, null, v -> {
            Q190AirMouseCompat.requestCloseAppAsync(this, "ALL", ok -> {
                if (isFinishing() || isDestroyed()) return;
                Toast.makeText(this,
                        ok ? R.string.q190_recent_closed_all_toast : R.string.not_available,
                        Toast.LENGTH_SHORT).show();
            });
            finish();
        });

        addRow(rows, R.drawable.ic_wifi, R.string.quick_network, activeNetworkBadge(),
                SystemSettings.intent(this, Settings.ACTION_WIFI_SETTINGS));
        addRow(rows, R.drawable.ic_bluetooth, R.string.quick_bluetooth, "M5 / BT 5.2",
                SystemSettings.intent(this, Settings.ACTION_BLUETOOTH_SETTINGS));
        addRow(rows, R.drawable.ic_audio, R.string.quick_audio, activeAudioOutputBadge(),
                SystemSettings.intent(this, Settings.ACTION_SOUND_SETTINGS));
        addRow(rows, R.drawable.ic_picture, R.string.quick_picture, null,
                SystemSettings.displayIntent(this));

        currentProfile = Q190AirMouseCompat.readActiveProfile(this);
        View profRow = addActionRow(rows, R.drawable.ic_system_info, R.string.quick_resmgr_profile,
                profileLabel(currentProfile), null);
        TextView profStatus = profRow.findViewById(R.id.status);
        profRow.setOnClickListener(v -> {
            final String next = Q190AirMouseCompat.nextProfile(currentProfile);
            currentProfile = next;
            if (profStatus != null) {
                profStatus.setText(profileLabel(next));
                profStatus.setVisibility(View.VISIBLE);
            }
            Q190AirMouseCompat.writeResMgrConfigAsync(this, next, true, ok -> {
                if (isFinishing() || isDestroyed()) return;
                if (ok) {
                    Toast.makeText(this, getString(R.string.q190_resmgr_switched, profileLabel(next)),
                            Toast.LENGTH_SHORT).show();
                } else {
                    Toast.makeText(this, R.string.not_available, Toast.LENGTH_SHORT).show();
                }
            });
        });

        addRow(rows, R.drawable.ic_system_info, R.string.quick_system_info, "Q190 v1.4",
                new Intent(this, Q190SystemInfoActivity.class));
        addRow(rows, R.drawable.ic_apps, R.string.quick_apps, getString(R.string.quick_apps_hint),
                SystemSettings.intent(this, Settings.ACTION_MANAGE_APPLICATIONS_SETTINGS));
        addRow(rows, R.drawable.ic_home_settings, R.string.launcher_settings, null,
                new Intent(this, MainActivity.class).setAction(MainActivity.ACTION_LAUNCHER_SETTINGS));
        addRow(rows, R.drawable.ic_settings, R.string.tv_settings, null,
                SystemSettings.intent(this, Settings.ACTION_SETTINGS));

        if (rows.getChildCount() > 0) Q190AirMouseCompat.focusView(rows.getChildAt(0));
    }

    private String profileLabel(String p) {
        if (Q190AirMouseCompat.PROFILE_VIDEO.equals(p)) return getString(R.string.q190_prof_video);
        if (Q190AirMouseCompat.PROFILE_PERFORMANCE.equals(p)) return getString(R.string.q190_prof_perf);
        if (Q190AirMouseCompat.PROFILE_ECO.equals(p)) return getString(R.string.q190_prof_eco);
        return getString(R.string.q190_prof_auto);
    }

    private String activeNetworkBadge() {
        try {
            ConnectivityManager cm = (ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
            if (cm == null) return null;
            boolean hasLan = false, hasWifi = false, hasVpn = false, hasAny = false;
            @SuppressWarnings("deprecation")
            Network[] all = cm.getAllNetworks();
            if (all != null) {
                for (Network n : all) {
                    NetworkCapabilities caps = cm.getNetworkCapabilities(n);
                    if (caps == null) continue;
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                        hasVpn = true;
                        continue;
                    }
                    if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) continue;
                    hasAny = true;
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) hasLan = true;
                    else if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) hasWifi = true;
                }
            }
            if (!hasAny) {
                Network active = cm.getActiveNetwork();
                if (active == null) return "Offline";
                NetworkCapabilities caps = cm.getNetworkCapabilities(active);
                if (caps == null) return null;
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) hasLan = true;
                else if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) hasWifi = true;
                else if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) hasVpn = true;
                else hasAny = true;
            }
            String base = hasLan ? "LAN" : hasWifi ? "WLAN" : (hasAny || hasVpn) ? "Online" : "Offline";
            return hasVpn && !"Online".equals(base) ? base + " · VPN" : base;
        } catch (Throwable ignored) {
            return null;
        }
    }

    private String activeAudioOutputBadge() {
        try {
            AudioManager am = (AudioManager) getSystemService(AUDIO_SERVICE);
            if (am == null) return null;
            boolean hasBt = false, hasUsb = false, hasHdmi = false, hasSpdif = false, hasAnalog = false;
            for (AudioDeviceInfo dev : am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
                int t = dev.getType();
                if (t == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || t == AudioDeviceInfo.TYPE_BLE_HEADSET
                        || t == AudioDeviceInfo.TYPE_BLE_SPEAKER) hasBt = true;
                else if (t == AudioDeviceInfo.TYPE_USB_HEADSET || t == AudioDeviceInfo.TYPE_USB_DEVICE) hasUsb = true;
                else if (t == AudioDeviceInfo.TYPE_HDMI || t == AudioDeviceInfo.TYPE_HDMI_ARC
                        || t == AudioDeviceInfo.TYPE_HDMI_EARC) hasHdmi = true;
                else if (t == AudioDeviceInfo.TYPE_LINE_DIGITAL) hasSpdif = true;
                else if (t == AudioDeviceInfo.TYPE_WIRED_HEADPHONES || t == AudioDeviceInfo.TYPE_LINE_ANALOG) hasAnalog = true;
            }
            if (hasBt) return "BT";
            if (hasUsb) return "USB";
            if (hasHdmi) return "HDMI";
            if (hasSpdif) return "S/PDIF";
            if (hasAnalog) return "3.5mm";
        } catch (Throwable ignored) {
        }
        return null;
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        finish();
    }

    @Override
    @SuppressWarnings("deprecation")
    protected void onPause() {
        super.onPause();
        Q190AirMouseCompat.resetSecondaryBack();
        finish();
        overridePendingTransition(0, 0);
    }

    private void addRow(LinearLayout rows, int icon, int title, String statusText, Intent target) {
        addActionRow(rows, icon, title, statusText, v -> {
            try {
                startActivity(target.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            } catch (ActivityNotFoundException | SecurityException e) {
                Toast.makeText(this, R.string.not_available, Toast.LENGTH_SHORT).show();
            }
            finish();
        });
    }

    private View addActionRow(LinearLayout rows, int icon, int title, String statusText, View.OnClickListener onClick) {
        View row = getLayoutInflater().inflate(R.layout.item_input, rows, false);
        ((ImageView) row.findViewById(R.id.icon)).setImageResource(icon);
        ((TextView) row.findViewById(R.id.title)).setText(title);
        row.findViewById(R.id.dot).setVisibility(View.GONE);
        TextView hint = row.findViewById(R.id.status);
        if (statusText != null && !statusText.isEmpty()) hint.setText(statusText);
        else hint.setVisibility(View.GONE);
        if (onClick != null) row.setOnClickListener(onClick);
        Q190AirMouseCompat.enableHoverFocus(row);
        rows.addView(row);
        return row;
    }
}
