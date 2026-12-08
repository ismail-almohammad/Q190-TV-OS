/*
 * =============================================================================
 * Q190 TV OS v1.2 - System-Wide Intelligent Kernel Hardware Resource Manager
 * =============================================================================
 * Target: Lenovo IdeaCentre Q190 (Intel Sandy/Ivy Bridge, 8 GB DDR3, Intel i915)
 * Build : gcc -Wall -Wextra -O3 -flto -static -march=x86-64-v2 -mtune=ivybridge
 *         (Zero AVX / AVX2 instructions - 100% safe on Celeron/Pentium/Core i3)
 *
 * Bare-Metal Kernel Subsystems Orchestrated:
 *   1. Linux Kernel VM & MGLRU (/sys/kernel/mm/lru_gen, /proc/sys/vm)
 *   2. Linux Kernel CPU Scheduler & Cgroup Bandwidth (/dev/cpuctl, /dev/cpuset,
 *      /dev/blkio, cpufreq/schedutil, intel_pstate, IRQ affinity)
 *   3. Intel i915 DRM GPU Frequency & Boost (/sys/class/drm/card0/gt_freq_mhz)
 *   4. Real-Time Linux PSI (/proc/pressure/cpu, memory, io) & Thermal Guard
 *   5. Intelligent Automatic Video Playback Boost (detects active ALSA PCM,
 *      c2-ffmpeg/mediaserver decode, & known TV video players -> RT ioprio,
 *      high nice, GPU/CPU floor boost, background quota 5%, swappiness 10)
 *   6. Automatic App-Leave Background Restriction & Kernel Page Reclamation:
 *      - Tracks every non-exempt user app (UID >= 10000) leaving top-app
 *      - Demotes to background cpuset + 5-10% cpuctl quota + IOPRIO_CLASS_IDLE
 *      - Reclaims cold pages via Binder-safe Linux process_madvise(MADV_PAGEOUT)
 *      - Triggers Android 14 AMS trim + restricted standby -> Kernel Cgroup v2
 *        Binder-safe freezer (/sys/fs/cgroup/uid_<U>/pid_<P>/cgroup.freeze = 1)
 *      - Restores foreground apps instantaneously (<250ms) when re-opened
 *   7. USB HID & Bluetooth 5.0/5.2 Zero-Autosuspend Hotplug Guard (prevents
 *      2.4G M5 Air Mouse dongle sleep & activates USB BT dongles live)
 * =============================================================================
 */

#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef SYS_pidfd_open
#define SYS_pidfd_open 434
#endif
#ifndef SYS_process_madvise
#define SYS_process_madvise 440
#endif
#ifndef SYS_ioprio_set
#define SYS_ioprio_set 251
#endif
#ifndef MADV_COLD
#define MADV_COLD 20
#endif
#ifndef MADV_PAGEOUT
#define MADV_PAGEOUT 21
#endif

#define IOPRIO_CLASS_SHIFT 13
#define IOPRIO_PRIO_VALUE(cls, data) (((cls) << IOPRIO_CLASS_SHIFT) | (data))
#define IOPRIO_CLASS_RT   1
#define IOPRIO_CLASS_BE   2
#define IOPRIO_CLASS_IDLE 3
#define IOPRIO_WHO_PROCESS 1

#define STATUS_FILE      "/data/misc/q190/resmgr.status"
#define STATUS_TMP       "/data/misc/q190/resmgr.status.tmp"
#define LAUNCHER_CFG     "/data/data/com.gathin.tvhome/files/q190_resmgr.cfg"
#define CTL_HELPER       "/vendor/bin/q190-resmgr-ctl.sh"

#define MAX_TRACKED_APPS 64
#define MAX_FG_PIDS      128
#define MAX_IOV_BATCH    64

typedef enum {
    MODE_IDLE = 0,
    MODE_UI_BOOST = 1,
    MODE_VIDEO_BOOST = 2,
    MODE_THERMAL_GUARD = 3
} ResMode;

typedef enum {
    PROF_AUTO = 0,
    PROF_VIDEO = 1,
    PROF_PERFORMANCE = 2,
    PROF_ECO = 3
} UserProfile;

typedef struct {
    pid_t pid;
    uid_t uid;
    char pkg[128];
    time_t last_fg_ts;
    time_t last_reclaim_ts;
    time_t last_close_req_ts;
    unsigned long rss_kb;
    int restricted;
    int demoted;
    int is_fg_now;
    int is_frozen_now;
    int seen_this_tick;
} TrackedApp;

typedef struct {
    char pkg[128];
    uid_t uid;
    time_t last_fg_ts;
    time_t last_close_req_ts;
    unsigned long total_rss_kb;
    int is_fg;
    int is_frozen;
    int is_restricted;
} UniqueUserApp;

typedef struct {
    int ncpu;
    unsigned long cpu_min_khz;
    unsigned long cpu_max_khz;
    int has_cpufreq;
    int has_intel_pstate;
    int gpu_card_idx;
    unsigned long gpu_rpn_mhz;
    unsigned long gpu_rp1_mhz;
    unsigned long gpu_rp0_mhz;
    int has_i915_freq;
    int has_cpuctl_cfs;
    int has_cpuctl_shares;
    int has_cpuctl_uclamp;
    int has_cpuctl_idle;
    int has_blkio_weight;
    int has_process_madvise;
} HwCaps;

static volatile sig_atomic_t g_running = 1;
static HwCaps g_hw;
static TrackedApp g_apps[MAX_TRACKED_APPS];
static int g_app_count = 0;

static ResMode g_mode = MODE_IDLE;
static UserProfile g_profile = PROF_AUTO;
static int g_max_bg_apps = 2;
static time_t g_last_cfg_mtime = 0;
static unsigned long g_last_trim_seq = 0;
static unsigned long g_last_close_seq = 0;
static char g_pending_close_pkg[128] = "";
static unsigned long g_total_reclaimed_kb = 0;
static unsigned long g_total_closed_apps = 0;
static int g_last_bt_hci = -1;
static int g_usb_hid_guarded = 0;
static int g_thermal_latched = 0;
static time_t g_start_ts = 0;

/* Previous CPU & media ticks for delta calculation */
static uint64_t g_prev_cpu_total = 0;
static uint64_t g_prev_cpu_idle = 0;
static uint64_t g_prev_media_ticks = 0;
static time_t g_last_video_ts = 0;
static time_t g_last_gms_trim_ts = 0;

/* Cached last exported property values to avoid unnecessary setprop calls (Android max 91 chars + NUL) */
static char g_last_prop_mode[32] = "";
static char g_last_prop_profile[24] = "";
static char g_last_prop_stats[92] = "";
static char g_last_prop_cpu[16] = "";
static char g_last_prop_temp[16] = "";
static char g_last_prop_bg_limit[16] = "";
static char g_last_prop_app_cnt[16] = "";
static char g_last_prop_apps[6][92];

static time_t mono_now(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) == 0) return ts.tv_sec;
    return time(NULL);
}

static void handle_signal(int sig) {
    (void)sig;
    g_running = 0;
}

static int read_str(const char *path, char *buf, size_t len) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;
    ssize_t n = read(fd, buf, len - 1);
    close(fd);
    if (n <= 0) {
        buf[0] = '\0';
        return -1;
    }
    buf[n] = '\0';
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r' || buf[n - 1] == ' '))
        buf[--n] = '\0';
    return 0;
}

static int write_str(const char *path, const char *val) {
    int fd = open(path, O_WRONLY);
    if (fd < 0) return -1;
    ssize_t n = write(fd, val, strlen(val));
    close(fd);
    return (n < 0) ? -1 : 0;
}

static int write_ulong(const char *path, unsigned long v) {
    char buf[32];
    snprintf(buf, sizeof(buf), "%lu", v);
    return write_str(path, buf);
}

static int write_long(const char *path, long v) {
    char buf[32];
    snprintf(buf, sizeof(buf), "%ld", v);
    return write_str(path, buf);
}

static unsigned long read_ulong(const char *path, unsigned long defv) {
    char buf[64];
    if (read_str(path, buf, sizeof(buf)) != 0) return defv;
    char *end = NULL;
    unsigned long v = strtoul(buf, &end, 10);
    return (end && end != buf) ? v : defv;
}

static void log_kmsg(const char *msg) {
    int fd = open("/dev/kmsg", O_WRONLY);
    if (fd >= 0) {
        char line[320];
        int n = snprintf(line, sizeof(line), "[Q190-RESMGR] %s\n", msg);
        if (n > 0) {
            size_t len = ((size_t)n < sizeof(line)) ? (size_t)n : (sizeof(line) - 1);
            (void)write(fd, line, len);
        }
        close(fd);
    }
}

static void run_helper_bg(const char *arg1, const char *arg2, const char *arg3) {
    pid_t p = fork();
    if (p == 0) {
        /* Detach child stdio cleanly */
        int dn = open("/dev/null", O_RDWR);
        if (dn >= 0) {
            dup2(dn, 0);
            dup2(dn, 1);
            dup2(dn, 2);
            if (dn > 2) close(dn);
        }
        execl("/system/bin/sh", "sh", CTL_HELPER, arg1, arg2 ? arg2 : "", arg3 ? arg3 : "", (char *)NULL);
        _exit(127);
    }
}

static void set_prop_if_changed(const char *key, const char *val, char *cache, size_t cache_sz) {
    if (strcmp(cache, val) == 0) return;
    snprintf(cache, cache_sz, "%s", val);
    pid_t p = fork();
    if (p == 0) {
        int dn = open("/dev/null", O_RDWR);
        if (dn >= 0) {
            dup2(dn, 0);
            dup2(dn, 1);
            dup2(dn, 2);
            if (dn > 2) close(dn);
        }
        execl("/system/bin/setprop", "setprop", key, val, (char *)NULL);
        _exit(127);
    } else if (p > 0) {
        int st = 0;
        (void)waitpid(p, &st, 0);
    }
}

static void reap_children(void) {
    int st = 0;
    while (waitpid(-1, &st, WNOHANG) > 0) {
        /* reaped */
    }
}

