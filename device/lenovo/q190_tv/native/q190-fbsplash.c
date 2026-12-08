/*
 * Q190 TV OS v1.1 - Native Framebuffer Graphical Boot Splash & Error Recovery UI
 * Target: x86_64-v2 (Lenovo IdeaCentre Q190 Sandy/Ivy Bridge, no AVX/AVX2)
 * Zero external libraries - direct /dev/fb0 mmap (32/24/16 bpp, UEFI efifb & BIOS vesafb).
 *
 * Usage:
 *   q190-fbsplash --stage <0..100> "<subtitle>"
 *   q190-fbsplash --daemon <status_file> <pid_file>
 *   q190-fbsplash --error "<title>" "<detail>" "<options>"
 *   q190-fbsplash --clear
 */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <math.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t g_stop = 0;

static void on_sig(int sig) {
    (void)sig;
    g_stop = 1;
}

/* Compact 5x7 uppercase/ASCII bitmap font for crisp scaled vector-like rendering */
typedef struct {
    char ch;
    uint8_t rows[7];
} Glyph5x7;

static const Glyph5x7 FONT5X7[] = {
    {' ', {0x00,0x00,0x00,0x00,0x00,0x00,0x00}},
    {'A', {0x0E,0x11,0x11,0x1F,0x11,0x11,0x11}},
    {'B', {0x1E,0x11,0x11,0x1E,0x11,0x11,0x1E}},
    {'C', {0x0E,0x11,0x10,0x10,0x10,0x11,0x0E}},
    {'D', {0x1E,0x11,0x11,0x11,0x11,0x11,0x1E}},
    {'E', {0x1F,0x10,0x10,0x1E,0x10,0x10,0x1F}},
    {'F', {0x1F,0x10,0x10,0x1E,0x10,0x10,0x10}},
    {'G', {0x0E,0x11,0x10,0x17,0x11,0x11,0x0F}},
    {'H', {0x11,0x11,0x11,0x1F,0x11,0x11,0x11}},
    {'I', {0x0E,0x04,0x04,0x04,0x04,0x04,0x0E}},
    {'J', {0x07,0x02,0x02,0x02,0x02,0x12,0x0C}},
    {'K', {0x11,0x12,0x14,0x18,0x14,0x12,0x11}},
    {'L', {0x10,0x10,0x10,0x10,0x10,0x10,0x1F}},
    {'M', {0x11,0x1B,0x15,0x15,0x11,0x11,0x11}},
    {'N', {0x11,0x19,0x15,0x13,0x11,0x11,0x11}},
    {'O', {0x0E,0x11,0x11,0x11,0x11,0x11,0x0E}},
    {'P', {0x1E,0x11,0x11,0x1E,0x10,0x10,0x10}},
    {'Q', {0x0E,0x11,0x11,0x11,0x15,0x12,0x0D}},
    {'R', {0x1E,0x11,0x11,0x1E,0x14,0x12,0x11}},
    {'S', {0x0F,0x10,0x10,0x0E,0x01,0x01,0x1E}},
    {'T', {0x1F,0x04,0x04,0x04,0x04,0x04,0x04}},
    {'U', {0x11,0x11,0x11,0x11,0x11,0x11,0x0E}},
    {'V', {0x11,0x11,0x11,0x11,0x11,0x0A,0x04}},
    {'W', {0x11,0x11,0x11,0x15,0x15,0x1B,0x11}},
    {'X', {0x11,0x11,0x0A,0x04,0x0A,0x11,0x11}},
    {'Y', {0x11,0x11,0x0A,0x04,0x04,0x04,0x04}},
    {'Z', {0x1F,0x01,0x02,0x04,0x08,0x10,0x1F}},
    {'0', {0x0E,0x11,0x13,0x15,0x19,0x11,0x0E}},
    {'1', {0x04,0x0C,0x04,0x04,0x04,0x04,0x0E}},
    {'2', {0x0E,0x11,0x01,0x06,0x08,0x10,0x1F}},
    {'3', {0x1E,0x01,0x01,0x0E,0x01,0x01,0x1E}},
    {'4', {0x02,0x06,0x0A,0x12,0x1F,0x02,0x02}},
    {'5', {0x1F,0x10,0x1E,0x01,0x01,0x11,0x0E}},
    {'6', {0x0E,0x10,0x10,0x1E,0x11,0x11,0x0E}},
    {'7', {0x1F,0x01,0x02,0x04,0x08,0x08,0x08}},
    {'8', {0x0E,0x11,0x11,0x0E,0x11,0x11,0x0E}},
    {'9', {0x0E,0x11,0x11,0x0F,0x01,0x01,0x0E}},
    {'.', {0x00,0x00,0x00,0x00,0x00,0x0C,0x0C}},
    {',', {0x00,0x00,0x00,0x00,0x04,0x04,0x08}},
    {':', {0x00,0x0C,0x0C,0x00,0x0C,0x0C,0x00}},
    {'-', {0x00,0x00,0x00,0x1F,0x00,0x00,0x00}},
    {'/', {0x01,0x02,0x02,0x04,0x08,0x08,0x10}},
    {'(', {0x02,0x04,0x08,0x08,0x08,0x04,0x02}},
    {')', {0x08,0x04,0x02,0x02,0x02,0x04,0x08}},
    {'[', {0x0E,0x08,0x08,0x08,0x08,0x08,0x0E}},
    {']', {0x0E,0x02,0x02,0x02,0x02,0x02,0x0E}},
    {'!', {0x04,0x04,0x04,0x04,0x04,0x00,0x04}},
    {'%', {0x18,0x19,0x02,0x04,0x08,0x13,0x03}},
    {'+', {0x00,0x04,0x04,0x1F,0x04,0x04,0x00}},
    {'&', {0x0C,0x12,0x14,0x08,0x15,0x12,0x0D}},
    {'|', {0x04,0x04,0x04,0x04,0x04,0x04,0x04}},
    {'_', {0x00,0x00,0x00,0x00,0x00,0x00,0x1F}},
};

