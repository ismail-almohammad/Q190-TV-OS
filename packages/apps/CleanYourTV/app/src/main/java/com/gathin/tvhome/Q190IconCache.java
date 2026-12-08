package com.gathin.tvhome;

import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.drawable.Drawable;
import android.util.LruCache;

/**
 * Q190 TV OS v1.1 - Bounded, crash-safe icon & banner cache for smooth 60 Hz TV scrolling.
 * Protects against missing resources, broken third-party app icons, and OOM spikes.
 */
public final class Q190IconCache {
    private static final int MAX_ENTRIES = 160;
    private static final LruCache<String, Drawable> CACHE = new LruCache<>(MAX_ENTRIES);

    private Q190IconCache() {
    }

    public static Drawable loadIconSafe(PackageManager pm, ResolveInfo ri, String pkg) {
        if (pkg == null || pkg.isEmpty()) return null;
        Drawable cached = CACHE.get("i:" + pkg);
        if (cached != null) return cached;
        if (pm == null || ri == null) return null;
        try {
            Drawable d = ri.loadIcon(pm);
            if (d != null) {
                CACHE.put("i:" + pkg, d);
            }
            return d;
        } catch (Throwable ignored) {
            // Defend against corrupt third-party APK icon resources or OutOfMemoryError
            return null;
        }
    }

    public static String loadLabelSafe(PackageManager pm, ResolveInfo ri, String fallbackPkg) {
        if (pm != null && ri != null) {
            try {
                CharSequence cs = ri.loadLabel(pm);
                if (cs != null) {
                    String s = cs.toString().trim();
                    if (!s.isEmpty()) return s;
                }
            } catch (Throwable ignored) {
            }
        }
        return (fallbackPkg != null && !fallbackPkg.isEmpty()) ? fallbackPkg : "App";
    }

    public static void evictPackage(String pkg) {
        if (pkg == null || pkg.isEmpty()) return;
        CACHE.remove("i:" + pkg);
        CACHE.remove("b:" + pkg);
    }

    public static void trim(int level) {
        if (level >= 15) {
            CACHE.evictAll();
        } else {
            CACHE.trimToSize(MAX_ENTRIES / 2);
        }
    }

    public static int size() {
        return CACHE.size();
    }
}
