package com.gathin.tvhome;

import org.junit.Test;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.Set;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

/**
 * Q190 TV OS v1.1 - Edge-case, corrupt-settings, uninstalled-app & fuzz tests for CleanYourTV.
 */
public class Q190ResilienceTest {

    @Test
    public void clampIntRecoversFromCorruptValues() {
        assertEquals(4, Q190PrefsGuard.clampInt(-999, 4, 7, 4));
        assertEquals(4, Q190PrefsGuard.clampInt(Integer.MAX_VALUE, 4, 7, 4));
        assertEquals(6, Q190PrefsGuard.clampInt(6, 4, 7, 4));
        assertEquals(5, Q190PrefsGuard.clampInt(0, 7, 4, 5));
    }

    @Test
    public void sanitizeDropsNullsDuplicatesAndUninstalledApps() {
        List<String> corrupt = Arrays.asList(
                null, "", "   ", "org.videolan.vlc", "com.uninstalled.app",
                "org.videolan.vlc", "com.teamsmart.videomanager.tv",
                new String(new char[300]).replace('\0', 'x')
        );
        Set<String> installed = new HashSet<>(Arrays.asList(
                "org.videolan.vlc", "com.teamsmart.videomanager.tv", "org.xbmc.kodi"
        ));
        List<String> clean = Q190PrefsGuard.sanitizePackageOrder(corrupt, installed);
        assertEquals(Arrays.asList("org.videolan.vlc", "com.teamsmart.videomanager.tv"), clean);
    }

    @Test
    public void smartSortingFavoritesAndRecentsDeterministic() {
        List<Q190PrefsGuard.AppItem> apps = Arrays.asList(
                new Q190PrefsGuard.AppItem("org.xbmc.kodi", "Kodi", 100L, false),
                new Q190PrefsGuard.AppItem("org.videolan.vlc", "VLC", 500L, true),
                new Q190PrefsGuard.AppItem("com.m3u.smartphone", "IPTV", 900L, false),
                new Q190PrefsGuard.AppItem("com.empty.label", null, -50L, true),
                null
        );
        Map<String, Long> recents = new HashMap<>();
        recents.put("org.xbmc.kodi", 1200L);

        List<Q190PrefsGuard.AppItem> favFirst = Q190PrefsGuard.sortApps(apps, Q190PrefsGuard.SORT_FAVORITES_FIRST, recents);
        assertEquals(4, favFirst.size());
        assertEquals("org.videolan.vlc", favFirst.get(0).pkg);
        assertEquals("com.empty.label", favFirst.get(1).pkg);
        assertEquals("org.xbmc.kodi", favFirst.get(2).pkg);
        assertEquals("com.m3u.smartphone", favFirst.get(3).pkg);

        List<Q190PrefsGuard.AppItem> byRecent = Q190PrefsGuard.sortApps(apps, Q190PrefsGuard.SORT_RECENT, recents);
        assertEquals("org.xbmc.kodi", byRecent.get(0).pkg);
        assertEquals("com.m3u.smartphone", byRecent.get(1).pkg);
    }

    @Test
    public void fuzz500AppsNeverThrowsOrDropsValidEntries() {
        Random rng = new Random(1902026L);
        List<Q190PrefsGuard.AppItem> items = new ArrayList<>();
        for (int i = 0; i < 500; i++) {
            String pkg = (i % 25 == 0) ? "" : "com.q190.app" + i;
            String lbl = (i % 7 == 0) ? null : "App " + rng.nextInt(1000);
            items.add(new Q190PrefsGuard.AppItem(pkg, lbl, rng.nextLong(), rng.nextBoolean()));
        }
        List<Q190PrefsGuard.AppItem> out = Q190PrefsGuard.sortApps(items, 999, Collections.emptyMap());
        assertEquals(480, out.size());
        assertTrue(out.get(0).favorite);
    }

    @Test
    public void airMouseAndResMgrProfileRoundTripAndSanitize() throws Exception {
        assertEquals("auto", Q190AirMouseCompat.sanitizeProfile(null));
        assertEquals("auto", Q190AirMouseCompat.sanitizeProfile("invalid_profile"));
        assertEquals("video", Q190AirMouseCompat.nextProfile("auto"));
        assertEquals("performance", Q190AirMouseCompat.nextProfile("video"));
        assertEquals("eco", Q190AirMouseCompat.nextProfile("performance"));
        assertEquals("auto", Q190AirMouseCompat.nextProfile("eco"));

        java.io.File tmp = java.io.File.createTempFile("q190_resmgr_test", ".cfg");
        try {
            assertTrue(Q190AirMouseCompat.writeResMgrConfigToFile(tmp, "video", true));
            assertEquals("video", Q190AirMouseCompat.readProfileFromFile(tmp));
            assertEquals(2, Q190AirMouseCompat.readMaxBgAppsFromFile(tmp));
            assertTrue(Q190AirMouseCompat.writeFullResMgrConfigToFile(tmp, "performance", 1, false, "com.example.app"));
            assertEquals("performance", Q190AirMouseCompat.readProfileFromFile(tmp));
            assertEquals(1, Q190AirMouseCompat.readMaxBgAppsFromFile(tmp));
            assertTrue(Q190AirMouseCompat.writeResMgrConfigToFile(tmp, "corrupt_value", false));
            assertEquals("auto", Q190AirMouseCompat.readProfileFromFile(tmp));
            assertEquals(1, Q190AirMouseCompat.readMaxBgAppsFromFile(tmp));
        } finally {
            tmp.delete();
        }

        assertEquals(0, Q190AirMouseCompat.sanitizeMaxBgApps(-5));
        assertEquals(3, Q190AirMouseCompat.sanitizeMaxBgApps(99));
        assertEquals(1, Q190AirMouseCompat.nextMaxBgApps(2));
        assertEquals(0, Q190AirMouseCompat.nextMaxBgApps(1));
        assertEquals(3, Q190AirMouseCompat.nextMaxBgApps(0));
        assertEquals(2, Q190AirMouseCompat.nextMaxBgApps(3));

        Q190AirMouseCompat.LiveOpenApp parsed = Q190AirMouseCompat.parseLiveOpenAppLine("org.xbmc.kodi|185|FRZ");
        assertTrue(parsed != null);
        assertEquals("org.xbmc.kodi", parsed.pkg);
        assertEquals(185, parsed.rssMb);
        assertEquals("FRZ", parsed.state);
        assertEquals(null, Q190AirMouseCompat.parseLiveOpenAppLine(""));
        assertEquals(null, Q190AirMouseCompat.parseLiveOpenAppLine("badformat"));
    }
}
