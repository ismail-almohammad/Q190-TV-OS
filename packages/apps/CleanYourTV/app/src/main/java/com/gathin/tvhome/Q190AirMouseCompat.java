package com.gathin.tvhome;

import android.app.ActivityManager;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.io.IOException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.Consumer;

/**
 * Q190 TV OS v1.4 - M5 Dual-Mode (2.4G + BLE 5.2) Air Mouse & Kernel Resource Manager Bridge.
 *
 * Provides:
 *  - Touch-mode-safe hover-to-focus on TV tiles, dock items, top-bar pills, popups & settings panels
 *  - Right-click (BUTTON_SECONDARY) -> Back navigation across TV activities & PopupWindows
 *  - Cached zero-overhead SystemProperties reader (zero SELinux AVC, zero repeated reflection)
 *  - Atomic SELinux-Enforcing-clean config & Open-App Close IPC bridge to /vendor/bin/q190-resmgrd
 */
final class Q190AirMouseCompat {

    static final String PROFILE_AUTO = "auto";
    static final String PROFILE_VIDEO = "video";
    static final String PROFILE_PERFORMANCE = "performance";
    static final String PROFILE_ECO = "eco";
    static final int DEFAULT_MAX_BG_APPS = 2;

    static final class LiveOpenApp {
        final String pkg;
        final int rssMb;
        final String state; // FG, FRZ, RST, BG

        LiveOpenApp(String pkg, int rssMb, String state) {
            this.pkg = pkg;
            this.rssMb = rssMb;
            this.state = state;
        }
    }

    private static final String CFG_FILENAME = "q190_resmgr.cfg";
    private static final Object CFG_LOCK = new Object();
    private static final ExecutorService CFG_IO = Executors.newSingleThreadExecutor();
    private static volatile Handler sMainHandler;
    private static final Method SYS_PROP_GET = resolveSysPropGet();

    private static void postToMain(Runnable action) {
        if (action == null) return;
        Handler h = sMainHandler;
        if (h == null) {
            Looper main = Looper.getMainLooper();
            if (main != null) {
                h = new Handler(main);
                sMainHandler = h;
            }
        }
        if (h != null) h.post(action);
        else action.run();
    }

    private static final View.OnHoverListener HOVER_FOCUS_LISTENER = (v, event) -> {
        if (event == null || v == null) return false;
        int action = event.getActionMasked();
        if (action == MotionEvent.ACTION_HOVER_ENTER || action == MotionEvent.ACTION_HOVER_MOVE) {
            if (v.isFocusable() && !v.hasFocus()) {
                if (!v.requestFocusFromTouch()) {
                    v.requestFocus();
                }
            }
        }
        return false;
    };

    private static long sSecondaryDownTime = -1L;
    private static long sTrimSeq = 0L;
    private static long sCloseSeq = 0L;

    private Q190AirMouseCompat() { }

    @SuppressWarnings("PrivateApi")
    private static Method resolveSysPropGet() {
        try {
            Class<?> sp = Class.forName("android.os.SystemProperties");
            return sp.getMethod("get", String.class, String.class);
        } catch (Throwable ignored) {
            return null;
        }
    }

    /** Cached SystemProperties.get(key, fallback) wrapper (never throws, zero repeated reflection). */
    static String sysProp(String key, String fallback) {
        if (SYS_PROP_GET == null || key == null) return fallback;
        try {
            String val = (String) SYS_PROP_GET.invoke(null, key, "");
            return (val != null && !val.isEmpty()) ? val : fallback;
        } catch (Throwable ignored) {
            return fallback;
        }
    }

    /** Lazy multi-key lookup: evaluates keys in order and returns the first non-empty property value. */
    static String sysPropFirst(String fallback, String... keys) {
        if (keys != null) {
            for (String k : keys) {
                String v = sysProp(k, "");
                if (!v.isEmpty()) return v;
            }
        }
        return fallback;
    }

    /** Enables smooth touch-mode-safe Air Mouse hover-to-focus on any focusable TV tile, pill, or row. */
    static void enableHoverFocus(View view) {
        if (view != null) {
            view.setOnHoverListener(HOVER_FOCUS_LISTENER);
        }
    }

    /** Focuses a TV view reliably even if the user just clicked/scrolled with an Air Mouse. */
    static void focusView(View view) {
        if (view != null && view.isFocusable()) {
            if (!view.requestFocusFromTouch()) {
                view.requestFocus();
            }
        }
    }

    /** Clears pending right-click state when an Activity pauses or loses window focus. */
    static void resetSecondaryBack() {
        sSecondaryDownTime = -1L;
    }