typedef struct {
    int fd;
    uint8_t *mem;
    size_t mem_len;
    uint32_t w, h, bpp, stride;
    uint32_t xoff, yoff;
    uint32_t r_off, g_off, b_off;
    uint32_t *back;
    uint32_t *static_bg;
} FbCtx;

static int fb_open(FbCtx *fb) {
    memset(fb, 0, sizeof(*fb));
    fb->fd = open("/dev/fb0", O_RDWR);
    if (fb->fd < 0) return -1;

    struct fb_var_screeninfo vinfo;
    struct fb_fix_screeninfo finfo;
    if (ioctl(fb->fd, FBIOGET_VSCREENINFO, &vinfo) < 0 ||
        ioctl(fb->fd, FBIOGET_FSCREENINFO, &finfo) < 0) {
        close(fb->fd);
        return -1;
    }

    fb->w = vinfo.xres;
    fb->h = vinfo.yres;
    fb->bpp = vinfo.bits_per_pixel;
    fb->stride = finfo.line_length;
    fb->xoff = vinfo.xoffset;
    fb->yoff = vinfo.yoffset;
    fb->r_off = vinfo.red.offset;
    fb->g_off = vinfo.green.offset;
    fb->b_off = vinfo.blue.offset;
    uint32_t bytes_pp = fb->bpp / 8;
    if (fb->w == 0 || fb->h == 0 || bytes_pp == 0 || fb->stride < fb->w * bytes_pp) {
        close(fb->fd);
        return -1;
    }
    size_t need = (size_t)(fb->yoff + fb->h) * fb->stride;
    if (finfo.smem_len > 0 && need > (size_t)finfo.smem_len) {
        fb->xoff = 0;
        fb->yoff = 0;
        need = (size_t)fb->h * fb->stride;
        if (need > (size_t)finfo.smem_len) {
            close(fb->fd);
            return -1;
        }
    }
    fb->mem_len = need;
    fb->mem = mmap(NULL, fb->mem_len, PROT_READ | PROT_WRITE, MAP_SHARED, fb->fd, 0);
    if (fb->mem == MAP_FAILED) {
        close(fb->fd);
        return -1;
    }
    fb->back = calloc((size_t)fb->w * fb->h, sizeof(uint32_t));
    if (!fb->back) {
        munmap(fb->mem, fb->mem_len);
        close(fb->fd);
        return -1;
    }
    return 0;
}

static void fb_close(FbCtx *fb) {
    if (fb->static_bg) free(fb->static_bg);
    if (fb->back) free(fb->back);
    if (fb->mem && fb->mem != MAP_FAILED) munmap(fb->mem, fb->mem_len);
    if (fb->fd >= 0) close(fb->fd);
}