static void set_ioprio_safe(pid_t pid, int cls, int prio) {
    (void)syscall(SYS_ioprio_set, IOPRIO_WHO_PROCESS, (int)pid, IOPRIO_PRIO_VALUE(cls, prio));
}

/* =========================================================================
 * Hardware & Kernel Capability Discovery
 * ========================================================================= */
static void probe_hardware_caps(void) {
    memset(&g_hw, 0, sizeof(g_hw));
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    g_hw.ncpu = (n > 0) ? (int)n : 2;
    g_hw.gpu_card_idx = -1;
    g_hw.has_process_madvise = 1;

    if (access("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq", R_OK) == 0) {
        g_hw.has_cpufreq = 1;
        g_hw.cpu_min_khz = read_ulong("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_min_freq", 800000);
        g_hw.cpu_max_khz = read_ulong("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq", 1800000);
    }
    if (access("/sys/devices/system/cpu/intel_pstate/no_turbo", W_OK) == 0) {
        g_hw.has_intel_pstate = 1;
    }

    /* Probe Intel i915 DRM GPU frequency interface */
    for (int i = 0; i < 4; i++) {
        char p_rp0[128], p_rpn[128], p_rp1[128];
        snprintf(p_rp0, sizeof(p_rp0), "/sys/class/drm/card%d/gt_RP0_freq_mhz", i);
        snprintf(p_rpn, sizeof(p_rpn), "/sys/class/drm/card%d/gt_RPn_freq_mhz", i);
        snprintf(p_rp1, sizeof(p_rp1), "/sys/class/drm/card%d/gt_RP1_freq_mhz", i);
        if (access(p_rp0, R_OK) == 0) {
            g_hw.gpu_card_idx = i;
            g_hw.gpu_rp0_mhz = read_ulong(p_rp0, 1050);
            g_hw.gpu_rpn_mhz = read_ulong(p_rpn, 350);
            g_hw.gpu_rp1_mhz = read_ulong(p_rp1, 650);
            g_hw.has_i915_freq = 1;
            break;
        }
    }

    if (access("/dev/cpuctl/background/cpu.cfs_quota_us", W_OK) == 0)
        g_hw.has_cpuctl_cfs = 1;
    if (access("/dev/cpuctl/background/cpu.shares", W_OK) == 0)
        g_hw.has_cpuctl_shares = 1;
    if (access("/dev/cpuctl/background/cpu.uclamp.max", W_OK) == 0)
        g_hw.has_cpuctl_uclamp = 1;
    if (access("/dev/cpuctl/background/cpu.idle", W_OK) == 0)
        g_hw.has_cpuctl_idle = 1;
    if (access("/dev/blkio/blkio.weight", W_OK) == 0)
        g_hw.has_blkio_weight = 1;
}

/* =========================================================================
 * One-Time Bare-Metal Kernel VM, MGLRU, Scheduler, Cgroup & Network Tuning
 * ========================================================================= */
static void apply_baremetal_kernel_tuning(void) {
    /* 1. Multi-Gen LRU (MGLRU) - drastically cuts page thrashing on 8 GB DDR3 */
    (void)write_str("/sys/kernel/mm/lru_gen/enabled", "7");
    (void)write_str("/sys/kernel/mm/lru_gen/min_ttl_ms", "1000");

    /* 2. Linux Kernel VM parameters tuned for smooth TV UI + high-bitrate video */
    (void)write_str("/proc/sys/vm/swappiness", "25");
    (void)write_str("/proc/sys/vm/page-cluster", "0");
    (void)write_str("/proc/sys/vm/vfs_cache_pressure", "60");
    (void)write_str("/proc/sys/vm/dirty_ratio", "15");
    (void)write_str("/proc/sys/vm/dirty_background_ratio", "5");
    (void)write_str("/proc/sys/vm/watermark_boost_factor", "0");
    (void)write_str("/proc/sys/vm/watermark_scale_factor", "125");
    (void)write_str("/proc/sys/vm/compaction_proactiveness", "10");
    (void)write_str("/sys/kernel/mm/transparent_hugepage/enabled", "madvise");

    /* 3. CPU Scheduler: disable desktop autogroup (Android uses explicit cgroups!) */
    (void)write_str("/proc/sys/kernel/sched_autogroup_enabled", "0");
    (void)write_str("/proc/sys/kernel/sched_rt_runtime_us", "950000");
    (void)write_str("/proc/sys/kernel/perf_cpu_time_max_percent", "5");

    /* 4. Streaming Network Stack: large socket buffers + fq_codel + BBR (if compiled) */
    (void)write_str("/proc/sys/net/core/default_qdisc", "fq_codel");
    char cc_avail[256] = "";
    if (read_str("/proc/sys/net/ipv4/tcp_available_congestion_control", cc_avail, sizeof(cc_avail)) == 0) {
        if (strstr(cc_avail, "bbr"))
            (void)write_str("/proc/sys/net/ipv4/tcp_congestion_control", "bbr");
    }
    (void)write_str("/proc/sys/net/core/rmem_max", "16777216");
    (void)write_str("/proc/sys/net/core/wmem_max", "16777216");
    (void)write_str("/proc/sys/net/core/rmem_default", "262144");
    (void)write_str("/proc/sys/net/core/wmem_default", "262144");
    (void)write_str("/proc/sys/net/ipv4/tcp_rmem", "4096 262144 16777216");
    (void)write_str("/proc/sys/net/ipv4/tcp_wmem", "4096 262144 16777216");
    (void)write_str("/proc/sys/net/ipv4/tcp_fastopen", "3");
    (void)write_str("/proc/sys/net/ipv4/tcp_slow_start_after_idle", "0");

    /* 5. Cgroup CPU share & uclamp hierarchy (smooth foreground priority without starving Binder/GMS on 2-core Celeron!) */
    if (g_hw.has_cpuctl_shares) {
        (void)write_str("/dev/cpuctl/top-app/cpu.shares", "4096");
        (void)write_str("/dev/cpuctl/foreground/cpu.shares", "1024");
        (void)write_str("/dev/cpuctl/background/cpu.shares", "128");
        (void)write_str("/dev/cpuctl/system-background/cpu.shares", "256");
        (void)write_str("/dev/cpuctl/restricted/cpu.shares", "64");
    }
    if (g_hw.has_cpuctl_idle) {
        /* NEVER set cpu.idle=1 (SCHED_IDLE) on /dev/cpuctl/background: starves GMS/PlayStore/Binder into ANRs on 2-core CPU! */
        (void)write_str("/dev/cpuctl/background/cpu.idle", "0");
    }
    (void)write_str("/dev/cpuctl/top-app/cpu.uclamp.latency_sensitive", "1");
    (void)write_str("/dev/cpuctl/background/cpu.uclamp.max", "30");
    (void)write_str("/dev/cpuctl/system-background/cpu.uclamp.max", "40");
    (void)write_str("/dev/cpuctl/restricted/cpu.uclamp.max", "20");

    if (g_hw.has_cpuctl_cfs) {
        (void)write_str("/dev/cpuctl/background/cpu.cfs_period_us", "100000");
        (void)write_str("/dev/cpuctl/background/cpu.cfs_quota_us", "30000");
        (void)write_str("/dev/cpuctl/system-background/cpu.cfs_period_us", "100000");
        (void)write_str("/dev/cpuctl/system-background/cpu.cfs_quota_us", "45000");
        (void)write_str("/dev/cpuctl/restricted/cpu.cfs_period_us", "100000");
        (void)write_str("/dev/cpuctl/restricted/cpu.cfs_quota_us", "20000");
    }

    /* 6. I/O priority cgroup weights */
    if (g_hw.has_blkio_weight) {
        (void)write_str("/dev/blkio/blkio.weight", "1000");
        (void)write_str("/dev/blkio/background/blkio.weight", "100");
    }

    log_kmsg("Bare-metal kernel VM/MGLRU/cpuctl/blkio/network tuning applied");
}

static void set_schedutil_rate_limit(const char *us) {
    int wrote = 0;
    DIR *d = opendir("/sys/devices/system/cpu/cpufreq");
    if (d) {
        struct dirent *ent;
        while ((ent = readdir(d)) != NULL) {
            if (strncmp(ent->d_name, "policy", 6) != 0) continue;
            char p[192];
            snprintf(p, sizeof(p), "/sys/devices/system/cpu/cpufreq/%s/schedutil/rate_limit_us", ent->d_name);
            if (write_str(p, us) == 0) wrote = 1;
        }
        closedir(d);
    }
    if (!wrote) {
        (void)write_str("/sys/devices/system/cpu/cpufreq/schedutil/rate_limit_us", us);
    }
}

/* =========================================================================
 * Telemetry Readers (Zero-Fork /proc & /sys Sampling)
 * ========================================================================= */
static int sample_cpu_percent(void) {
    FILE *f = fopen("/proc/stat", "r");
    if (!f) return 0;
    char line[256];
    int pct = 0;
    if (fgets(line, sizeof(line), f)) {
        uint64_t u = 0, n = 0, s = 0, id = 0, io = 0, irq = 0, sirq = 0, st = 0;
        if (sscanf(line, "cpu %lu %lu %lu %lu %lu %lu %lu %lu",
                   &u, &n, &s, &id, &io, &irq, &sirq, &st) >= 4) {
            uint64_t idle = id + io;
            uint64_t total = u + n + s + idle + irq + sirq + st;
            if (g_prev_cpu_total > 0 && total > g_prev_cpu_total) {
                uint64_t dt = total - g_prev_cpu_total;
                uint64_t di = (idle >= g_prev_cpu_idle) ? (idle - g_prev_cpu_idle) : 0;
                pct = (int)(((dt - di) * 100ULL) / dt);
                if (pct < 0) pct = 0;
                if (pct > 100) pct = 100;
            }
            g_prev_cpu_total = total;
            g_prev_cpu_idle = idle;
        }
    }
    fclose(f);
    return pct;
}

