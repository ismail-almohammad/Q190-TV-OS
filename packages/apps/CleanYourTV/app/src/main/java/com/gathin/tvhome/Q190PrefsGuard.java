package com.gathin.tvhome;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Q190 TV OS v1.1 - Defensive preferences sanitiser & smart TV app sorting engine.
 * Pure Java (JVM unit-testable without Robolectric) for fuzz/edge-case verification.
 */
public final class Q190PrefsGuard {
    public static final int SORT_ALPHA = 0;
    public static final int SORT_RECENT = 1;
    public static final int SORT_FAVORITES_FIRST = 2;

    public static final class AppItem {
        public final String pkg;
        public final String label;
        public final long lastOpenedMs;
        public final boolean favorite;

        public AppItem(String pkg, String label, long lastOpenedMs, boolean favorite) {
            this.pkg = (pkg != null) ? pkg : "";
            this.label = (label != null && !label.trim().isEmpty()) ? label.trim() : this.pkg;
            this.lastOpenedMs = Math.max(0L, lastOpenedMs);
            this.favorite = favorite;
        }
    }

    private Q190PrefsGuard() {
    }

    /** Clamps integer preferences corrupted by disk/XML faults into safe UI bounds. */
    public static int clampInt(int raw, int min, int max, int fallback) {
        if (min > max) return fallback;
        if (raw < min || raw > max) return fallback;
        return raw;
    }

    /** Sanitises persisted package-order lists: drops nulls, blanks, duplicates, and uninstalled apps. */
    public static List<String> sanitizePackageOrder(List<String> savedOrder, Set<String> installedPackages) {
        if (savedOrder == null || savedOrder.isEmpty() || installedPackages == null || installedPackages.isEmpty()) {
            return Collections.emptyList();
        }
        List<String> out = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for (String pkg : savedOrder) {
            if (pkg == null) continue;
            String clean = pkg.trim();
            if (clean.isEmpty() || clean.length() > 256) continue;
            if (installedPackages.contains(clean) && seen.add(clean)) {
                out.add(clean);
            }
        }
        return out;
    }

    /** Deterministic, null-safe smart sorting for TV launcher grids. */
    public static List<AppItem> sortApps(List<AppItem> input, int mode, Map<String, Long> recentMap) {
        if (input == null || input.isEmpty()) return Collections.emptyList();
        List<AppItem> copy = new ArrayList<>(input.size());
        for (AppItem item : input) {
            if (item != null && !item.pkg.isEmpty()) copy.add(item);
        }
        final int safeMode = clampInt(mode, SORT_ALPHA, SORT_FAVORITES_FIRST, SORT_FAVORITES_FIRST);
        Comparator<AppItem> cmp = (a, b) -> {
            if (safeMode == SORT_FAVORITES_FIRST && a.favorite != b.favorite) {
                return a.favorite ? -1 : 1;
            }
            if (safeMode == SORT_RECENT || safeMode == SORT_FAVORITES_FIRST) {
                long ta = recentTime(a, recentMap);
                long tb = recentTime(b, recentMap);
                if (ta != tb) return Long.compare(tb, ta);
            }
            int byName = a.label.toLowerCase(Locale.ROOT).compareTo(b.label.toLowerCase(Locale.ROOT));
            if (byName != 0) return byName;
            return a.pkg.compareTo(b.pkg);
        };
        Collections.sort(copy, cmp);
        return copy;
    }

    private static long recentTime(AppItem item, Map<String, Long> recentMap) {
        long t = item.lastOpenedMs;
        if (recentMap != null) {
            Long v = recentMap.get(item.pkg);
            if (v != null && v > t) t = v;
        }
        return Math.max(0L, t);
    }
}