static void fb_present_rows(FbCtx *fb, uint32_t y_start, uint32_t y_end) {
    if (y_start >= fb->h) return;
    if (y_end > fb->h) y_end = fb->h;
    uint32_t bytes_pp = fb->bpp / 8;
    size_t x_byte_off = (size_t)fb->xoff * bytes_pp;
    for (uint32_t y = y_start; y < y_end; y++) {
        uint8_t *dst = fb->mem + (size_t)(fb->yoff + y) * fb->stride + x_byte_off;
        const uint32_t *src = fb->back + (size_t)y * fb->w;
        if (fb->bpp == 32) {
            uint32_t *d32 = (uint32_t *)dst;
            if (fb->r_off == 16 && fb->g_off == 8 && fb->b_off == 0) {
                memcpy(d32, src, (size_t)fb->w * 4);
            } else {
                for (uint32_t x = 0; x < fb->w; x++) {
                    uint32_t c = src[x];
                    uint32_t r = (c >> 16) & 0xFF, g = (c >> 8) & 0xFF, b = c & 0xFF;
                    d32[x] = (r << fb->r_off) | (g << fb->g_off) | (b << fb->b_off);
                }
            }
        } else if (fb->bpp == 24) {
            for (uint32_t x = 0; x < fb->w; x++) {
                uint32_t c = src[x];
                dst[x * 3 + 0] = (uint8_t)(c & 0xFF);
                dst[x * 3 + 1] = (uint8_t)((c >> 8) & 0xFF);
                dst[x * 3 + 2] = (uint8_t)((c >> 16) & 0xFF);
            }
        } else if (fb->bpp == 16) {
            uint16_t *d16 = (uint16_t *)dst;
            for (uint32_t x = 0; x < fb->w; x++) {
                uint32_t c = src[x];
                uint16_t r = (uint16_t)(((c >> 16) & 0xFF) >> 3);
                uint16_t g = (uint16_t)(((c >> 8) & 0xFF) >> 2);
                uint16_t b = (uint16_t)((c & 0xFF) >> 3);
                d16[x] = (uint16_t)((r << 11) | (g << 5) | b);
            }
        }
    }
}

static void fb_present(FbCtx *fb) {
    fb_present_rows(fb, 0, fb->h);
}

static inline uint32_t blend_rgb(uint32_t bg, uint32_t fg, uint8_t alpha) {
    uint32_t br = (bg >> 16) & 0xFF, bgc = (bg >> 8) & 0xFF, bb = bg & 0xFF;
    uint32_t fr = (fg >> 16) & 0xFF, fgc = (fg >> 8) & 0xFF, fb = fg & 0xFF;
    uint32_t inv = 255u - alpha;
    uint32_t r = (fr * alpha + br * inv) / 255u;
    uint32_t g = (fgc * alpha + bgc * inv) / 255u;
    uint32_t b = (fb * alpha + bb * inv) / 255u;
    return 0xFF000000u | (r << 16) | (g << 8) | b;
}

static inline void put_px(FbCtx *fb, int x, int y, uint32_t col, uint8_t alpha) {
    if (x < 0 || y < 0 || (uint32_t)x >= fb->w || (uint32_t)y >= fb->h) return;
    size_t idx = (size_t)y * fb->w + (uint32_t)x;
    if (alpha == 255) fb->back[idx] = 0xFF000000u | col;
    else if (alpha > 0) fb->back[idx] = blend_rgb(fb->back[idx], col, alpha);
}

static void draw_obsidian_bg(FbCtx *fb, uint32_t glow_col) {
    int cx = (int)fb->w / 2;
    int cy = (int)fb->h * 44 / 100;
    float maxr = (float)(fb->w > fb->h ? fb->w : fb->h) * 0.42f;
    float inv_maxr2 = 1.0f / (maxr * maxr);
    for (uint32_t y = 0; y < fb->h; y++) {
        float dy = (float)((int)y - cy);
        float dy2 = dy * dy;
        for (uint32_t x = 0; x < fb->w; x++) {
            float dx = (float)((int)x - cx);
            float d2 = (dx * dx + dy2) * inv_maxr2;
            uint32_t base = 0x080C14u;
            if (d2 < 1.0f) {
                float k = 1.0f - d2;
                k = k * k;
                uint8_t a = (uint8_t)(k * 64.0f);
                base = blend_rgb(base, glow_col, a);
            }
            fb->back[(size_t)y * fb->w + x] = 0xFF000000u | base;
        }
    }
}