static double sample_psi_avg10(const char *path) {
    char buf[256];
    if (read_str(path, buf, sizeof(buf)) != 0) return 0.0;
    const char *p = strstr(buf, "avg10=");
    if (!p) return 0.0;
    return atof(p + 6);
}

static void sample_meminfo(unsigned long *total_mb, unsigned long *avail_mb, unsigned long *swap_free_mb) {
    *total_mb = 0;
    *avail_mb = 0;
    *swap_free_mb = 0;
    FILE *f = fopen("/proc/meminfo", "r");
    if (!f) return;
    char line[128];
    while (fgets(line, sizeof(line), f)) {
        unsigned long val = 0;
        if (sscanf(line, "MemTotal: %lu kB", &val) == 1) *total_mb = val / 1024;
        else if (sscanf(line, "MemAvailable: %lu kB", &val) == 1) *avail_mb = val / 1024;
        else if (sscanf(line, "SwapFree: %lu kB", &val) == 1) *swap_free_mb = val / 1024;
    }
    fclose(f);
}

static int sample_peak_temp_c(void) {
    DIR *d = opendir("/sys/class/thermal");
    if (!d) return 0;
    struct dirent *ent;
    int max_c = 0;
    while ((ent = readdir(d)) != NULL) {
        if (strncmp(ent->d_name, "thermal_zone", 12) != 0) continue;
        char p[160];
        snprintf(p, sizeof(p), "/sys/class/thermal/%s/temp", ent->d_name);
        unsigned long mc = read_ulong(p, 0);
        if (mc >= 1000 && mc < 130000) {
            int c = (int)(mc / 1000);
            if (c > max_c) max_c = c;
        }
    }
    closedir(d);
    return max_c;
}

static int is_audio_pcm_running(void) {
    DIR *d = opendir("/proc/asound");
    if (!d) return 0;
    struct dirent *ent;
    int running = 0;
    while ((ent = readdir(d)) != NULL && !running) {
        if (strncmp(ent->d_name, "card", 4) != 0 || !isdigit((unsigned char)ent->d_name[4]))
            continue;
        char cdir[160];
        snprintf(cdir, sizeof(cdir), "/proc/asound/%s", ent->d_name);
        DIR *cd = opendir(cdir);
        if (!cd) continue;
        struct dirent *pe;
        while ((pe = readdir(cd)) != NULL && !running) {
            if (strncmp(pe->d_name, "pcm", 3) != 0 || !strstr(pe->d_name, "p"))
                continue;
            char spath[220], sbuf[128];
            snprintf(spath, sizeof(spath), "%s/%s/sub0/status", cdir, pe->d_name);
            if (read_str(spath, sbuf, sizeof(sbuf)) == 0 && strstr(sbuf, "RUNNING")) {
                running = 1;
            }
        }
        closedir(cd);
    }
    closedir(d);
    return running;
}

static int get_pid_cmdline(pid_t pid, char *out, size_t out_sz) {
    char p[64];
    snprintf(p, sizeof(p), "/proc/%d/cmdline", (int)pid);
    int fd = open(p, O_RDONLY);
    if (fd < 0) return -1;
    ssize_t n = read(fd, out, out_sz - 1);
    close(fd);
    if (n <= 0) {
        out[0] = '\0';
        return -1;
    }
    out[n] = '\0';
    return 0;
}

static uid_t get_pid_uid(pid_t pid) {
    char p[64];
    struct stat st;
    snprintf(p, sizeof(p), "/proc/%d", (int)pid);
    if (stat(p, &st) == 0) return st.st_uid;
    return 0;
}

static uint64_t get_pid_cpu_ticks(pid_t pid) {
    char p[64], buf[512];
    snprintf(p, sizeof(p), "/proc/%d/stat", (int)pid);
    if (read_str(p, buf, sizeof(buf)) != 0) return 0;
    char *rp = strrchr(buf, ')');
    if (!rp || rp[1] != ' ') return 0;
    char *cur = rp + 2;
    /* Fields after ')': 3=state ... 14=utime, 15=stime (index 11 and 12 from state) */
    int field = 3;
    uint64_t ut = 0, st = 0;
    while (*cur && field <= 15) {
        if (field == 14) ut = strtoull(cur, NULL, 10);
        else if (field == 15) st = strtoull(cur, NULL, 10);
        while (*cur && *cur != ' ') cur++;
        while (*cur == ' ') cur++;
        field++;
    }
    return ut + st;
}

static int is_video_player_pkg(const char *pkg) {
    static const char *const players[] = {
        "org.videolan.vlc",
        "org.xbmc.kodi",
        "org.smarttube",
        "com.teamsmart.videomanager",
        "com.google.android.youtube",
        "com.netflix",
        "com.amazon.amazonvideo",
        "com.disney.disneyplus",
        "com.plexapp",
        "org.jellyfin",
        "com.m3u.android",
        "ar.tvplayer.tv",
        "com.nst.iptvsmarters",
        "com.mxtech.videoplayer",
        "com.brouken.player",
        "is.xyz.mpv",
        "de.ard.audiothek",
        "de.zdf.android",
        "com.ard.mediathek",
        "tv.twitch",
        NULL
    };
    for (int i = 0; players[i]; i++) {
        if (strncmp(pkg, players[i], strlen(players[i])) == 0) return 1;
    }
    return 0;
}

static int is_gms_core_pkg(const char *pkg) {
    if (!pkg || !pkg[0]) return 0;
    return (strncmp(pkg, "com.google.android.gms", 22) == 0 ||
            strncmp(pkg, "com.google.android.gsf", 22) == 0 ||
            strncmp(pkg, "com.google.process.", 19) == 0);
}

static int is_throttlable_sys_bloat(const char *pkg) {
    /* Non-essential OS/ad/personalization background services: NEVER killed/shown in UI,
       silently capped into /dev/cpuctl/background (SCHED_IDLE + nice +19 + IDLE I/O) -> 0% CPU! */
    static const char *const bloat[] = {
        ".adservices",
        "com.android.adservices",
        "com.google.android.adservices",
        "com.android.ondevicepersonalization",
        "com.android.healthconnect",
        "com.android.managedprovisioning",
        "com.android.statementservice",
        "com.android.tv.feedbackconsent",
        "com.google.android.onetimeinitializer",
        "com.android.traceur",
        "com.android.printspooler",
        "com.android.cellbroadcast",
        "com.android.calllogbackup",
        "com.android.sharedstoragebackup",
        "com.android.localtransport",
        NULL
    };
    if (!pkg || !pkg[0]) return 0;
    for (int i = 0; bloat[i]; i++) {
        if (strncmp(pkg, bloat[i], strlen(bloat[i])) == 0) return 1;
    }
    return 0;
}

static int is_exempt_user_app(const char *pkg) {
    /* Exclude ALL internal Android/Google/LineageOS OS services & TV Home from "Open Apps" & auto-close.
       Only REAL user-launchable TV apps (Play Store, Files, Termux, YouTube, SmartTube, Kodi, Netflix, etc.)
       are tracked in Open Apps & enforced by MAX_BG_APPS=2! */
    static const char *const exempt[] = {
        "android.",
        "com.gathin.tvhome",
        "com.android.systemui",
        "com.android.tv.settings",
        "com.android.tv.feedbackconsent",
        "com.android.tv.provision",
        "com.android.settings",
        "com.android.bluetooth",
        "com.android.inputmethod",
        "com.android.providers",
        "com.android.networkstack",
        "com.android.permissioncontroller",
        "com.android.packageinstaller",
        "com.android.shell",
        "com.android.adservices",
        "com.android.ext.",
        "com.android.healthconnect",
        "com.android.managedprovisioning",
        "com.android.ondevicepersonalization",
        "com.android.statementservice",
        "com.android.cellbroadcast",
        "com.android.externalstorage",
        "com.android.printspooler",
        "com.android.traceur",
        "com.android.captiveportallogin",
        "com.android.dynsystem",
        "com.android.ons",
        "com.android.se",
        "com.android.pacprocessor",
        "com.android.proxyhandler",
        "com.android.sharedstoragebackup",
        "com.android.localtransport",
        "com.android.calllogbackup",
        "com.android.keychain",
        "com.android.certinstaller",
        "com.android.backupconfirm",
        "com.android.companiondevicemanager",
        "com.android.defcontainer",
        "com.android.devicelockcontroller",
        "com.android.hotwordenrollment",
        "com.android.intentresolver",
        "com.android.internal.",
        "com.android.location.",
        "com.android.mms.",
        "com.android.modulemetadata",
        "com.android.phone",
        "com.android.rkpdapp",
        "com.android.role.",
        "com.android.safetycenter",
        "com.android.sdksandbox",
        "com.android.server.",
        "com.android.soundpicker",
        "com.android.storagemanager",
        "com.android.vpndialogs",
        "com.android.wallpaper",
        "com.android.webview",
        "com.google.android.inputmethod",
        "com.google.android.gms",
        "com.google.android.gsf",
        "com.google.process.",
        "com.google.android.atv",
        "com.google.android.onetimeinitializer",
        "com.google.android.ext.",
        "com.google.android.adservices",
        "com.google.android.webview",
        "com.google.android.overlay",
        "com.google.android.packageinstaller",
        "com.google.android.configupdater",
        "com.google.android.partnersetup",
        "com.google.android.syncadapters",
        "com.google.android.backuptransport",
        "org.lineageos.updater",
        "org.lineageos.setupwizard",
        "org.lineageos.overlay",
        "org.lineageos.profiles",
        "org.lineageos.lineageparts",
        "org.lineageos.settings",
        "xtr.keymapper",
        NULL
    };
    if (!pkg || !pkg[0] || pkg[0] == '.') return 1;
    /* Only valid Android package names (must contain a dot, no slashes, starts with letter) */
    if (!isalpha((unsigned char)pkg[0]) || !strchr(pkg, '.') || strchr(pkg, '/')) return 1;
    for (int i = 0; exempt[i]; i++) {
        if (strncmp(pkg, exempt[i], strlen(exempt[i])) == 0) return 1;
    }
    return 0;
}

