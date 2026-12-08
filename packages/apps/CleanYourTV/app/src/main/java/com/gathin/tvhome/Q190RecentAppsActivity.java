package com.gathin.tvhome;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

/**
 * Q190 TV OS v1.4 - Native Open Apps & Background Process Manager.
 * Shows live running user apps with RAM & state, lets the user close individual apps or close all
 * with 1 click (remote D-Pad or M5 Air Mouse), and lets the user toggle the max-background-apps
 * auto-close limit (default: 2).
 */
public final class Q190RecentAppsActivity extends Activity {

    private static final ExecutorService IO_EXEC = Executors.newSingleThreadExecutor();
    private Future<?> loadFuture;
    private LinearLayout rows;
    private TextView subtitle;
    private TextView btnCloseAll;
    private TextView btnBgLimit;
    private int currentMaxBg = Q190AirMouseCompat.DEFAULT_MAX_BG_APPS;
    private final List<OpenEntry> currentEntries = new ArrayList<>();

    private static final class OpenEntry {
        final String pkg;
        final String label;
        final int rssMb;
        final String state;
        final Drawable icon;

        OpenEntry(String pkg, String label, int rssMb, String state, Drawable icon) {
            this.pkg = pkg;
            this.label = label;
            this.rssMb = rssMb;
            this.state = state;
            this.icon = icon;
        }
    }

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
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        reloadAsync();
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        setContentView(R.layout.activity_q190_recent_apps);

        View scrim = findViewById(R.id.scrim);
        if (scrim != null) scrim.setOnClickListener(v -> finish());
        View panel = findViewById(R.id.panel);
        if (panel != null) panel.setOnClickListener(v -> { /* consume click inside glass card */ });

        rows = findViewById(R.id.rows);
        subtitle = findViewById(R.id.recentSubtitle);
        btnCloseAll = findViewById(R.id.btnCloseAll);
        btnBgLimit = findViewById(R.id.btnBgLimit);
        if (rows == null) {
            finish();
            return;
        }

        currentMaxBg = Q190AirMouseCompat.readActiveMaxBgApps(this);
        updateHeader();

        if (btnCloseAll != null) {
            Q190AirMouseCompat.enableHoverFocus(btnCloseAll);
            btnCloseAll.setOnClickListener(v -> closeAllApps());
        }
        if (btnBgLimit != null) {
            Q190AirMouseCompat.enableHoverFocus(btnBgLimit);
            btnBgLimit.setOnClickListener(v -> cycleBgLimit());
        }