static void draw_rounded_rect(FbCtx *fb, int x0, int y0, int w, int h, int rad, uint32_t col, uint8_t alpha) {
    for (int y = y0; y < y0 + h; y++) {
        for (int x = x0; x < x0 + w; x++) {
            int dx = 0, dy = 0;
            if (x < x0 + rad) dx = (x0 + rad) - x;
            else if (x >= x0 + w - rad) dx = x - (x0 + w - rad - 1);
            if (y < y0 + rad) dy = (y0 + rad) - y;
            else if (y >= y0 + h - rad) dy = y - (y0 + h - rad - 1);
            if (dx == 0 || dy == 0) {
                put_px(fb, x, y, col, alpha);
            } else {
                int d2 = dx * dx + dy * dy;
                if (d2 <= rad * rad) put_px(fb, x, y, col, alpha);
            }
        }
    }
}

static void draw_ring(FbCtx *fb, int cx, int cy, int r_outer, int r_inner, uint32_t col) {
    int ro2 = r_outer * r_outer;
    int ri2 = r_inner * r_inner;
    for (int y = cy - r_outer - 1; y <= cy + r_outer + 1; y++) {
        for (int x = cx - r_outer - 1; x <= cx + r_outer + 1; x++) {
            int dx = x - cx, dy = y - cy;
            int d2 = dx * dx + dy * dy;
            if (d2 <= ro2 && d2 >= ri2) {
                put_px(fb, x, y, col, 255);
            }
        }
    }
}

static const uint8_t *find_glyph(char c) {
    if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A');
    for (size_t i = 0; i < sizeof(FONT5X7) / sizeof(FONT5X7[0]); i++) {
        if (FONT5X7[i].ch == c) return FONT5X7[i].rows;
    }
    return FONT5X7[0].rows;
}

static void draw_text_centered(FbCtx *fb, int cx, int y0, const char *s, int scale, uint32_t col, uint8_t alpha) {
    int len = (int)strlen(s);
    if (len == 0) return;
    int char_w = 6 * scale;
    int total_w = len * char_w - scale;
    int x = cx - total_w / 2;
    for (int i = 0; i < len; i++) {
        const uint8_t *rows = find_glyph(s[i]);
        for (int r = 0; r < 7; r++) {
            for (int c = 0; c < 5; c++) {
                if (rows[r] & (1u << (4 - c))) {
                    for (int sy = 0; sy < scale; sy++)
                        for (int sx = 0; sx < scale; sx++)
                            put_px(fb, x + c * scale + sx, y0 + r * scale + sy, col, alpha);
                }
            }
        }
        x += char_w;
    }
}

static void draw_q190_emblem(FbCtx *fb, int cx, int cy, int size, uint32_t accent) {
    int half = size / 2;
    /* Subtle obsidian badge with sapphire border */
    draw_rounded_rect(fb, cx - half - 2, cy - half - 2, size + 4, size + 4, size / 4, accent, 140);
    draw_rounded_rect(fb, cx - half, cy - half, size, size, size / 4, 0x0E1624u, 255);
    /* Crisp Q ring + diagonal sapphire tail */
    int ro = size * 30 / 100;
    int ri = size * 21 / 100;
    draw_ring(fb, cx, cy - size / 20, ro, ri, 0xF1F5F9u);
    int thick = (ro - ri);
    if (thick < 3) thick = 3;
    for (int i = 0; i <= ro / 2 + 2; i++) {
        int px = cx + ro / 4 + i;
        int py = cy - size / 20 + ro / 4 + i;
        draw_rounded_rect(fb, px - thick / 2, py - thick / 2, thick, thick, 2, accent, 255);
    }
}