static int is_safe_pkg_token(const char *s) {
    if (!s || !s[0]) return 0;
    if (strcmp(s, "ALL") == 0) return 1;
    if (!strchr(s, '.')) return 0;
    for (const char *p = s; *p; p++) {
        unsigned char c = (unsigned char)*p;
        if (!(isalnum(c) || c == '.' || c == '_')) return 0;
    }
    return 1;
}

static int is_pid_frozen(uid_t uid, pid_t pid) {
    char fpath[128], val[16];
    snprintf(fpath, sizeof(fpath), "/sys/fs/cgroup/uid_%u/pid_%d/cgroup.freeze",
             (unsigned)uid, (int)pid);
    return (read_str(fpath, val, sizeof(val)) == 0 && val[0] == '1');
}

static int is_install_in_progress(void) {
    DIR *d = opendir("/proc");
    if (!d) return 0;
    struct dirent *ent;
    int busy = 0;
    while ((ent = readdir(d)) != NULL && !busy) {
        if (!isdigit((unsigned char)ent->d_name[0])) continue;
        pid_t pid = (pid_t)atoi(ent->d_name);
        if (pid <= 1) continue;
        char cmd[128];
        if (get_pid_cmdline(pid, cmd, sizeof(cmd)) != 0) continue;
        if (strstr(cmd, "dex2oat") || strstr(cmd, "com.android.packageinstaller") ||
            strstr(cmd, "installd")) {
            if (strstr(cmd, "dex2oat") || strstr(cmd, "packageinstaller")) {
                busy = 1;
            }
        }
    }
    closedir(d);
    return busy;
}

/* =========================================================================
 * Binder-Safe Linux Kernel Cold-Page Reclamation via process_madvise()
 * ========================================================================= */
static unsigned long get_pid_rss_kb(pid_t pid) {
    char p[64], line[128];
    snprintf(p, sizeof(p), "/proc/%d/status", (int)pid);
    FILE *f = fopen(p, "r");
    if (!f) return 0;
    unsigned long rss = 0;
    while (fgets(line, sizeof(line), f)) {
        if (sscanf(line, "VmRSS: %lu kB", &rss) == 1) break;
    }
    fclose(f);
    return rss;
}

static unsigned long reclaim_pid_cold_pages(pid_t pid, int aggressive) {
    if (!g_hw.has_process_madvise || pid <= 1) return 0;

    unsigned long rss_before = get_pid_rss_kb(pid);
    int pidfd = (int)syscall(SYS_pidfd_open, pid, 0U);
    if (pidfd < 0) {
        if (errno == ENOSYS) g_hw.has_process_madvise = 0;
        return 0;
    }

    char mpath[64];
    snprintf(mpath, sizeof(mpath), "/proc/%d/maps", (int)pid);
    FILE *fp = fopen(mpath, "r");
    if (!fp) {
        close(pidfd);
        return 0;
    }

    struct iovec vec[MAX_IOV_BATCH];
    int vcnt = 0;
    char line[384];
    int advice = aggressive ? MADV_PAGEOUT : MADV_COLD;

    while (fgets(line, sizeof(line), fp)) {
        unsigned long start = 0, end = 0;
        char perms[8] = "";
        if (sscanf(line, "%lx-%lx %7s", &start, &end, perms) != 3) continue;
        if (end <= start) continue;
        if (perms[0] != 'r' || perms[1] != 'w' || perms[3] != 'p') continue;
        if (strstr(line, "/dev/") || strstr(line, "[vvar]") || strstr(line, "[vdso]")) continue;
        unsigned long len = end - start;
        if (len < 65536UL || len > 256UL * 1024UL * 1024UL) continue;

        vec[vcnt].iov_base = (void *)(uintptr_t)start;
        vec[vcnt].iov_len = (size_t)len;
        vcnt++;

        if (vcnt >= MAX_IOV_BATCH) {
            ssize_t r = syscall(SYS_process_madvise, pidfd, vec, (size_t)vcnt, advice, 0U);
            if (r < 0 && errno == ENOSYS) {
                g_hw.has_process_madvise = 0;
                break;
            }
            vcnt = 0;
        }
    }

    if (vcnt > 0 && g_hw.has_process_madvise) {
        ssize_t r = syscall(SYS_process_madvise, pidfd, vec, (size_t)vcnt, advice, 0U);
        if (r < 0 && errno == ENOSYS) g_hw.has_process_madvise = 0;
    }

    fclose(fp);
    close(pidfd);
    unsigned long rss_after = get_pid_rss_kb(pid);
    return (rss_before > rss_after) ? (rss_before - rss_after) : 0;
}

/* =========================================================================
 * Count Kernel-Frozen Processes in /sys/fs/cgroup/uid_<U>/pid_<P>/cgroup.freeze
 * ========================================================================= */
static int count_kernel_frozen_apps(void) {
    DIR *d = opendir("/sys/fs/cgroup");
    if (!d) return 0;
    struct dirent *ue;
    int frozen_uids = 0;
    while ((ue = readdir(d)) != NULL) {
        if (strncmp(ue->d_name, "uid_", 4) != 0) continue;
        uid_t uid = (uid_t)strtoul(ue->d_name + 4, NULL, 10);
        if (uid < 10000) continue;
        char udir[160];
        snprintf(udir, sizeof(udir), "/sys/fs/cgroup/%s", ue->d_name);
        DIR *ud = opendir(udir);
        if (!ud) continue;
        struct dirent *pe;
        int uid_frozen = 0;
        while ((pe = readdir(ud)) != NULL) {
            if (strncmp(pe->d_name, "pid_", 4) != 0) continue;
            char fpath[240], val[16];
            snprintf(fpath, sizeof(fpath), "%s/%s/cgroup.freeze", udir, pe->d_name);
            if (read_str(fpath, val, sizeof(val)) == 0 && val[0] == '1') {
                uid_frozen = 1;
                break;
            }
        }
        closedir(ud);
        if (uid_frozen) frozen_uids++;
    }
    closedir(d);
    return frozen_uids;
}

/* =========================================================================
 * Elevate Critical Media / Display Daemons During Video Playback
 * ========================================================================= */
static void boost_core_media_daemons(int video_mode, uint64_t *media_ticks_out) {
    DIR *d = opendir("/proc");
    if (!d) return;
    struct dirent *ent;
    uint64_t total_media_ticks = 0;

    while ((ent = readdir(d)) != NULL) {
        if (!isdigit((unsigned char)ent->d_name[0])) continue;
        pid_t pid = (pid_t)atoi(ent->d_name);
        if (pid <= 1) continue;
        char cmd[160];
        if (get_pid_cmdline(pid, cmd, sizeof(cmd)) != 0) continue;

        /* Exclude audioserver from media_ticks so UI clicks/music don't falsely latch MODE_VIDEO_BOOST */
        int is_video_dec = (strstr(cmd, "c2-ffmpeg") || strstr(cmd, "media.swcodec") ||
                            strstr(cmd, "mediaserver"));
        int is_audio = (strstr(cmd, "audioserver") != NULL);
        int is_disp  = (strstr(cmd, "surfaceflinger") || strstr(cmd, "graphics.composer"));

        if (is_video_dec) {
            total_media_ticks += get_pid_cpu_ticks(pid);
        }
        if (video_mode && (is_video_dec || is_audio || is_disp)) {
            /* Never demote daemons Android already runs at higher priority (e.g. -16 / -19 / -20) */
            errno = 0;
            int cur_prio = getpriority(PRIO_PROCESS, (id_t)pid);
            if (errno == 0 && cur_prio > -10) {
                (void)setpriority(PRIO_PROCESS, (id_t)pid, -10);
            }
            set_ioprio_safe(pid, IOPRIO_CLASS_RT, 2);
            (void)write_ulong("/dev/cpuctl/top-app/cgroup.procs", (unsigned long)pid);
        } else if (is_disp) {
            /* Always guarantee Hardware Composer & SurfaceFlinger stay on top-app cpuctl */
            (void)write_ulong("/dev/cpuctl/top-app/cgroup.procs", (unsigned long)pid);
        }
    }
    closedir(d);
    if (media_ticks_out) *media_ticks_out = total_media_ticks;
}

/* =========================================================================
 * Apply Dynamic Mode (CPUFreq, Intel i915 GPU Freq, Cgroup Quotas, VM, I/O)
 * ========================================================================= */
static void set_block_readahead(const char *kb) {
    DIR *d = opendir("/sys/block");
    if (!d) return;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        const char *n = ent->d_name;
        if (strncmp(n, "sd", 2) != 0 && strncmp(n, "vd", 2) != 0 && strncmp(n, "nvme", 4) != 0)
            continue;
        char p[160];
        snprintf(p, sizeof(p), "/sys/block/%s/queue/read_ahead_kb", n);
        (void)write_str(p, kb);
    }
    closedir(d);
}

