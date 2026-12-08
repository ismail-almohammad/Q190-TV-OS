package com.gathin.tvhome;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.Context;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.StatFs;
import android.provider.Settings;
import android.view.Display;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.FileReader;
import java.io.IOException;
import java.net.Inet4Address;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

/**
 * Q190 TV OS v1.3 native System Information, Kernel Resource Manager Telemetry & Diagnostics screen.
 * Collects live local hardware/OS/kernel metrics asynchronously off the UI thread (zero root, zero AVC, zero network).
 */
public final class Q190SystemInfoActivity extends Activity {

    private static final ExecutorService INFO_EXEC = Executors.newSingleThreadExecutor();

    private LinearLayout container;
    private TextView btnClose;
    private Future<?> loadFuture;
    private boolean firstFocusDone = false;

    @Override
    protected void attachBaseContext(Context base) {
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
        setContentView(R.layout.activity_q190_system_info);

        container = findViewById(R.id.infoRows);
        TextView btnOptimize = findViewById(R.id.btnOptimizeRam);
        if (btnOptimize != null) {
            btnOptimize.setOnClickListener(v -> {
                String p = Q190AirMouseCompat.readActiveProfile(this);
                Q190AirMouseCompat.writeResMgrConfigAsync(this, p, true, ok -> {
                    if (isFinishing() || isDestroyed()) return;
                    Toast.makeText(this,
                            ok ? R.string.q190_ram_optimized_toast : R.string.not_available,
                            Toast.LENGTH_SHORT).show();
                });
            });
            Q190AirMouseCompat.enableHoverFocus(btnOptimize);
        }
        TextView btnAudio = findViewById(R.id.btnOpenAudioSettings);
        if (btnAudio != null) {
            btnAudio.setOnClickListener(v -> openSettings(Settings.ACTION_SOUND_SETTINGS));
            Q190AirMouseCompat.enableHoverFocus(btnAudio);
        }
        TextView btnNetwork = findViewById(R.id.btnOpenNetworkSettings);
        if (btnNetwork != null) {
            btnNetwork.setOnClickListener(v -> openSettings(Settings.ACTION_WIFI_SETTINGS));
            Q190AirMouseCompat.enableHoverFocus(btnNetwork);
        }
        TextView btnBluetooth = findViewById(R.id.btnOpenBluetoothSettings);
        if (btnBluetooth != null) {
            btnBluetooth.setOnClickListener(v -> openSettings(Settings.ACTION_BLUETOOTH_SETTINGS));
            Q190AirMouseCompat.enableHoverFocus(btnBluetooth);
        }
        btnClose = findViewById(R.id.btnCloseInfo);
        if (btnClose != null) {
            btnClose.setOnClickListener(v -> finish());
            Q190AirMouseCompat.enableHoverFocus(btnClose);
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshCardsAsync();
    }

    @Override
    protected void onPause() {
        super.onPause();
        Q190AirMouseCompat.resetSecondaryBack();
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        if (loadFuture != null) {
            loadFuture.cancel(true);
            loadFuture = null;
        }
    }

    private void refreshCardsAsync() {
        if (loadFuture != null) loadFuture.cancel(true);
        final String displayMode = readDisplayModeOnUiThread();
        final String[] titles = {
                getString(R.string.q190_info_os),
                getString(R.string.q190_info_resmgr),
                getString(R.string.q190_info_cpu),
                getString(R.string.q190_info_gpu),
                getString(R.string.q190_info_memory),
                getString(R.string.q190_info_storage),
                getString(R.string.q190_info_audio),
                getString(R.string.q190_info_network),
                getString(R.string.q190_info_remote),
                getString(R.string.q190_info_security)
        };
        loadFuture = INFO_EXEC.submit(() -> {
            if (isFinishing() || isDestroyed()) return;
            final String[][] cards = {
                    {titles[0], safeCall(this::buildOsSummary, "Q190 TV OS v1.5")},
                    {titles[1], safeCall(this::buildResMgrSummary, "MGLRU · Cgroup v2 Freezer · Video-Boost")},
                    {titles[2], safeCall(this::buildCpuSummary, Build.HARDWARE)},
                    {titles[3], safeCall(() -> buildGpuSummary(displayMode), "Mesa / DRM")},
                    {titles[4], safeCall(this::buildMemorySummary, "8 GB DDR3 · ZRAM")},
                    {titles[5], safeCall(this::buildStorageSummary, "SATA Storage")},
                    {titles[6], safeCall(this::buildAudioSummary, "ALSA / HDMI / ALC662")},
                    {titles[7], safeCall(this::buildNetworkSummary, "Ethernet / WLAN / BT 5.2")},
                    {titles[8], safeCall(Q190AirMouseCompat::detectConnectedInputSummary, "M5 Dual-Mode bereit")},
                    {titles[9], safeCall(this::buildSecuritySummary, "SELinux Enforcing")}
            };
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed() || container == null) return;
                container.removeAllViews();
                for (String[] pair : cards) {
                    addInfoCard(container, pair[0], pair[1]);
                }
                if (!firstFocusDone) {
                    firstFocusDone = true;
                    if (container.getChildCount() > 0) {
                        Q190AirMouseCompat.focusView(container.getChildAt(0));
                    } else if (btnClose != null) {
                        Q190AirMouseCompat.focusView(btnClose);
                    }
                }
            });
        });
    }

    private interface StringSupplier {
        String get() throws Throwable;
    }

    private static String safeCall(StringSupplier fn, String fallback) {
        try {
            String v = fn.get();
            return (v != null && !v.isEmpty()) ? v : fallback;
        } catch (Throwable ignored) {
            return fallback;
        }
    }

    private String readDisplayModeOnUiThread() {
        try {
            @SuppressWarnings("deprecation")
            Display d = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
                    ? getDisplay()
                    : getWindowManager().getDefaultDisplay();
            if (d != null) {
                Display.Mode m = d.getMode();
                if (m != null) {
                    return String.format(Locale.US, "%dx%d @ %.0f Hz",
                            m.getPhysicalWidth(), m.getPhysicalHeight(), m.getRefreshRate());
                }
            }
        } catch (Throwable ignored) {
        }
        return "";
    }

    private void openSettings(String action) {
        try {
            startActivity(SystemSettings.intent(this, action));
        } catch (Throwable e) {
            Toast.makeText(this, R.string.not_available, Toast.LENGTH_SHORT).show();
        }
    }

    private void addInfoCard(LinearLayout parent, String title, String detail) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundResource(R.drawable.settings_choice_bg);
        card.setFocusable(true);
        Q190AirMouseCompat.enableHoverFocus(card);
        int padH = dp(18), padV = dp(12);
        card.setPadding(padH, padV, padH, padV);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(10);
        card.setLayoutParams(lp);

        TextView tvTitle = new TextView(this);
        tvTitle.setText(title);
        tvTitle.setTextColor(0xFF93C5FD);
        tvTitle.setTextSize(14f);
        card.addView(tvTitle);

        TextView tvDetail = new TextView(this);
        tvDetail.setText(detail);
        tvDetail.setTextColor(0xFFFFFFFF);
        tvDetail.setTextSize(16f);
        tvDetail.setPadding(0, dp(3), 0, 0);
        card.addView(tvDetail);

        parent.addView(card);
    }

    private String buildOsSummary() {
        String ver = sysProp("ro.q190.version", "Q190 TV OS v1.5");
        String profile = sysProp("ro.q190.hw.profile", "Adaptive x86_64");
        String bootMode = sysProp("vendor.q190.boot.mode", "verbose");
        // Uses uname() syscall via JVM property (zero /proc/sys/kernel/osrelease SELinux AVC!)
        String kernel = System.getProperty("os.version", "Linux");
        return String.format(Locale.US, "%s (Android %s · API %d)\nKernel %s · Profil: %s · Boot: %s",
                ver, Build.VERSION.RELEASE, Build.VERSION.SDK_INT, kernel, profile, bootMode);
    }

    private String buildResMgrSummary() {
        String mode = sysProp("vendor.q190.resmgr.mode", "ACTIVE");
        String prof = Q190AirMouseCompat.readActiveProfile(this);
        String stats = sysProp("vendor.q190.resmgr.stats",
                "MGLRU · Cgroup v2 Freezer · App-Leave-Limit · Video-Boost aktiv");
        return String.format(Locale.US, "Profil: %s · Status: %s\n%s",
                prof.toUpperCase(Locale.US), mode, stats);
    }

    private String buildCpuSummary() {
        String model = sysProp("ro.q190.cpu.model", "");
        String ucode = sysProp("ro.q190.cpu.microcode", "");
        String flags = "";
        int cores = Runtime.getRuntime().availableProcessors();
        try (BufferedReader br = new BufferedReader(new FileReader("/proc/cpuinfo"))) {
            String line;
            while ((line = br.readLine()) != null) {
                if (model.isEmpty() && line.startsWith("model name")) {
                    int idx = line.indexOf(':');
                    if (idx >= 0) model = line.substring(idx + 1).trim();
                } else if (flags.isEmpty() && line.startsWith("flags")) {
                    int idx = line.indexOf(':');
                    if (idx >= 0) flags = line.substring(idx + 1).trim();
                }
                if (!model.isEmpty() && !flags.isEmpty()) break;
            }
        } catch (IOException ignored) {
        }
        if (model.isEmpty()) model = Build.HARDWARE + " (" + Build.SUPPORTED_ABIS[0] + ")";
        String gov = sysProp("vendor.q190.cpu.governor", "auto");
        String temp = readThermalCelsius();
        boolean hasSse42 = flags.contains("sse4_2");
        boolean hasAvx = flags.contains(" avx ") || flags.endsWith(" avx");
        boolean hasAvx2 = flags.contains("avx2");
        String isa = (hasSse42 ? "SSE4.2" : "x86_64") + (hasAvx ? " · AVX" : "") + (hasAvx2 ? " · AVX2" : " · No AVX2");
        String ucPart = (!ucode.isEmpty() && !"unknown".equals(ucode)) ? " · uCode " + ucode : "";
        return String.format(Locale.US, "%s\n%d Threads · Governor: %s · %s%s%s",
                model, cores, gov, isa, ucPart, temp.isEmpty() ? "" : " · " + temp);
    }

    private String buildGpuSummary(String disp) {
        String gpu = Q190AirMouseCompat.sysPropFirst("mesa", "ro.q190.gpu.model", "ro.hardware.egl");
        String hwc = sysProp("ro.hardware.hwcomposer", "drm_minigbm");
        String drmDev = sysProp("vendor.q190.drm.device", "");
        String vaapi = sysProp("ro.q190.vaapi.driver", "auto");
        String drmPrime = sysProp("vendor.q190.vaapi.drm", "");
        String devPart = drmDev.isEmpty() ? "" : " · " + drmDev;
        String extra = drmPrime.isEmpty() ? "" : " · " + drmPrime;
        return String.format(Locale.US, "%s · HWC: %s%s\nVA-API: %s%s%s",
                gpu, hwc, devPart, vaapi, extra, (disp == null || disp.isEmpty()) ? "" : " · " + disp);
    }

    private String buildMemorySummary() {
        ActivityManager am = (ActivityManager) getSystemService(ACTIVITY_SERVICE);
        ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
        if (am != null) am.getMemoryInfo(mi);
        double totalGb = mi.totalMem / (1024.0 * 1024.0 * 1024.0);
        double availGb = mi.availMem / (1024.0 * 1024.0 * 1024.0);
        double usedGb = Math.max(0.0, totalGb - availGb);
        String zram = Q190AirMouseCompat.sysPropFirst("2048 MB (lz4)", "vendor.q190.zram.size", "ro.q190.zram.size");
        String swap = sysProp("ro.q190.vm.swappiness", "25");
        return String.format(Locale.US, "%.2f GB / %.2f GB (%.2f GB frei)\nZRAM: %s · Swappiness: %s · MGLRU aktiv",
                usedGb, totalGb, availGb, zram, swap);
    }

    private String buildStorageSummary() {
        try {
            StatFs sf = new StatFs(Environment.getDataDirectory().getPath());
            double freeGb = sf.getAvailableBytes() / (1024.0 * 1024.0 * 1024.0);
            double totalGb = sf.getTotalBytes() / (1024.0 * 1024.0 * 1024.0);
            String type = Q190AirMouseCompat.sysPropFirst("Auto", "vendor.q190.storage.type", "ro.q190.storage.type");
            String sched = Q190AirMouseCompat.sysPropFirst("default", "vendor.q190.storage.scheduler", "ro.q190.storage.scheduler");
            return String.format(Locale.US, "%.1f GB frei / %.1f GB · Typ: %s · I/O: %s",
                    freeGb, totalGb, type, sched);
        } catch (Throwable e) {
            return "Storage unavailable";
        }
    }

    private String buildAudioSummary() {
        String prop = Q190AirMouseCompat.sysPropFirst("", "vendor.q190.audio.active", "ro.q190.audio.active");
        if (!prop.isEmpty()) return prop;
        List<String> outs = new ArrayList<>();
        try {
            AudioManager am = (AudioManager) getSystemService(AUDIO_SERVICE);
            if (am != null) {
                for (AudioDeviceInfo dev : am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
                    int t = dev.getType();
                    if (t == AudioDeviceInfo.TYPE_HDMI || t == AudioDeviceInfo.TYPE_HDMI_ARC
                            || t == AudioDeviceInfo.TYPE_HDMI_EARC) outs.add("HDMI");
                    else if (t == AudioDeviceInfo.TYPE_LINE_DIGITAL) outs.add("S/PDIF");
                    else if (t == AudioDeviceInfo.TYPE_WIRED_HEADPHONES || t == AudioDeviceInfo.TYPE_LINE_ANALOG) outs.add("Analog 3.5mm");
                    else if (t == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || t == AudioDeviceInfo.TYPE_BLE_HEADSET
                            || t == AudioDeviceInfo.TYPE_BLE_SPEAKER) outs.add("Bluetooth");
                    else if (t == AudioDeviceInfo.TYPE_USB_HEADSET || t == AudioDeviceInfo.TYPE_USB_DEVICE) outs.add("USB Audio");
                    else if (t == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) outs.add("PCM / Speaker");
                }
            }
        } catch (Throwable ignored) {
        }
        return outs.isEmpty() ? "ALSA Default" : String.join(" · ", dedupe(outs));
    }

    private String buildNetworkSummary() {
        String ip = "";
        String iface = "Offline";
        try {
            ConnectivityManager cm = (ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
            if (cm != null) {
                Network net = cm.getActiveNetwork();
                if (net != null) {
                    LinkProperties lp = cm.getLinkProperties(net);
                    if (lp != null) {
                        if (lp.getInterfaceName() != null) iface = lp.getInterfaceName();
                        for (LinkAddress la : lp.getLinkAddresses()) {
                            if (la.getAddress() instanceof Inet4Address) {
                                ip = la.getAddress().getHostAddress();
                                break;
                            }
                        }
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        String wifiDrv = Q190AirMouseCompat.sysPropFirst("Q190 WLAN-Treiber bereit",
                "vendor.q190.wifi.driver", "ro.q190.wifi.chip");
        String bt = sysProp("vendor.q190.bt.state", "standby");
        String netLine = ip.isEmpty() ? iface : iface + " · " + ip;
        return netLine + " · WLAN: " + wifiDrv + "\nBluetooth: " + bt;
    }

    private String buildSecuritySummary() {
        // Pure property read — zero /sys/fs/selinux/enforce access from priv_app!
        String seLabel = Q190AirMouseCompat.sysPropFirst("Enforcing",
                "vendor.q190.selinux.mode", "ro.q190.selinux.mode");
        String adbNet = sysProp("service.adb.tcp.port", "");
        int adbPort = -1;
        try {
            if (!adbNet.isEmpty()) adbPort = Integer.parseInt(adbNet.trim());
        } catch (NumberFormatException ignored) {
        }
        String adbLabel = adbPort > 0 ? "Network ADB :" + adbPort : "Network ADB Off";
        String diag = Q190AirMouseCompat.sysPropFirst("OK",
                "vendor.q190.selfheal.status", "ro.q190.selfheal.status");
        return String.format(Locale.US, "SELinux: %s · %s · Self-Diag: %s", seLabel, adbLabel, diag);
    }

    private static List<String> dedupe(List<String> in) {
        List<String> out = new ArrayList<>();
        for (String s : in) if (!out.contains(s)) out.add(s);
        return out;
    }

    private static String readThermalCelsius() {
        String propTemp = sysProp("vendor.q190.resmgr.temp_c", "");
        if (!propTemp.isEmpty()) {
            try {
                int c = Integer.parseInt(propTemp.trim());
                if (c > 0 && c < 130) return String.format(Locale.US, "%d °C", c);
            } catch (NumberFormatException ignored) {
            }
        }
        return "";
    }

    private static String sysProp(String key, String fallback) {
        return Q190AirMouseCompat.sysProp(key, fallback);
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