        reloadAsync();
    }

    private void updateHeader() {
        double availGb = readFreeRamGb();
        if (subtitle != null) {
            subtitle.setText(getString(R.string.q190_recent_subtitle, availGb, currentMaxBg));
        }
        if (btnBgLimit != null) {
            btnBgLimit.setText(currentMaxBg == 0
                    ? getString(R.string.q190_recent_limit_zero)
                    : getString(R.string.q190_recent_limit_btn, currentMaxBg));
        }
    }

    private double readFreeRamGb() {
        try {
            ActivityManager am = (ActivityManager) getSystemService(ACTIVITY_SERVICE);
            if (am != null) {
                ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
                am.getMemoryInfo(mi);
                return mi.availMem / (1024.0 * 1024.0 * 1024.0);
            }
        } catch (Throwable ignored) {
        }
        return 0.0;
    }

    private void cycleBgLimit() {
        currentMaxBg = Q190AirMouseCompat.nextMaxBgApps(currentMaxBg);
        updateHeader();
        final int target = currentMaxBg;
        Q190AirMouseCompat.writeMaxBgAppsAsync(this, target, ok -> {
            if (isFinishing() || isDestroyed()) return;
            String msg = (target == 0)
                    ? getString(R.string.q190_recent_limit_zero_toast)
                    : getString(R.string.q190_recent_limit_toast, target);
            Toast.makeText(this, ok ? msg : getString(R.string.not_available), Toast.LENGTH_SHORT).show();
            rows.postDelayed(this::reloadAsync, 900);
        });
    }

    private void closeSingleApp(OpenEntry entry) {
        if (entry == null) return;
        Q190AirMouseCompat.forceStopOrKillLocal(this, entry.pkg);
        Q190AirMouseCompat.requestCloseAppAsync(this, entry.pkg, null);
        currentEntries.remove(entry);
        renderRows();
        updateHeader();
        Toast.makeText(this, getString(R.string.q190_recent_closed_toast, entry.label),
                Toast.LENGTH_SHORT).show();
        rows.postDelayed(this::updateHeader, 800);
    }

    private void closeAllApps() {
        for (OpenEntry e : new ArrayList<>(currentEntries)) {
            Q190AirMouseCompat.forceStopOrKillLocal(this, e.pkg);
        }
        Q190AirMouseCompat.requestCloseAppAsync(this, "ALL", null);
        currentEntries.clear();
        renderRows();
        updateHeader();
        Toast.makeText(this, R.string.q190_recent_closed_all_toast, Toast.LENGTH_SHORT).show();
        rows.postDelayed(this::updateHeader, 900);
    }

    private void reloadAsync() {
        if (loadFuture != null) loadFuture.cancel(true);
        loadFuture = IO_EXEC.submit(() -> {
            List<OpenEntry> loaded = loadOpenAppsSafe();
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) return;
                currentEntries.clear();
                currentEntries.addAll(loaded);
                updateHeader();
                renderRows();
            });
        });
    }

    private void renderRows() {
        rows.removeAllViews();
        if (currentEntries.isEmpty()) {
            View empty = getLayoutInflater().inflate(R.layout.item_input, rows, false);
            ((ImageView) empty.findViewById(R.id.icon)).setImageResource(R.drawable.ic_recent);
            ((TextView) empty.findViewById(R.id.title)).setText(R.string.q190_recent_empty_title);
            empty.findViewById(R.id.dot).setVisibility(View.GONE);
            TextView st = empty.findViewById(R.id.status);
            st.setText(R.string.q190_recent_empty_hint);
            empty.setOnClickListener(v -> finish());
            Q190AirMouseCompat.enableHoverFocus(empty);
            rows.addView(empty);
            if (btnBgLimit != null) Q190AirMouseCompat.focusView(btnBgLimit);
            else Q190AirMouseCompat.focusView(empty);
            return;
        }

        for (OpenEntry entry : currentEntries) {
            View row = getLayoutInflater().inflate(R.layout.item_q190_recent_app, rows, false);
            View appMain = row.findViewById(R.id.appMain);
            View btnClose = row.findViewById(R.id.btnCloseApp);
            ImageView iv = row.findViewById(R.id.icon);
            if (entry.icon != null) iv.setImageDrawable(entry.icon);
            else iv.setImageResource(R.drawable.ic_apps);
            ((TextView) row.findViewById(R.id.title)).setText(entry.label);
            ((TextView) row.findViewById(R.id.status)).setText(describeState(entry));

            appMain.setOnClickListener(v -> launch(entry.pkg, entry.label));
            appMain.setOnKeyListener((v, keyCode, event) -> {
                if (event.getAction() == KeyEvent.ACTION_UP
                        && (keyCode == KeyEvent.KEYCODE_DEL
                        || keyCode == KeyEvent.KEYCODE_FORWARD_DEL
                        || keyCode == KeyEvent.KEYCODE_MENU)) {
                    closeSingleApp(entry);
                    return true;
                }
                return false;
            });
            btnClose.setOnClickListener(v -> closeSingleApp(entry));

            Q190AirMouseCompat.enableHoverFocus(appMain);
            Q190AirMouseCompat.enableHoverFocus(btnClose);
            rows.addView(row);
        }

        View firstClose = rows.getChildAt(0).findViewById(R.id.btnCloseApp);
        Q190AirMouseCompat.focusView(firstClose != null ? firstClose : rows.getChildAt(0));
    }

    private String describeState(OpenEntry entry) {
        String st;
        if ("FG".equals(entry.state)) st = getString(R.string.q190_state_active);
        else if ("FRZ".equals(entry.state)) st = getString(R.string.q190_state_frozen);
        else if ("RST".equals(entry.state)) st = getString(R.string.q190_state_restricted);
        else st = getString(R.string.q190_state_bg);
        if (entry.rssMb > 0) return entry.rssMb + " MB · " + st;
        return st;
    }

    private boolean isHiddenCorePkg(String pkg) {
        if (pkg == null || pkg.isEmpty() || pkg.equals(getPackageName())) return true;
        return pkg.startsWith(".")
                || pkg.startsWith("android.")
                || pkg.startsWith("com.google.process.")
                || "com.android.systemui".equals(pkg)
                || "com.android.tv.settings".equals(pkg)
                || "com.android.settings".equals(pkg)
                || "com.android.rkpdapp".equals(pkg)
                || "com.google.android.gms".equals(pkg)
                || "com.google.android.gsf".equals(pkg);
    }

    private List<OpenEntry> loadOpenAppsSafe() {
        List<OpenEntry> list = new ArrayList<>();
        try {
            PackageManager pm = getPackageManager();
            if (pm == null) return list;

            Map<String, ResolveInfo> resolveMap = new HashMap<>();
            Intent[] queries = {
                    new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LEANBACK_LAUNCHER),
                    new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            };
            for (Intent q : queries) {
                if (isFinishing() || isDestroyed() || Thread.currentThread().isInterrupted()) return list;
                List<ResolveInfo> resolved = pm.queryIntentActivities(q, 0);
                if (resolved == null) continue;
                for (ResolveInfo ri : resolved) {
                    if (ri == null || ri.activityInfo == null || ri.activityInfo.packageName == null) continue;
                    resolveMap.putIfAbsent(ri.activityInfo.packageName, ri);
                }
            }

            Set<String> seen = new HashSet<>();
            // 1. Primary source: live running user apps from q190-resmgrd (accurate PID/RAM/Frozen state!)
            for (Q190AirMouseCompat.LiveOpenApp live : Q190AirMouseCompat.readLiveOpenApps()) {
                if (isHiddenCorePkg(live.pkg) || !seen.add(live.pkg)) continue;
                ResolveInfo ri = resolveMap.get(live.pkg);
                if (ri == null) continue;
                String label = Q190IconCache.loadLabelSafe(pm, ri, live.pkg);
                Drawable icon = Q190IconCache.loadIconSafe(pm, ri, live.pkg);
                list.add(new OpenEntry(live.pkg, label, live.rssMb, live.state, icon));
            }

            // 2. Supplement with Android ActivityManager recent tasks if any non-exempt app is still cached
            try {
                ActivityManager am = (ActivityManager) getSystemService(ACTIVITY_SERVICE);
                if (am != null) {
                    @SuppressWarnings("deprecation")
                    List<ActivityManager.RecentTaskInfo> tasks = am.getRecentTasks(8, 0);
                    if (tasks != null) {
                        for (ActivityManager.RecentTaskInfo t : tasks) {
                            if (t == null || t.baseIntent == null || t.baseIntent.getComponent() == null) continue;
                            String pkg = t.baseIntent.getComponent().getPackageName();
                            if (isHiddenCorePkg(pkg) || !seen.add(pkg)) continue;
                            ResolveInfo ri = resolveMap.get(pkg);
                            if (ri == null) continue;
                            String label = Q190IconCache.loadLabelSafe(pm, ri, pkg);
                            Drawable icon = Q190IconCache.loadIconSafe(pm, ri, pkg);
                            list.add(new OpenEntry(pkg, label, 0, "BG", icon));
                        }
                    }
                }
            } catch (Throwable ignored) {
            }
        } catch (Throwable ignored) {
        }
        return list;
    }

    private static String loadAppLabel(PackageManager pm, String pkg) {
        try {
            CharSequence cs = pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0));
            if (cs != null && cs.length() > 0) return cs.toString();
        } catch (Throwable ignored) {
        }
        return pkg;
    }

    private static Drawable loadAppIcon(PackageManager pm, String pkg) {
        try {
            return pm.getApplicationIcon(pkg);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private void launch(String pkg, String label) {
        try {
            PackageManager pm = getPackageManager();
            Intent intent = pm.getLeanbackLaunchIntentForPackage(pkg);
            if (intent == null) intent = pm.getLaunchIntentForPackage(pkg);
            if (intent == null) {
                Q190IconCache.evictPackage(pkg);
                Toast.makeText(this, getString(R.string.cant_open, label), Toast.LENGTH_SHORT).show();
                finish();
                return;
            }
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            LastOpened.record(this, pkg);
        } catch (Throwable e) {
            Toast.makeText(this, getString(R.string.cant_open, label), Toast.LENGTH_SHORT).show();
        }
        finish();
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
}