static void apply_mode_knobs(ResMode mode) {
    /* 1. Background CPU bandwidth & Linux 6.18 uclamp cap (non-starving on 2-core Celeron) */
    if (g_hw.has_cpuctl_cfs) {
        long bg_q = 30000;     /* 30% of 1 core for background */
        long sysbg_q = 45000;  /* 45% of 1 core for system-background */
        long rst_q = 20000;    /* 20% cap for restricted background apps */
        if (mode == MODE_VIDEO_BOOST || mode == MODE_THERMAL_GUARD || g_profile == PROF_PERFORMANCE) {
            bg_q = 20000;
            sysbg_q = 30000;
            rst_q = 10000;
        }
        (void)write_long("/dev/cpuctl/background/cpu.cfs_quota_us", bg_q);
        (void)write_long("/dev/cpuctl/system-background/cpu.cfs_quota_us", sysbg_q);
        (void)write_long("/dev/cpuctl/restricted/cpu.cfs_quota_us", rst_q);
    }
    if (g_hw.has_cpuctl_uclamp) {
        const char *bg_max = (mode == MODE_VIDEO_BOOST || mode == MODE_THERMAL_GUARD || g_profile == PROF_PERFORMANCE) ? "20" : "30";
        const char *top_min = (mode == MODE_VIDEO_BOOST) ? "45"
                            : (mode == MODE_UI_BOOST || g_profile == PROF_PERFORMANCE) ? "25"
                            : "0";
        (void)write_str("/dev/cpuctl/background/cpu.uclamp.max", bg_max);
        (void)write_str("/dev/cpuctl/top-app/cpu.uclamp.min", top_min);
    }
    if (g_hw.has_cpuctl_idle) {
        (void)write_str("/dev/cpuctl/background/cpu.idle", "0");
    }

    /* 2. CPUFreq scaling floor & turbo */
    if (g_hw.has_cpufreq && g_hw.cpu_max_khz > g_hw.cpu_min_khz) {
        unsigned long target_min = g_hw.cpu_min_khz;
        if (mode == MODE_VIDEO_BOOST || g_profile == PROF_PERFORMANCE) {
            target_min = g_hw.cpu_min_khz + ((g_hw.cpu_max_khz - g_hw.cpu_min_khz) * 65UL) / 100UL;
        } else if (mode == MODE_UI_BOOST) {
            target_min = g_hw.cpu_min_khz + ((g_hw.cpu_max_khz - g_hw.cpu_min_khz) * 35UL) / 100UL;
        }
        for (int c = 0; c < g_hw.ncpu; c++) {
            char pmin[128];
            snprintf(pmin, sizeof(pmin), "/sys/devices/system/cpu/cpu%d/cpufreq/scaling_min_freq", c);
            (void)write_ulong(pmin, target_min);
        }
    }
    if (g_hw.has_intel_pstate) {
        (void)write_str("/sys/devices/system/cpu/intel_pstate/no_turbo",
                        (mode == MODE_THERMAL_GUARD) ? "1" : "0");
    }

    /* 3. Intel i915 DRM GPU min & boost frequency */
    if (g_hw.has_i915_freq && g_hw.gpu_card_idx >= 0 && g_hw.gpu_rp0_mhz >= g_hw.gpu_rpn_mhz) {
        char pmin[128], pboost[128];
        snprintf(pmin, sizeof(pmin), "/sys/class/drm/card%d/gt_min_freq_mhz", g_hw.gpu_card_idx);
        snprintf(pboost, sizeof(pboost), "/sys/class/drm/card%d/gt_boost_freq_mhz", g_hw.gpu_card_idx);
        unsigned long gmin = g_hw.gpu_rpn_mhz;
        unsigned long gboost = g_hw.gpu_rp0_mhz;
        if (mode == MODE_VIDEO_BOOST || g_profile == PROF_PERFORMANCE) {
            gmin = g_hw.gpu_rpn_mhz + ((g_hw.gpu_rp0_mhz - g_hw.gpu_rpn_mhz) * 75UL) / 100UL;
            gboost = g_hw.gpu_rp0_mhz;
        } else if (mode == MODE_UI_BOOST) {
            gmin = g_hw.gpu_rp1_mhz > 0 ? g_hw.gpu_rp1_mhz : g_hw.gpu_rpn_mhz;
            gboost = g_hw.gpu_rp0_mhz;
        } else if (mode == MODE_THERMAL_GUARD) {
            gmin = g_hw.gpu_rpn_mhz;
            gboost = g_hw.gpu_rp1_mhz > 0 ? g_hw.gpu_rp1_mhz : g_hw.gpu_rpn_mhz;
        }
        (void)write_ulong(pmin, gmin);
        (void)write_ulong(pboost, gboost);
    }

    /* 4. VM swappiness, Linux 6.18 schedutil rate_limit_us & sequential read-ahead */
    if (mode == MODE_VIDEO_BOOST) {
        (void)write_str("/proc/sys/vm/swappiness", "10");
        set_schedutil_rate_limit("500");
        set_block_readahead("512");
    } else {
        (void)write_str("/proc/sys/vm/swappiness", "25");
        set_schedutil_rate_limit("2000");
        set_block_readahead("128");
    }
}

/* =========================================================================
 * USB HID (M5 Air Mouse 2.4G Dongle) & Bluetooth 5.0/5.2 Zero-Sleep Guard
 * ========================================================================= */
static void guard_usb_hid_and_bt(void) {
    DIR *d = opendir("/sys/bus/usb/devices");
    int guarded = 0;
    if (d) {
        struct dirent *ent;
        while ((ent = readdir(d)) != NULL) {
            if (ent->d_name[0] == '.' || !strchr(ent->d_name, ':')) continue;
            char pcls[192], cls[16];
            snprintf(pcls, sizeof(pcls), "/sys/bus/usb/devices/%s/bInterfaceClass", ent->d_name);
            if (read_str(pcls, cls, sizeof(cls)) != 0) continue;
            /* Class 03 = HID (Air Mouse / Remote / Keyboard), Class e0 = Wireless / BT, Class 01 = USB Audio (Air Mouse Mic) */
            if (strcmp(cls, "03") != 0 && strcmp(cls, "e0") != 0 && strcmp(cls, "01") != 0) continue;

            /* Parent USB device is the prefix before ':' */
            char devname[96];
            snprintf(devname, sizeof(devname), "%s", ent->d_name);
            char *colon = strchr(devname, ':');
            if (colon) *colon = '\0';

            char pctrl[192], pwake[192], cur[32];
            snprintf(pctrl, sizeof(pctrl), "/sys/bus/usb/devices/%s/power/control", devname);
            snprintf(pwake, sizeof(pwake), "/sys/bus/usb/devices/%s/power/wakeup", devname);
            if (read_str(pctrl, cur, sizeof(cur)) == 0 && strcmp(cur, "on") == 0) {
                guarded++;
            } else if (write_str(pctrl, "on") == 0) {
                guarded++;
            }
            if (read_str(pwake, cur, sizeof(cur)) == 0 && strcmp(cur, "enabled") != 0) {
                (void)write_str(pwake, "enabled");
            }
        }
        closedir(d);
    }
    g_usb_hid_guarded = guarded;

    /* Live Bluetooth HCI hotplug detection */
    int has_hci = 0;
    DIR *bd = opendir("/sys/class/bluetooth");
    if (bd) {
        struct dirent *be;
        while ((be = readdir(bd)) != NULL) {
            if (strncmp(be->d_name, "hci", 3) == 0) {
                has_hci = 1;
                break;
            }
        }
        closedir(bd);
    }
    if (g_last_bt_hci != -1 && has_hci != g_last_bt_hci) {
        log_kmsg(has_hci ? "Bluetooth HCI hotplug detected -> activating BT stack"
                         : "Bluetooth HCI removed -> syncing standby state");
        run_helper_bg("bt-hotplug", has_hci ? "1" : "0", NULL);
    }
    g_last_bt_hci = has_hci;
}

/* =========================================================================
 * Read CleanYourTV User Profile, Max-BG Limit & Close/Trim Requests (0-fork stat)
 * ========================================================================= */
static int check_launcher_config(void) {
    struct stat st;
    if (stat(LAUNCHER_CFG, &st) != 0) return 0;
    if (st.st_mtime == g_last_cfg_mtime) return 0;
    g_last_cfg_mtime = st.st_mtime;

    int trim_now = 0;
    unsigned long new_close_seq = 0;
    char new_close_pkg[128] = "";

    FILE *f = fopen(LAUNCHER_CFG, "r");
    if (!f) return 0;
    char line[192];
    while (fgets(line, sizeof(line), f)) {
        line[strcspn(line, "\r\n")] = '\0';
        if (strncmp(line, "profile=", 8) == 0) {
            const char *v = line + 8;
            if (strcmp(v, "video") == 0) g_profile = PROF_VIDEO;
            else if (strcmp(v, "performance") == 0) g_profile = PROF_PERFORMANCE;
            else if (strcmp(v, "eco") == 0) g_profile = PROF_ECO;
            else g_profile = PROF_AUTO;
        } else if (strncmp(line, "max_bg_apps=", 12) == 0) {
            int lim = atoi(line + 12);
            if (lim < 0) lim = 0;
            if (lim > 4) lim = 4;
            g_max_bg_apps = lim;
        } else if (strncmp(line, "trim_seq=", 9) == 0) {
            unsigned long seq = strtoul(line + 9, NULL, 10);
            if (seq > g_last_trim_seq) {
                g_last_trim_seq = seq;
                trim_now = 1;
            }
        } else if (strncmp(line, "close_seq=", 10) == 0) {
            new_close_seq = strtoul(line + 10, NULL, 10);
        } else if (strncmp(line, "close_pkg=", 10) == 0) {
            snprintf(new_close_pkg, sizeof(new_close_pkg), "%s", line + 10);
        }
    }
    fclose(f);

    if (new_close_seq > g_last_close_seq && is_safe_pkg_token(new_close_pkg)) {
        g_last_close_seq = new_close_seq;
        snprintf(g_pending_close_pkg, sizeof(g_pending_close_pkg), "%s", new_close_pkg);
        trim_now = 1;
    }
    return trim_now;
}

/* =========================================================================
 * Track Foreground / Background User Apps, Hard Max-BG Limit & Smart GMS Cap
 * ========================================================================= */
static int get_pid_oom_adj(pid_t pid) {
    char p[64], buf[32];
    snprintf(p, sizeof(p), "/proc/%d/oom_score_adj", (int)pid);
    if (read_str(p, buf, sizeof(buf)) != 0) return 1000;
    return atoi(buf);
}

static int uid_has_active_fg(uid_t target_uid, const pid_t *fg_pids, int fg_cnt) {
    for (int i = 0; i < fg_cnt; i++) {
        if (get_pid_uid(fg_pids[i]) == target_uid) return 1;
    }
    return 0;
}