static void prepare_static_splash(FbCtx *fb) {
    if (fb->static_bg) return;
    int cx = (int)fb->w / 2;
    int scale = (fb->h >= 900) ? 4 : (fb->h >= 600 ? 3 : 2);
    int sub_scale = (scale >= 3) ? 2 : 1;
    int emblem_sz = (fb->h >= 900) ? 128 : (fb->h >= 600 ? 96 : 68);

    draw_obsidian_bg(fb, 0x1D4ED8u);
    int ey = (int)fb->h * 35 / 100;
    draw_q190_emblem(fb, cx, ey, emblem_sz, 0x3B82F6u);

    draw_text_centered(fb, cx, ey + emblem_sz / 2 + 24, "Q190 TV OS", scale, 0xF8FAFCu, 255);
    draw_text_centered(fb, cx, ey + emblem_sz / 2 + 24 + 9 * scale,
                       "LENOVO IDEACENTRE Q190  |  ANDROID 14 TV", sub_scale, 0x94A3B8u, 230);

    size_t px_bytes = (size_t)fb->w * fb->h * sizeof(uint32_t);
    fb->static_bg = malloc(px_bytes);
    if (fb->static_bg) {
        memcpy(fb->static_bg, fb->back, px_bytes);
    }
    fb_present(fb);
}

static void render_splash(FbCtx *fb, int pct, const char *subtitle, int phase) {
    if (pct < 0) pct = 0;
    if (pct > 100) pct = 100;
    int cx = (int)fb->w / 2;
    int scale = (fb->h >= 900) ? 4 : (fb->h >= 600 ? 3 : 2);
    int sub_scale = (scale >= 3) ? 2 : 1;

    int bar_w = (int)fb->w * 34 / 100;
    if (bar_w < 240) bar_w = 240;
    if (bar_w > 540) bar_w = 540;
    int bar_h = (fb->h >= 720) ? 8 : 6;
    int bar_x = cx - bar_w / 2;
    int bar_y = (int)fb->h * 73 / 100;
    uint32_t dirty_y0 = (bar_y > 4) ? (uint32_t)(bar_y - 4) : 0;
    uint32_t dirty_y1 = (uint32_t)(bar_y + bar_h + 18 + 8 * sub_scale + 6);
    if (dirty_y1 > fb->h) dirty_y1 = fb->h;

    int first_frame = (fb->static_bg == NULL);
    if (first_frame) {
        prepare_static_splash(fb);
    } else {
        /* Restore only the progress bar + subtitle band from cached background (~95% less CPU & MMIO!) */
        size_t row_px = (size_t)fb->w;
        memcpy(fb->back + (size_t)dirty_y0 * row_px,
               fb->static_bg + (size_t)dirty_y0 * row_px,
               (size_t)(dirty_y1 - dirty_y0) * row_px * sizeof(uint32_t));
    }

    draw_rounded_rect(fb, bar_x, bar_y, bar_w, bar_h, bar_h / 2, 0x1E293Bu, 255);
    int fill_w = (bar_w * pct) / 100;
    if (fill_w < bar_h * 2 && pct > 0) fill_w = bar_h * 2;
    if (fill_w > 0) {
        draw_rounded_rect(fb, bar_x, bar_y, fill_w, bar_h, bar_h / 2, 0x3B82F6u, 255);
        int shimmer_w = fill_w / 4;
        if (shimmer_w < 18) shimmer_w = 18;
        if (shimmer_w > fill_w) shimmer_w = fill_w;
        int travel = fill_w - shimmer_w;
        int sx = bar_x + (travel > 0 ? (phase * 7) % (travel + 1) : 0);
        draw_rounded_rect(fb, sx, bar_y, shimmer_w, bar_h, bar_h / 2, 0x93C5FDu, 150);
    }

    if (subtitle && subtitle[0]) {
        draw_text_centered(fb, cx, bar_y + bar_h + 18, subtitle, sub_scale, 0xCBD5E1u, 220);
    }
    fb_present_rows(fb, dirty_y0, dirty_y1);
}