    /** Handles Air Mouse right-click (MotionEvent.BUTTON_SECONDARY) as TV Back navigation. */
    static boolean handleSecondaryBack(MotionEvent event, Runnable onBack) {
        if (event == null || onBack == null) return false;
        int action = event.getActionMasked();
        if (action == MotionEvent.ACTION_CANCEL) {
            sSecondaryDownTime = -1L;
            return false;
        }
        if (action == MotionEvent.ACTION_BUTTON_PRESS
                && event.getActionButton() == MotionEvent.BUTTON_SECONDARY) {
            sSecondaryDownTime = event.getDownTime();
            return true;
        }
        if (action == MotionEvent.ACTION_BUTTON_RELEASE
                && event.getActionButton() == MotionEvent.BUTTON_SECONDARY) {
            boolean fire = sSecondaryDownTime >= 0L && sSecondaryDownTime == event.getDownTime();
            sSecondaryDownTime = -1L;
            if (fire) onBack.run();
            return true;
        }
        return false;
    }

    /** True when the key event represents Back or Escape (M5 front Return / back QWERTY Esc). */
    static boolean isBackOrEscape(KeyEvent event) {
        if (event == null) return false;
        int code = event.getKeyCode();
        return code == KeyEvent.KEYCODE_BACK || code == KeyEvent.KEYCODE_ESCAPE;
    }

    /** Cycles through Q190 Kernel Resource Manager profiles in order: auto -> video -> performance -> eco. */
    static String nextProfile(String current) {
        if (PROFILE_VIDEO.equals(current)) return PROFILE_PERFORMANCE;
        if (PROFILE_PERFORMANCE.equals(current)) return PROFILE_ECO;
        if (PROFILE_ECO.equals(current)) return PROFILE_AUTO;
        return PROFILE_VIDEO;
    }

    /** Normalizes any arbitrary profile string into one of the four valid kernel manager profiles. */
    static String sanitizeProfile(String raw) {
        if (PROFILE_VIDEO.equals(raw)) return PROFILE_VIDEO;
        if (PROFILE_PERFORMANCE.equals(raw)) return PROFILE_PERFORMANCE;
        if (PROFILE_ECO.equals(raw)) return PROFILE_ECO;
        return PROFILE_AUTO;
    }

    /** Clamps max background apps limit to supported range [0..3]. */
    static int sanitizeMaxBgApps(int raw) {
        if (raw < 0) return 0;
        if (raw > 3) return 3;
        return raw;
    }

    /** Cycles max background apps limit: 2 -> 1 -> 0 -> 3 -> 2. */
    static int nextMaxBgApps(int current) {
        int c = sanitizeMaxBgApps(current);
        if (c == 2) return 1;
        if (c == 1) return 0;
        if (c == 0) return 3;
        return 2;
    }

    /** Parses live open user apps exported by q190-resmgrd via vendor.q190.resmgr.app0..5. */
    static List<LiveOpenApp> readLiveOpenApps() {
        List<LiveOpenApp> out = new ArrayList<>();
        for (int i = 0; i < 6; i++) {
            String raw = sysProp("vendor.q190.resmgr.app" + i, "");
            LiveOpenApp parsed = parseLiveOpenAppLine(raw);
            if (parsed != null) out.add(parsed);
        }
        return out;
    }

    static LiveOpenApp parseLiveOpenAppLine(String raw) {
        if (raw == null || raw.isEmpty()) return null;
        String[] parts = raw.split("\\|");
        if (parts.length < 3 || parts[0].isEmpty()) return null;
        int rss = 0;
        try {
            rss = Integer.parseInt(parts[1].trim());
        } catch (NumberFormatException ignored) {
        }
        return new LiveOpenApp(parts[0].trim(), Math.max(0, rss), parts[2].trim());
    }

    static int readLiveOpenAppCount() {
        String raw = sysProp("vendor.q190.resmgr.app_cnt", "");
        if (!raw.isEmpty()) {
            try {
                return Math.max(0, Integer.parseInt(raw.trim()));
            } catch (NumberFormatException ignored) {
            }
        }
        return readLiveOpenApps().size();
    }

    /** Immediately stops a user app via privileged ActivityManager API if granted, else kills bg procs. */
    static void forceStopOrKillLocal(Context ctx, String pkg) {
        if (ctx == null || pkg == null || pkg.isEmpty() || pkg.equals(ctx.getPackageName())) return;
        try {
            ActivityManager am = (ActivityManager) ctx.getSystemService(Context.ACTIVITY_SERVICE);
            if (am == null) return;
            try {
                Method fs = ActivityManager.class.getMethod("forceStopPackage", String.class);
                fs.invoke(am, pkg);
            } catch (Throwable ignored) {
                try {
                    am.killBackgroundProcesses(pkg);
                } catch (Throwable ignored2) {
                }
            }
        } catch (Throwable ignored) {
        }
    }

