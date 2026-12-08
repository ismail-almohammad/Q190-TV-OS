package com.gathin.tvhome;

import org.junit.Test;
import static org.junit.Assert.*;

public class Q190ThemesTest {
    @Test
    public void sanitizePresetFallsBackToObsidian() {
        assertEquals(Q190Themes.PRESET_OBSIDIAN, Q190Themes.sanitizePreset(null));
        assertEquals(Q190Themes.PRESET_OBSIDIAN, Q190Themes.sanitizePreset("unknown"));
        assertEquals(Q190Themes.PRESET_MIDNIGHT, Q190Themes.sanitizePreset("midnight"));
        assertEquals(Q190Themes.PRESET_AURORA, Q190Themes.sanitizePreset("aurora"));
        assertEquals(Q190Themes.PRESET_CINEMA, Q190Themes.sanitizePreset("cinema"));
    }

    @Test
    public void presetColorsAndSkyValuesAreDistinct() {
        assertEquals(0xFF07090D, Q190Themes.backgroundColor(Q190Themes.PRESET_OBSIDIAN, 0));
        assertEquals(0xFF0A1220, Q190Themes.backgroundColor(Q190Themes.PRESET_MIDNIGHT, 0));
        assertEquals(0xFF081417, Q190Themes.backgroundColor(Q190Themes.PRESET_AURORA, 0));
        assertEquals(0xFF120E0C, Q190Themes.backgroundColor(Q190Themes.PRESET_CINEMA, 0));
        assertEquals(55, Q190Themes.skyIntensity(Q190Themes.PRESET_MIDNIGHT, 0));
        assertEquals(45, Q190Themes.skyIntensity(Q190Themes.PRESET_AURORA, 0));
        assertEquals("horizon", Q190Themes.glowStyle(Q190Themes.PRESET_AURORA, "radial"));
    }

    @Test
    public void smartRecentSortIsDefaultAndToggleable() {
        assertTrue(Q190Themes.isSmartRecentSort(null));
        assertTrue(Q190Themes.isSmartRecentSort(Q190Themes.SORT_RECENT));
        assertFalse(Q190Themes.isSmartRecentSort(Q190Themes.SORT_ALPHA));
    }
}