static void restore_tracked_app(TrackedApp *a) {
    int is_vid = is_video_player_pkg(a->pkg);
    int target_nice = is_vid ? -6 : -4;
    if (a->demoted || a->restricted || !a->is_fg_now) {
        int was_restricted = a->restricted;
        (void)setpriority(PRIO_PROCESS, (id_t)a->pid, target_nice);
        set_ioprio_safe(a->pid, is_vid ? IOPRIO_CLASS_RT : IOPRIO_CLASS_BE, is_vid ? 2 : 0);
        (void)write_ulong("/dev/cpuctl/top-app/cgroup.procs", (unsigned long)a->pid);
        a->demoted = 0;
        a->restricted = 0;
        a->is_fg_now = 1;
        a->is_frozen_now = 0;
        if (was_restricted) {
            run_helper_bg("restore-app", a->pkg, NULL);
        }
    }
}

static void throttle_gms_background(time_t now, int gms_active_fg, int mem_pressure_high, int force_trim) {
    DIR *pd = opendir("/proc");
    if (!pd) return;
    struct dirent *pe;
    int trimmed_one = 0;
    while ((pe = readdir(pd)) != NULL) {
        if (!isdigit((unsigned char)pe->d_name[0])) continue;
        pid_t pid = (pid_t)atoi(pe->d_name);
        if (pid <= 1) continue;
        if (get_pid_uid(pid) < 10000) continue;

        char cmd[128];
        if (get_pid_cmdline(pid, cmd, sizeof(cmd)) != 0 || !cmd[0]) continue;
        char base[128];
        snprintf(base, sizeof(base), "%s", cmd);
        char *col = strchr(base, ':');
        if (col) *col = '\0';

        /* Silently cap non-essential OS/ad/personalization background services to SCHED_IDLE + nice +19 */
        if (is_throttlable_sys_bloat(base)) {
            int oom_b = get_pid_oom_adj(pid);
            if (oom_b > 0) {
                (void)setpriority(PRIO_PROCESS, (id_t)pid, 19);
                set_ioprio_safe(pid, IOPRIO_CLASS_IDLE, 0);
                (void)write_ulong("/dev/cpuctl/background/cgroup.procs", (unsigned long)pid);
            }
            continue;
        }
        if (!is_gms_core_pkg(base)) continue;

        int oom = get_pid_oom_adj(pid);
        int boot_grace = (g_start_ts > 0 && (now - g_start_ts) < 90);
        if (gms_active_fg || boot_grace || oom <= 200) {
            /* User is using Play Store / TV Settings / Google Login, or boot check-in -> full responsiveness! */
            (void)setpriority(PRIO_PROCESS, (id_t)pid, 0);
            set_ioprio_safe(pid, IOPRIO_CLASS_BE, 0);
            (void)write_ulong("/dev/cpuctl/foreground/cgroup.procs", (unsigned long)pid);
        } else if (oom >= 300) {
            /* Genuinely idle cached GMS -> gentle system-background cap (NEVER SCHED_IDLE -> zero Binder ANRs!) */
            (void)setpriority(PRIO_PROCESS, (id_t)pid, 6);
            set_ioprio_safe(pid, IOPRIO_CLASS_BE, 6);
            (void)write_ulong("/dev/cpuctl/system-background/cgroup.procs", (unsigned long)pid);
            if ((force_trim || mem_pressure_high) && !trimmed_one && (now - g_last_gms_trim_ts) >= 60) {
                char pid_str[16];
                snprintf(pid_str, sizeof(pid_str), "%d", (int)pid);
                run_helper_bg("trim-gms", pid_str, NULL);
                g_total_reclaimed_kb += reclaim_pid_cold_pages(pid, 0);
                g_last_gms_trim_ts = now;
                trimmed_one = 1;
            }
        }
    }
    closedir(pd);
}

static int compare_unique_apps(const void *pa, const void *pb) {
    const UniqueUserApp *a = (const UniqueUserApp *)pa;
    const UniqueUserApp *b = (const UniqueUserApp *)pb;
    if (a->is_fg != b->is_fg) return b->is_fg - a->is_fg;
    if (a->last_fg_ts != b->last_fg_ts) return (a->last_fg_ts < b->last_fg_ts) ? 1 : -1;
    return strcmp(a->pkg, b->pkg);
}

