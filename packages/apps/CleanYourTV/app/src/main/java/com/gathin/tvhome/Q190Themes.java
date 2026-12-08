package com.gathin.tvhome;

/**
 * Built-in Q190 TV OS color presets and launcher preferences (pure native, zero network/dependencies).
 */
final class Q190Themes {
    static final String THEME_PRESET_KEY = "q190_theme_preset";
    static final String SORT_MODE_KEY = "q190_sort_mode";
    static final String SHOW_STATS_KEY = "q190_show_stats";
    static final String LOCALE_OVERRIDE_KEY = "q190_locale_override";

    static final String PRESET_OBSIDIAN = "obsidian";
    static final String PRESET_MIDNIGHT = "midnight";
    static final String PRESET_AURORA = "aurora";
    static final String PRESET_CINEMA = "cinema";

    static final String SORT_RECENT = "recent";
    static final String SORT_ALPHA = "alpha";

    static final String[] PRESETS = {
            PRESET_OBSIDIAN, PRESET_MIDNIGHT, PRESET_AURORA, PRESET_CINEMA
    };

    private Q190Themes() {}

    static String sanitizePreset(String preset) {
        if (PRESET_MIDNIGHT.equals(preset)) return PRESET_MIDNIGHT;
        if (PRESET_AURORA.equals(preset)) return PRESET_AURORA;
        if (PRESET_CINEMA.equals(preset)) return PRESET_CINEMA;
        return PRESET_OBSIDIAN;
    }

    static int backgroundColor(String preset, int fallback) {
        if (preset == null || preset.isEmpty()) return fallback;
        switch (preset) {
            case PRESET_OBSIDIAN:
                return 0xFF07090D;
            case PRESET_MIDNIGHT:
                return 0xFF0A1220;
            case PRESET_AURORA:
                return 0xFF081417;
            case PRESET_CINEMA:
                return 0xFF120E0C;
            default:
                return fallback;
        }
    }

    static int skyIntensity(String preset, int fallback) {
        if (preset == null || preset.isEmpty()) return fallback;
        switch (preset) {
            case PRESET_MIDNIGHT:
                return 55;
            case PRESET_AURORA:
                return 45;
            case PRESET_OBSIDIAN:
            case PRESET_CINEMA:
                return 0;
            default:
                return fallback;
        }
    }

    static String glowStyle(String preset, String fallback) {
        if (PRESET_AURORA.equals(preset)) return "horizon";
        if (PRESET_OBSIDIAN.equals(preset) || PRESET_MIDNIGHT.equals(preset) || PRESET_CINEMA.equals(preset)) {
            return "radial";
        }
        return fallback;
    }

    static boolean isSmartRecentSort(String mode) {
        return !SORT_ALPHA.equals(mode);
    }
}