    /** Detects whether an external pointer / air mouse or physical keyboard is attached. */
    static String detectConnectedInputSummary() {
        boolean hasPointer = false;
        boolean hasKeyboard = false;
        String namedRemote = "";
        try {
            int[] ids = InputDevice.getDeviceIds();
            if (ids != null) {
                for (int id : ids) {
                    InputDevice dev = InputDevice.getDevice(id);
                    if (dev == null || dev.isVirtual()) continue;
                    int src = dev.getSources();
                    if ((src & InputDevice.SOURCE_MOUSE) == InputDevice.SOURCE_MOUSE) hasPointer = true;
                    if ((src & InputDevice.SOURCE_KEYBOARD) == InputDevice.SOURCE_KEYBOARD) hasKeyboard = true;
                    String name = dev.getName();
                    if (name != null && namedRemote.isEmpty()
                            && (name.contains("M5") || name.contains("BT-REMOTE")
                            || name.contains("XING WEI") || name.contains("Air")
                            || name.contains("2.4G") || name.contains("Remote"))) {
                        namedRemote = name;
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        if (!namedRemote.isEmpty()) return namedRemote + " (Air Mouse + QWERTY)";
        if (hasPointer && hasKeyboard) return "Air Mouse + Tastatur aktiv (M5 2.4G / BT 5.2 bereit)";
        if (hasPointer) return "Zeigergeraet / Air Mouse aktiv (M5 bereit)";
        if (hasKeyboard) return "Tastatur / D-Pad aktiv (M5 2.4G / BT 5.2 bereit)";
        return "M5 Dual-Mode (2.4G USB + BT 5.2) bereit";
    }

    /** Reads the currently saved Q190 Kernel Resource Manager profile from app files. */
    static String readProfile(Context ctx) {
        if (ctx == null) return PROFILE_AUTO;
        return readProfileFromFile(new File(ctx.getFilesDir(), CFG_FILENAME));
    }

    /** Reads active profile preferring live daemon property, falling back to saved config file. */
    static String readActiveProfile(Context ctx) {
        String prop = sysProp("vendor.q190.resmgr.profile", "");
        if (!prop.isEmpty()) return sanitizeProfile(prop);
        return readProfile(ctx);
    }

    static int readMaxBgApps(Context ctx) {
        if (ctx == null) return DEFAULT_MAX_BG_APPS;
        return readMaxBgAppsFromFile(new File(ctx.getFilesDir(), CFG_FILENAME));
    }

    static int readActiveMaxBgApps(Context ctx) {
        String prop = sysProp("vendor.q190.resmgr.bg_limit", "");
        if (!prop.isEmpty()) {
            try {
                return sanitizeMaxBgApps(Integer.parseInt(prop.trim()));
            } catch (NumberFormatException ignored) {
            }
        }
        return readMaxBgApps(ctx);
    }

    static String readProfileFromFile(File file) {
        if (file == null || !file.exists()) return PROFILE_AUTO;
        try (BufferedReader br = new BufferedReader(new FileReader(file))) {
            String line;
            while ((line = br.readLine()) != null) {
                if (line.startsWith("profile=")) {
                    return sanitizeProfile(line.substring(8).trim());
                }
            }
        } catch (IOException ignored) {
        }
        return PROFILE_AUTO;
    }

    static int readMaxBgAppsFromFile(File file) {
        if (file == null || !file.exists()) return DEFAULT_MAX_BG_APPS;
        try (BufferedReader br = new BufferedReader(new FileReader(file))) {
            String line;
            while ((line = br.readLine()) != null) {
                if (line.startsWith("max_bg_apps=")) {
                    return sanitizeMaxBgApps(Integer.parseInt(line.substring(12).trim()));
                }
            }
        } catch (Throwable ignored) {
        }
        return DEFAULT_MAX_BG_APPS;
    }

    private static long readLongKeyFromFile(File file, String prefix) {
        if (file == null || !file.exists()) return 0L;
        try (BufferedReader br = new BufferedReader(new FileReader(file))) {
            String line;
            while ((line = br.readLine()) != null) {
                if (line.startsWith(prefix)) {
                    return Long.parseLong(line.substring(prefix.length()).trim());
                }
            }
        } catch (Throwable ignored) {
        }
        return 0L;
    }

    static void writeResMgrConfigAsync(Context ctx, String profile, boolean triggerTrim, Consumer<Boolean> callback) {
        if (ctx == null) {
            if (callback != null) postToMain(() -> callback.accept(false));
            return;
        }
        final File target = new File(ctx.getApplicationContext().getFilesDir(), CFG_FILENAME);
        CFG_IO.execute(() -> {
            int maxBg = readMaxBgAppsFromFile(target);
            boolean ok = writeFullResMgrConfigToFile(target, profile, maxBg, triggerTrim, null);
            if (callback != null) postToMain(() -> callback.accept(ok));
        });
    }

    static void writeMaxBgAppsAsync(Context ctx, int maxBgApps, Consumer<Boolean> callback) {
        if (ctx == null) {
            if (callback != null) postToMain(() -> callback.accept(false));
            return;
        }
        final File target = new File(ctx.getApplicationContext().getFilesDir(), CFG_FILENAME);
        final int cleanMax = sanitizeMaxBgApps(maxBgApps);
        CFG_IO.execute(() -> {
            String prof = readProfileFromFile(target);
            boolean ok = writeFullResMgrConfigToFile(target, prof, cleanMax, true, null);
            if (callback != null) postToMain(() -> callback.accept(ok));
        });
    }

    /** Sends an instant Close-App (pkg) or Close-All ("ALL") command to q190-resmgrd. */
    static void requestCloseAppAsync(Context ctx, String pkgOrAll, Consumer<Boolean> callback) {
        if (ctx == null || pkgOrAll == null || pkgOrAll.isEmpty()) {
            if (callback != null) postToMain(() -> callback.accept(false));
            return;
        }
        final File target = new File(ctx.getApplicationContext().getFilesDir(), CFG_FILENAME);
        CFG_IO.execute(() -> {
            String prof = readProfileFromFile(target);
            int maxBg = readMaxBgAppsFromFile(target);
            boolean ok = writeFullResMgrConfigToFile(target, prof, maxBg, "ALL".equals(pkgOrAll), pkgOrAll);
            if (callback != null) postToMain(() -> callback.accept(ok));
        });
    }

    static boolean writeResMgrConfig(Context ctx, String profile, boolean triggerTrim) {
        if (ctx == null) return false;
        File target = new File(ctx.getFilesDir(), CFG_FILENAME);
        return writeResMgrConfigToFile(target, profile, triggerTrim);
    }

    static boolean writeResMgrConfigToFile(File target, String profile, boolean triggerTrim) {
        int maxBg = readMaxBgAppsFromFile(target);
        return writeFullResMgrConfigToFile(target, profile, maxBg, triggerTrim, null);
    }

    static boolean writeFullResMgrConfigToFile(File target, String profile, int maxBgApps,
                                               boolean triggerTrim, String closePkg) {
        if (target == null) return false;
        synchronized (CFG_LOCK) {
            String clean = sanitizeProfile(profile);
            int cleanMax = sanitizeMaxBgApps(maxBgApps);
            long baseTrim = Math.max(sTrimSeq, readLongKeyFromFile(target, "trim_seq="));
            if (triggerTrim) baseTrim = Math.max(1L, baseTrim + 1L);
            sTrimSeq = baseTrim;

            long baseClose = Math.max(sCloseSeq, readLongKeyFromFile(target, "close_seq="));
            String safeClosePkg = "";
            if (closePkg != null && !closePkg.isEmpty()) {
                baseClose = Math.max(1L, baseClose + 1L);
                safeClosePkg = closePkg.replaceAll("[^A-Za-z0-9._]", "");
            }
            sCloseSeq = baseClose;

            StringBuilder sb = new StringBuilder();
            sb.append("profile=").append(clean).append('\n');
            sb.append("max_bg_apps=").append(cleanMax).append('\n');
            sb.append("trim_seq=").append(baseTrim).append('\n');
            if (baseClose > 0L) {
                sb.append("close_seq=").append(baseClose).append('\n');
                if (!safeClosePkg.isEmpty()) {
                    sb.append("close_pkg=").append(safeClosePkg).append('\n');
                }
            }
            String payload = sb.toString();

            File tmp = new File(target.getParentFile(), target.getName() + ".tmp");
            try (FileOutputStream fos = new FileOutputStream(tmp)) {
                fos.write(payload.getBytes(StandardCharsets.UTF_8));
                fos.getFD().sync();
            } catch (IOException e) {
                tmp.delete();
                return false;
            }
            tmp.setReadable(true, false);
            try {
                java.nio.file.Files.move(tmp.toPath(), target.toPath(),
                        java.nio.file.StandardCopyOption.REPLACE_EXISTING,
                        java.nio.file.StandardCopyOption.ATOMIC_MOVE);
            } catch (IOException e) {
                try {
                    java.nio.file.Files.move(tmp.toPath(), target.toPath(),
                            java.nio.file.StandardCopyOption.REPLACE_EXISTING);
                } catch (IOException e2) {
                    if (!tmp.renameTo(target)) {
                        tmp.delete();
                        return false;
                    }
                }
            }
            target.setReadable(true, false);
            return true;
        }
    }
}