static void update_app_lifecycle(time_t now, int mem_pressure_high, int force_trim_all,
                                 char *fg_pkg_out, size_t fg_pkg_sz,
                                 int *fg_is_video_out, int *restricted_cnt_out,
                                 UniqueUserApp *unique_out, int *unique_cnt_out) {
    /* 1. Read ONLY true active foreground PIDs (exact FOREGROUND_APP_ADJ: oom_score_adj == 0) */
    pid_t fg_pids[MAX_FG_PIDS];
    int fg_cnt = 0;
    fg_pkg_out[0] = '\0';
    *fg_is_video_out = 0;

    DIR *fgd = opendir("/proc");
    if (fgd) {
        struct dirent *fe;
        while ((fe = readdir(fgd)) != NULL && fg_cnt < MAX_FG_PIDS) {
            if (!isdigit((unsigned char)fe->d_name[0])) continue;
            pid_t p = (pid_t)atoi(fe->d_name);
            if (p <= 1) continue;
            if (get_pid_uid(p) < 10000) continue;
            int oom = get_pid_oom_adj(p);
            if (oom == 0) {
                fg_pids[fg_cnt++] = p;
            }
        }
        closedir(fgd);
    }

    for (int i = 0; i < g_app_count; i++) g_apps[i].seen_this_tick = 0;

    /* 2. Record foreground user apps & restore/boost priority */
    int fg_pkg_best_oom = 1000;
    int gms_needed_fg = 0;
    for (int i = 0; i < fg_cnt; i++) {
        pid_t pid = fg_pids[i];
        uid_t uid = get_pid_uid(pid);
        if (uid < 10000) continue;
        char pkg[128];
        if (get_pid_cmdline(pid, pkg, sizeof(pkg)) != 0 || !pkg[0]) continue;
        char base_pkg[128];
        snprintf(base_pkg, sizeof(base_pkg), "%s", pkg);
        char *col = strchr(base_pkg, ':');
        if (col) *col = '\0';

        int oom = get_pid_oom_adj(pid);
        int is_home = (strcmp(base_pkg, "com.gathin.tvhome") == 0);
        int is_exempt = is_exempt_user_app(base_pkg);
        if (strcmp(base_pkg, "com.android.vending") == 0 ||
            strcmp(base_pkg, "com.android.tv.settings") == 0 ||
            strcmp(base_pkg, "com.android.settings") == 0 ||
            (is_gms_core_pkg(base_pkg) && oom >= 0 && oom <= 200)) {
            gms_needed_fg = 1;
        }
        if ((is_home || !is_exempt) && oom >= 0 && oom < fg_pkg_best_oom) {
            fg_pkg_best_oom = oom;
            snprintf(fg_pkg_out, fg_pkg_sz, "%s", base_pkg);
        }
        if (is_video_player_pkg(base_pkg) && oom >= 0 && oom <= 100) *fg_is_video_out = 1;
        if (is_exempt) continue;

        int idx = -1;
        for (int j = 0; j < g_app_count; j++) {
            if (g_apps[j].pid == pid && g_apps[j].uid == uid && strcmp(g_apps[j].pkg, base_pkg) == 0) {
                idx = j;
                break;
            }
        }
        if (idx < 0 && g_app_count < MAX_TRACKED_APPS) {
            idx = g_app_count++;
            memset(&g_apps[idx], 0, sizeof(TrackedApp));
            g_apps[idx].pid = pid;
            g_apps[idx].uid = uid;
            snprintf(g_apps[idx].pkg, sizeof(g_apps[idx].pkg), "%s", base_pkg);
        }
        if (idx >= 0) {
            restore_tracked_app(&g_apps[idx]);
            g_apps[idx].last_fg_ts = now;
            g_apps[idx].rss_kb = get_pid_rss_kb(pid);
            g_apps[idx].seen_this_tick = 1;
        }
    }

    /* 3. Discover any non-exempt user apps running in /proc */
    DIR *pd = opendir("/proc");
    if (pd) {
        struct dirent *pe;
        while ((pe = readdir(pd)) != NULL) {
            if (!isdigit((unsigned char)pe->d_name[0])) continue;
            pid_t pid = (pid_t)atoi(pe->d_name);
            if (pid <= 1) continue;
            uid_t uid = get_pid_uid(pid);
            if (uid < 10000) continue;

            int already_fg = 0;
            for (int i = 0; i < fg_cnt; i++) {
                if (fg_pids[i] == pid) { already_fg = 1; break; }
            }
            if (already_fg) continue;

            char pkg[128];
            if (get_pid_cmdline(pid, pkg, sizeof(pkg)) != 0 || !pkg[0]) continue;
            char *col = strchr(pkg, ':');
            if (col) *col = '\0';
            if (is_exempt_user_app(pkg)) continue;

            int idx = -1;
            for (int j = 0; j < g_app_count; j++) {
                if (g_apps[j].pid == pid && g_apps[j].uid == uid && strcmp(g_apps[j].pkg, pkg) == 0) {
                    idx = j;
                    break;
                }
            }
            if (idx >= 0) {
                g_apps[idx].seen_this_tick = 1;
                g_apps[idx].rss_kb = get_pid_rss_kb(pid);
                continue;
            }

            if (g_app_count < MAX_TRACKED_APPS) {
                idx = g_app_count++;
                memset(&g_apps[idx], 0, sizeof(TrackedApp));
                g_apps[idx].pid = pid;
                g_apps[idx].uid = uid;
                snprintf(g_apps[idx].pkg, sizeof(g_apps[idx].pkg), "%s", pkg);
                g_apps[idx].last_fg_ts = now - 3;
                g_apps[idx].rss_kb = get_pid_rss_kb(pid);
                g_apps[idx].seen_this_tick = 1;
            }
        }
        closedir(pd);
    }

    /* 4. Handle immediate user-requested Close App / Close All from CleanYourTV */
    int install_busy = is_install_in_progress();
    if (g_pending_close_pkg[0]) {
        if (strcmp(g_pending_close_pkg, "ALL") == 0) {
            char closed_seen[MAX_TRACKED_APPS][128];
            int closed_n = 0;
            for (int i = 0; i < g_app_count; i++) {
                if (is_exempt_user_app(g_apps[i].pkg)) continue;
                int dup = 0;
                for (int c = 0; c < closed_n; c++) {
                    if (strcmp(closed_seen[c], g_apps[i].pkg) == 0) { dup = 1; break; }
                }
                if (!dup && closed_n < MAX_TRACKED_APPS) {
                    snprintf(closed_seen[closed_n++], 128, "%s", g_apps[i].pkg);
                    run_helper_bg("close-app", g_apps[i].pkg, NULL);
                    g_apps[i].last_close_req_ts = now;
                    g_total_closed_apps++;
                }
            }
            log_kmsg("Manual Close-All triggered from CleanYourTV");
        } else if (!is_exempt_user_app(g_pending_close_pkg)) {
            char msg[192];
            snprintf(msg, sizeof(msg), "Manual Close-App: %s", g_pending_close_pkg);
            log_kmsg(msg);
            run_helper_bg("close-app", g_pending_close_pkg, NULL);
            g_total_closed_apps++;
            for (int i = 0; i < g_app_count; i++) {
                if (strcmp(g_apps[i].pkg, g_pending_close_pkg) == 0) {
                    g_apps[i].last_close_req_ts = now;
                }
            }
        }
        g_pending_close_pkg[0] = '\0';
    }

    /* 5. Prune dead PIDs & enforce rapid Zero-CPU background restriction + MADV_PAGEOUT */
    int w = 0;
    int restricted_cnt = 0;
    for (int i = 0; i < g_app_count; i++) {
        TrackedApp *a = &g_apps[i];
        if (!a->seen_this_tick) {
            char p[48];
            snprintf(p, sizeof(p), "/proc/%d", (int)a->pid);
            if (access(p, F_OK) != 0) continue; /* process exited */
        }
        if (w != i) g_apps[w] = *a;
        a = &g_apps[w++];

        int is_fg = 0;
        for (int k = 0; k < fg_cnt; k++) {
            if (fg_pids[k] == a->pid) { is_fg = 1; break; }
        }
        int oom = get_pid_oom_adj(a->pid);
        /* True active foreground apps only (exact FOREGROUND_APP_ADJ == 0) */
        if (is_fg || uid_has_active_fg(a->uid, fg_pids, fg_cnt) || oom == 0) {
            restore_tracked_app(a);
            a->last_fg_ts = now;
            a->is_fg_now = 1;
            a->is_frozen_now = 0;
            continue;
        }
        a->is_fg_now = 0;
        a->is_frozen_now = is_pid_frozen(a->uid, a->pid);

        long bg_age = (long)(now - a->last_fg_ts);
        int is_vending = (strcmp(a->pkg, "com.android.vending") == 0);
        int boot_grace = (g_start_ts > 0 && (now - g_start_ts) < 90);
        /* NEVER starve/freeze Google Play Store (com.android.vending) in background or during boot grace:
           Play Store runs background auth/updates/installs via Binder IPC with GMS -> restricting causes bg ANRs! */
        if (is_vending || boot_grace) continue;

        /* Within 5s of leaving foreground: gentle background CPU/IO cap */
        if ((bg_age >= 5 || force_trim_all) && !a->demoted) {
            (void)setpriority(PRIO_PROCESS, (id_t)a->pid, 15);
            set_ioprio_safe(a->pid, IOPRIO_CLASS_IDLE, 0);
            if (write_ulong("/dev/cpuctl/restricted/cgroup.procs", (unsigned long)a->pid) != 0) {
                (void)write_ulong("/dev/cpuctl/background/cgroup.procs", (unsigned long)a->pid);
            }
            a->demoted = 1;
        }

        /* Within 12s in background: trim GPU/RAM + restricted standby + make-uid-idle -> Kernel Freezer */
        if ((bg_age >= 12 || force_trim_all) && !a->restricted) {
            char pid_str[16];
            snprintf(pid_str, sizeof(pid_str), "%d", (int)a->pid);
            run_helper_bg("restrict-app", a->pkg, pid_str);
            a->restricted = 1;
        }

        /* Within 15s in background: cold-page reclamation via process_madvise(MADV_PAGEOUT) */
        if (force_trim_all ||
            (bg_age >= 15 && (a->last_reclaim_ts == 0 || (mem_pressure_high && (now - a->last_reclaim_ts) >= 30)))) {
            unsigned long kb = reclaim_pid_cold_pages(a->pid, 1);
            g_total_reclaimed_kb += kb;
            a->last_reclaim_ts = now;
        }

        if (a->restricted || a->demoted) restricted_cnt++;
    }
    g_app_count = w;
    *restricted_cnt_out = restricted_cnt;

    /* 6. Deduplicate tracked user apps by package & enforce HARD max_bg_apps (default = 2!) */
    UniqueUserApp uniq[MAX_TRACKED_APPS];
    int ucnt = 0;
    for (int i = 0; i < g_app_count; i++) {
        TrackedApp *a = &g_apps[i];
        int ui = -1;
        for (int j = 0; j < ucnt; j++) {
            if (strcmp(uniq[j].pkg, a->pkg) == 0) { ui = j; break; }
        }
        if (ui < 0 && ucnt < MAX_TRACKED_APPS) {
            ui = ucnt++;
            memset(&uniq[ui], 0, sizeof(UniqueUserApp));
            snprintf(uniq[ui].pkg, sizeof(uniq[ui].pkg), "%s", a->pkg);
            uniq[ui].uid = a->uid;
            uniq[ui].last_fg_ts = a->last_fg_ts;
            uniq[ui].last_close_req_ts = a->last_close_req_ts;
        }
        if (ui >= 0) {
            if (a->last_fg_ts > uniq[ui].last_fg_ts) uniq[ui].last_fg_ts = a->last_fg_ts;
            if (a->last_close_req_ts > uniq[ui].last_close_req_ts) uniq[ui].last_close_req_ts = a->last_close_req_ts;
            uniq[ui].total_rss_kb += a->rss_kb;
            if (a->is_fg_now) uniq[ui].is_fg = 1;
            if (a->is_frozen_now) uniq[ui].is_frozen = 1;
            if (a->restricted || a->demoted) uniq[ui].is_restricted = 1;
        }
    }
    if (ucnt > 1) {
        qsort(uniq, (size_t)ucnt, sizeof(UniqueUserApp), compare_unique_apps);
    }

    int bg_rank = 0;
    for (int i = 0; i < ucnt; i++) {
        if (uniq[i].is_fg) continue;
        bg_rank++;
        if (bg_rank > g_max_bg_apps) {
            long bg_age = (long)(now - uniq[i].last_fg_ts);
            int is_vending = (strcmp(uniq[i].pkg, "com.android.vending") == 0);
            long grace = is_vending ? 25 : 4;
            if (is_vending && install_busy) continue;
            if ((bg_age >= grace || force_trim_all) &&
                (uniq[i].last_close_req_ts == 0 || (now - uniq[i].last_close_req_ts) >= 8)) {
                char msg[200];
                snprintf(msg, sizeof(msg), "Max-BG(%d) auto-closing excess app #%d: %s",
                         g_max_bg_apps, bg_rank, uniq[i].pkg);
                log_kmsg(msg);
                run_helper_bg("close-app", uniq[i].pkg, NULL);
                g_total_closed_apps++;
                for (int k = 0; k < g_app_count; k++) {
                    if (strcmp(g_apps[k].pkg, uniq[i].pkg) == 0) {
                        g_apps[k].last_close_req_ts = now;
                    }
                }
            }
        }
    }

    /* 7. Smart GMS background throttling (full speed when Play Store/Login open; capped otherwise!) */
    throttle_gms_background(now, gms_needed_fg || install_busy, mem_pressure_high, force_trim_all);

    /* Copy sorted unique open user apps for CleanYourTV live property export */
    if (unique_out && unique_cnt_out) {
        int copy_n = (ucnt < 6) ? ucnt : 6;
        for (int i = 0; i < copy_n; i++) unique_out[i] = uniq[i];
        *unique_cnt_out = copy_n;
    }
}

static const char *mode_name(ResMode m) {
    switch (m) {
        case MODE_VIDEO_BOOST:   return "VIDEO_BOOST";
        case MODE_UI_BOOST:      return "UI_BOOST";
        case MODE_THERMAL_GUARD: return "THERMAL_GUARD";
        default:                 return "IDLE";
    }
}

static const char *profile_name(UserProfile p) {
    switch (p) {
        case PROF_VIDEO:       return "video";
        case PROF_PERFORMANCE: return "performance";
        case PROF_ECO:         return "eco";
        default:               return "auto";
    }
}

/* =========================================================================
 * Main Daemon Loop
 * ========================================================================= */