static void render_error(FbCtx *fb, const char *title, const char *detail, const char *opts) {
    int cx = (int)fb->w / 2;
    int cy = (int)fb->h / 2;
    int card_w = (int)fb->w * 70 / 100;
    int card_h = (int)fb->h * 46 / 100;
    if (card_w > 880) card_w = 880;
    if (card_h < 240) card_h = 240;
    int scale = (fb->h >= 720) ? 3 : 2;
    int sub_scale = (fb->h >= 720) ? 2 : 1;

    draw_obsidian_bg(fb, 0x991B1Bu);
    draw_rounded_rect(fb, cx - card_w / 2 - 2, cy - card_h / 2 - 2, card_w + 4, card_h + 4, 18, 0xEF4444u, 210);
    draw_rounded_rect(fb, cx - card_w / 2, cy - card_h / 2, card_w, card_h, 16, 0x0F172Au, 255);

    draw_text_centered(fb, cx, cy - card_h / 2 + 30, "Q190 TV OS - SYSTEMWIEDERHERSTELLUNG", sub_scale, 0xFCA5A5u, 255);
    draw_text_centered(fb, cx, cy - 36, title ? title : "STARTFEHLER ERKANNT", scale, 0xFFFFFFu, 255);
    if (detail && detail[0]) {
        draw_text_centered(fb, cx, cy + 16, detail, sub_scale, 0xCBD5E1u, 240);
    }
    draw_text_centered(fb, cx, cy + card_h / 2 - 54,
                       (opts && opts[0]) ? opts : "[1] NEU STARTEN   [2] SAFE-GRAPHICS   [3] DIAGNOSE-SHELL",
                       sub_scale, 0x93C5FDu, 255);
    fb_present(fb);
}

static void hide_console_cursor(void) {
    int fd = open("/sys/class/graphics/fbcon/cursor_blink", O_WRONLY);
    if (fd >= 0) {
        (void)!write(fd, "0\n", 2);
        close(fd);
    }
    int tty = open("/dev/tty1", O_RDWR);
    if (tty >= 0) {
        (void)!write(tty, "\033[?25l\033[2J\033[H", 13);
        close(tty);
    }
}

int main(int argc, char **argv) {
    if (argc < 2) return 1;

    if (strcmp(argv[1], "--clear") == 0) {
        FbCtx fb;
        if (fb_open(&fb) == 0) {
            memset(fb.back, 0, (size_t)fb.w * fb.h * sizeof(uint32_t));
            fb_present(&fb);
            fb_close(&fb);
        }
        return 0;
    }

    if (strcmp(argv[1], "--stage") == 0) {
        int pct = (argc >= 3) ? atoi(argv[2]) : 25;
        const char *sub = (argc >= 4) ? argv[3] : "SYSTEM WIRD GESTARTET...";
        hide_console_cursor();
        FbCtx fb;
        if (fb_open(&fb) != 0) return 0;
        render_splash(&fb, pct, sub, 0);
        fb_close(&fb);
        return 0;
    }

    if (strcmp(argv[1], "--error") == 0) {
        const char *title = (argc >= 3) ? argv[2] : "BOOT-FEHLER";
        const char *detail = (argc >= 4) ? argv[3] : "SYSTEMABBILD KONNTE NICHT GELADEN WERDEN";
        const char *opts = (argc >= 5) ? argv[4] : NULL;
        hide_console_cursor();
        FbCtx fb;
        if (fb_open(&fb) != 0) return 0;
        render_error(&fb, title, detail, opts);
        fb_close(&fb);
        return 0;
    }

    if (strcmp(argv[1], "--daemon") == 0 && argc >= 3) {
        const char *status_path = argv[2];
        const char *pid_path = (argc >= 4) ? argv[3] : NULL;
        signal(SIGTERM, on_sig);
        signal(SIGINT, on_sig);
        hide_console_cursor();

        if (pid_path) {
            FILE *pf = fopen(pid_path, "w");
            if (pf) { fprintf(pf, "%d\n", (int)getpid()); fclose(pf); }
        }

        FbCtx fb;
        if (fb_open(&fb) != 0) return 0;

        int pct = 12;
        char sub[128] = "Q190 HARDWARE & MICROCODE WERDEN INITIALISIERT...";
        int phase = 0;
        struct timespec ts = {0, 80000000L}; /* ~12.5 Hz smooth, <1% CPU */

        while (!g_stop && phase < 400) {
            FILE *sf = fopen(status_path, "r");
            if (sf) {
                char line[160];
                if (fgets(line, sizeof(line), sf)) {
                    line[strcspn(line, "\r\n")] = 0;
                    if (strcmp(line, "STOP") == 0) { fclose(sf); break; }
                    char *sp = strchr(line, ' ');
                    if (sp) {
                        *sp = 0;
                        pct = atoi(line);
                        snprintf(sub, sizeof(sub), "%s", sp + 1);
                    }
                }
                fclose(sf);
            }
            render_splash(&fb, pct, sub, phase++);
            nanosleep(&ts, NULL);
        }
        fb_close(&fb);
        if (pid_path) unlink(pid_path);
        return 0;
    }
    return 1;
}