int main(int argc, char **argv) {
    int oneshot = (argc >= 2 && strcmp(argv[1], "--oneshot") == 0);

    signal(SIGTERM, handle_signal);
    signal(SIGINT, handle_signal);
    signal(SIGPIPE, SIG_IGN);

    mkdir("/data/misc/q190", 0755);
    g_start_ts = mono_now();
    probe_hardware_caps();
    apply_baremetal_kernel_tuning();
    guard_usb_hid_and_bt();
    if (!oneshot) {
        run_helper_bg("init-policy", NULL, NULL);
    }

    /* Elevate daemon itself slightly so it can intervene cleanly under load */
    (void)setpriority(PRIO_PROCESS, 0, -4);

    unsigned long tick = 0;
    while (g_running) {
        time_t now = mono_now();
        reap_children();

        int force_trim = check_launcher_config();
        int cpu_pct = sample_cpu_percent();
        double psi_cpu = sample_psi_avg10("/proc/pressure/cpu");
        double psi_mem = sample_psi_avg10("/proc/pressure/memory");
        double psi_io  = sample_psi_avg10("/proc/pressure/io");
        unsigned long mem_total = 0, mem_avail = 0, swap_free = 0;
        sample_meminfo(&mem_total, &mem_avail, &swap_free);
        int temp_c = sample_peak_temp_c();

        /* Periodic USB HID / BT hotplug guard every 2 seconds */
        if ((tick % 2) == 0) {
            guard_usb_hid_and_bt();
        }

        int mem_pressure_high = (psi_mem >= 2.0) || (mem_total > 0 && (mem_avail * 100UL / mem_total) < 28);
        char fg_pkg[128] = "";
        int fg_is_video = 0;
        int restricted_cnt = 0;
        UniqueUserApp open_apps[6];
        int open_cnt = 0;
        update_app_lifecycle(now, mem_pressure_high, force_trim,
                             fg_pkg, sizeof(fg_pkg), &fg_is_video, &restricted_cnt,
                             open_apps, &open_cnt);

        /* Detect active media/video playback (excludes audioserver so UI clicks don't trigger VIDEO_BOOST) */
        int audio_running = is_audio_pcm_running();
        uint64_t media_ticks = 0;
        boost_core_media_daemons(g_mode == MODE_VIDEO_BOOST || fg_is_video || audio_running, &media_ticks);
        int media_decoding = 0;
        if (g_prev_media_ticks > 0 && media_ticks > g_prev_media_ticks + 2) {
            media_decoding = 1;
        }
        g_prev_media_ticks = media_ticks;

        int video_active = (fg_is_video || media_decoding);
        if (video_active) g_last_video_ts = now;
        /* Hold video boost for 4s monotonic hysteresis across chapter/buffer transitions */
        int video_hold = (g_last_video_ts > 0 && (now - g_last_video_ts) <= 4);

        /* Thermal hysteresis (latch at >= 84C, release at <= 76C) */
        if (temp_c >= 84) g_thermal_latched = 1;
        else if (temp_c <= 76) g_thermal_latched = 0;

        /* State machine selection */
        ResMode next_mode = MODE_IDLE;
        if (g_thermal_latched) {
            next_mode = MODE_THERMAL_GUARD;
        } else if (g_profile == PROF_VIDEO || video_hold) {
            next_mode = MODE_VIDEO_BOOST;
        } else if (g_profile == PROF_PERFORMANCE || cpu_pct >= 30 || psi_cpu >= 5.0 ||
                   (fg_pkg[0] && strcmp(fg_pkg, "com.gathin.tvhome") != 0)) {
            next_mode = MODE_UI_BOOST;
        } else {
            next_mode = MODE_IDLE;
        }

        int mode_changed = (next_mode != g_mode);
        if (mode_changed || tick == 0 || force_trim) {
            g_mode = next_mode;
            apply_mode_knobs(g_mode);
        }

        /* Count kernel-frozen apps & read current GPU freq every 2s (or on first tick) */
        static int frozen_apps = 0;
        static unsigned long gpu_cur_mhz = 0;
        if ((tick % 2) == 0 || force_trim) {
            frozen_apps = count_kernel_frozen_apps();
            if (g_hw.has_i915_freq && g_hw.gpu_card_idx >= 0) {
                char pcur[128];
                snprintf(pcur, sizeof(pcur), "/sys/class/drm/card%d/gt_cur_freq_mhz", g_hw.gpu_card_idx);
                gpu_cur_mhz = read_ulong(pcur, 0);
            }
        }

        int bg_quota_pct = (!g_hw.has_cpuctl_cfs && !g_hw.has_cpuctl_uclamp) ? 100
                           : (g_mode == MODE_VIDEO_BOOST || g_mode == MODE_THERMAL_GUARD || g_profile == PROF_PERFORMANCE) ? 20
                           : 30;
        unsigned long reclaimed_mb = g_total_reclaimed_kb / 1024UL;

        /* Write atomic telemetry file via raw POSIX open/write (avoids musl stdio TIOCGWINSZ ioctl AVC) */
        char st_buf[1280];
        int st_len = snprintf(st_buf, sizeof(st_buf),
                "VERSION=1.4.3\n"
                "MODE=%s\n"
                "PROFILE=%s\n"
                "MAX_BG_APPS=%d\n"
                "OPEN_APPS=%d\n"
                "CLOSED_APPS=%lu\n"
                "CPU_PCT=%d\n"
                "TEMP_C=%d\n"
                "MEM_AVAIL_MB=%lu\n"
                "MEM_TOTAL_MB=%lu\n"
                "SWAP_FREE_MB=%lu\n"
                "PSI_CPU=%.2f\n"
                "PSI_MEM=%.2f\n"
                "PSI_IO=%.2f\n"
                "GPU_CUR_MHZ=%lu\n"
                "GPU_RP0_MHZ=%lu\n"
                "BG_QUOTA_PCT=%d\n"
                "FROZEN_APPS=%d\n"
                "RESTRICTED_APPS=%d\n"
                "RECLAIMED_MB=%lu\n"
                "FG_APP=%s\n"
                "VIDEO_ACTIVE=%d\n"
                "AUDIO_PCM_RUNNING=%d\n"
                "USB_HID_GUARDED=%d\n"
                "BT_HCI_PRESENT=%d\n"
                "PROCESS_MADVISE=%d\n",
                mode_name(g_mode), profile_name(g_profile),
                g_max_bg_apps, open_cnt, g_total_closed_apps,
                cpu_pct, temp_c, mem_avail, mem_total, swap_free,
                psi_cpu, psi_mem, psi_io,
                gpu_cur_mhz, g_hw.gpu_rp0_mhz, bg_quota_pct,
                frozen_apps, restricted_cnt, reclaimed_mb,
                fg_pkg[0] ? fg_pkg : "none",
                video_hold ? 1 : 0, audio_running,
                g_usb_hid_guarded, (g_last_bt_hci > 0) ? 1 : 0,
                g_hw.has_process_madvise);
        if (st_len > 0) {
            int sfd = open(STATUS_TMP, O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (sfd >= 0) {
                size_t to_w = ((size_t)st_len < sizeof(st_buf)) ? (size_t)st_len : (sizeof(st_buf) - 1);
                (void)write(sfd, st_buf, to_w);
                close(sfd);
                chmod(STATUS_TMP, 0644);
                (void)rename(STATUS_TMP, STATUS_FILE);
            }
        }

        /* Export live open user apps & max-BG limit every 2s (or immediately on config/trim change) */
        if ((tick % 2) == 0 || force_trim || mode_changed) {
            char lim_buf[16], cnt_buf[16];
            snprintf(lim_buf, sizeof(lim_buf), "%d", g_max_bg_apps);
            snprintf(cnt_buf, sizeof(cnt_buf), "%d", open_cnt);
            set_prop_if_changed("vendor.q190.resmgr.bg_limit", lim_buf, g_last_prop_bg_limit, sizeof(g_last_prop_bg_limit));
            set_prop_if_changed("vendor.q190.resmgr.app_cnt", cnt_buf, g_last_prop_app_cnt, sizeof(g_last_prop_app_cnt));
            for (int i = 0; i < 6; i++) {
                char key[40], val[92];
                snprintf(key, sizeof(key), "vendor.q190.resmgr.app%d", i);
                if (i < open_cnt) {
                    const char *st = open_apps[i].is_fg ? "FG"
                                   : open_apps[i].is_frozen ? "FRZ"
                                   : open_apps[i].is_restricted ? "RST" : "BG";
                    unsigned long mb = (open_apps[i].total_rss_kb + 512UL) / 1024UL;
                    snprintf(val, sizeof(val), "%.70s|%lu|%s", open_apps[i].pkg, mb, st);
                } else {
                    val[0] = '\0';
                }
                set_prop_if_changed(key, val, g_last_prop_apps[i], sizeof(g_last_prop_apps[i]));
            }
        }

        /* Export compact ASCII telemetry properties strictly <= 91 bytes (Android PROP_VALUE_MAX = 92!) */
        if ((tick % 5) == 0 || force_trim || mode_changed) {
            char stats_buf[92], cpu_buf[16], temp_buf[16];
            snprintf(cpu_buf, sizeof(cpu_buf), "%d", cpu_pct);
            snprintf(temp_buf, sizeof(temp_buf), "%d", temp_c);
            if (temp_c > 0 && gpu_cur_mhz > 0) {
                snprintf(stats_buf, sizeof(stats_buf),
                         "%s | CPU %d%% | GPU %luM | %dC | MaxBG %d | Frz %d",
                         mode_name(g_mode), cpu_pct, gpu_cur_mhz, temp_c, g_max_bg_apps, frozen_apps);
            } else if (temp_c > 0) {
                snprintf(stats_buf, sizeof(stats_buf),
                         "%s | CPU %d%% | %dC | MaxBG %d | Frz %d | -%luMB",
                         mode_name(g_mode), cpu_pct, temp_c, g_max_bg_apps, frozen_apps, reclaimed_mb);
            } else {
                snprintf(stats_buf, sizeof(stats_buf),
                         "%s | CPU %d%% | MaxBG %d | Frz %d | BG %d%% | -%luMB",
                         mode_name(g_mode), cpu_pct, g_max_bg_apps, frozen_apps, bg_quota_pct, reclaimed_mb);
            }
            set_prop_if_changed("vendor.q190.resmgr.mode", mode_name(g_mode), g_last_prop_mode, sizeof(g_last_prop_mode));
            set_prop_if_changed("vendor.q190.resmgr.profile", profile_name(g_profile), g_last_prop_profile, sizeof(g_last_prop_profile));
            set_prop_if_changed("vendor.q190.resmgr.cpu_pct", cpu_buf, g_last_prop_cpu, sizeof(g_last_prop_cpu));
            if (temp_c > 0) {
                set_prop_if_changed("vendor.q190.resmgr.temp_c", temp_buf, g_last_prop_temp, sizeof(g_last_prop_temp));
            }
            set_prop_if_changed("vendor.q190.resmgr.stats", stats_buf, g_last_prop_stats, sizeof(g_last_prop_stats));
        }

        if (oneshot) break;
        tick++;
        sleep(1);
    }

    return 0;
}
