/*
 * Q190 TV OS v1.1 - Native x86_64-v2 CPUID Hardware Profiler & System Optimizer
 * Target: Lenovo IdeaCentre Q190 (Sandy Bridge / Ivy Bridge, 8 GB DDR3, NO AVX2)
 * Compiled with: gcc -static -O3 -flto -march=x86-64-v2 -mtune=ivybridge
 *
 * Uses runtime CPUID (never executes AVX/AVX2 instructions) for sub-5ms profiling:
 *   --probe        : print CPUID, microcode, GPU PCI, NIC/Wi-Fi, Storage, RAM facts
 *   --tune-early   : fast early boot tuning (cpufreq, IRQ affinity, USB wakeup, storage)
 *   --tune-cpusets : deterministic Q190 cpuset setup (prevents UI/SurfaceFlinger starvation)
 *   --report <out> : write /data/misc/q190/hw-profile.txt
 */

#define _GNU_SOURCE
#include <cpuid.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysinfo.h>
#include <unistd.h>

typedef struct {
    char brand[64];
    char profile[48];
    char microcode[32];
    unsigned family, model, stepping;
    int threads;
    int sse42, popcnt, aes, avx1, avx2, rdrand;
    int gpu_gen;
    char gpu_pci[24];
    char gpu_model[80];
    char vaapi_driver[64];
    char eth_chip[48];
    char wifi_chip[64];
    char storage_type[16];
    char storage_sched[24];
    unsigned long ram_mb;
} Q190HwInfo;

static int read_file_str(const char *path, char *buf, size_t len) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;
    ssize_t n = read(fd, buf, len - 1);
    close(fd);
    if (n <= 0) { buf[0] = 0; return -1; }
    buf[n] = 0;
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r' || buf[n - 1] == ' '))
        buf[--n] = 0;
    return 0;
}

static int write_file_str(const char *path, const char *val) {
    int fd = open(path, O_WRONLY);
    if (fd < 0) return -1;
    ssize_t r = write(fd, val, strlen(val));
    close(fd);
    return (r < 0) ? -1 : 0;
}

static void detect_cpuid(Q190HwInfo *hw) {
    unsigned eax = 0, ebx = 0, ecx = 0, edx = 0;
    if (__get_cpuid(1, &eax, &ebx, &ecx, &edx)) {
        hw->stepping = eax & 0xF;
        unsigned base_model = (eax >> 4) & 0xF;
        unsigned base_fam = (eax >> 8) & 0xF;
        unsigned ext_model = (eax >> 16) & 0xF;
        unsigned ext_fam = (eax >> 20) & 0xFF;
        hw->family = (base_fam == 0xF) ? (base_fam + ext_fam) : base_fam;
        hw->model = (base_fam == 6 || base_fam == 0xF) ? ((ext_model << 4) | base_model) : base_model;
        hw->sse42  = (ecx & (1u << 20)) ? 1 : 0;
        hw->popcnt = (ecx & (1u << 23)) ? 1 : 0;
        hw->aes    = (ecx & (1u << 25)) ? 1 : 0;
        hw->avx1   = (ecx & (1u << 28)) ? 1 : 0;
        hw->rdrand = (ecx & (1u << 30)) ? 1 : 0;
    }
    unsigned max_leaf = __get_cpuid_max(0, NULL);
    if (max_leaf >= 7) {
        __cpuid_count(7, 0, eax, ebx, ecx, edx);
        hw->avx2 = (ebx & (1u << 5)) ? 1 : 0;
    }
    unsigned max_ext = __get_cpuid_max(0x80000000u, NULL);
    if (max_ext >= 0x80000004u) {
        uint32_t regs[12];
        for (unsigned i = 0; i < 3; i++) {
            __cpuid(0x80000002u + i, regs[i*4+0], regs[i*4+1], regs[i*4+2], regs[i*4+3]);
        }
        memcpy(hw->brand, regs, 48);
        hw->brand[48] = 0;
        char *p = hw->brand;
        while (*p == ' ') p++;
        if (p != hw->brand) memmove(hw->brand, p, strlen(p) + 1);
    } else {
        snprintf(hw->brand, sizeof(hw->brand), "Unknown x86_64");
    }

    long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
    hw->threads = (ncpu > 0) ? (int)ncpu : 2;

    /* Read microcode version from /proc/cpuinfo */
    snprintf(hw->microcode, sizeof(hw->microcode), "unknown");
    FILE *fp = fopen("/proc/cpuinfo", "r");
    if (fp) {
        char line[256];
        while (fgets(line, sizeof(line), fp)) {
            if (strncmp(line, "microcode", 9) == 0) {
                char *col = strchr(line, ':');
                if (col) {
                    col++;
                    while (*col == ' ' || *col == '\t') col++;
                    col[strcspn(col, "\r\n")] = 0;
                    snprintf(hw->microcode, sizeof(hw->microcode), "%s", col);
                    break;
                }
            }
        }
        fclose(fp);
    }

    /* Map exact Lenovo IdeaCentre Q190 CPU profile */
    if (strstr(hw->brand, "887"))          snprintf(hw->profile, sizeof(hw->profile), "Q190-SNB-Celeron887");
    else if (strstr(hw->brand, "2365M"))   snprintf(hw->profile, sizeof(hw->profile), "Q190-SNB-Corei3-2365M");
    else if (strstr(hw->brand, "1007U"))   snprintf(hw->profile, sizeof(hw->profile), "Q190-IVB-Celeron1007U");
    else if (strstr(hw->brand, "1017U"))   snprintf(hw->profile, sizeof(hw->profile), "Q190-IVB-Celeron1017U");
    else if (strstr(hw->brand, "2117U"))   snprintf(hw->profile, sizeof(hw->profile), "Q190-IVB-Pentium2117U");
    else if (strstr(hw->brand, "2127U"))   snprintf(hw->profile, sizeof(hw->profile), "Q190-IVB-Pentium2127U");
    else if (strstr(hw->brand, "3217U"))   snprintf(hw->profile, sizeof(hw->profile), "Q190-IVB-Corei3-3217U");
    else if (strstr(hw->brand, "QEMU") || strstr(hw->brand, "KVM") || strstr(hw->brand, "Xeon E3-12xx v2"))
                                           snprintf(hw->profile, sizeof(hw->profile), "Q190-QEMU-IvyBridge-Sim");
    else if (hw->family == 6 && hw->model == 0x2A)
                                           snprintf(hw->profile, sizeof(hw->profile), "Q190-SNB-Gen6-Adaptive");
    else if (hw->family == 6 && hw->model == 0x3A)
                                           snprintf(hw->profile, sizeof(hw->profile), "Q190-IVB-Gen7-Adaptive");
    else                                   snprintf(hw->profile, sizeof(hw->profile), "Q190-Adaptive-x86_64");

    struct sysinfo si;
    if (sysinfo(&si) == 0) {
        hw->ram_mb = (unsigned long)(((uint64_t)si.totalram * si.mem_unit) / (1024ULL * 1024ULL));
    }
}

static void detect_pci(Q190HwInfo *hw) {
    snprintf(hw->gpu_model, sizeof(hw->gpu_model), "Generic Graphics");
    snprintf(hw->vaapi_driver, sizeof(hw->vaapi_driver), "software (FFmpeg/Codec2)");
    snprintf(hw->eth_chip, sizeof(hw->eth_chip), "none");
    snprintf(hw->wifi_chip, sizeof(hw->wifi_chip), "none");

    DIR *d = opendir("/sys/bus/pci/devices");
    if (!d) return;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.') continue;
        char p_cls[256], p_ven[256], p_dev[256], cls[32], ven[32], dev[32];
        snprintf(p_cls, sizeof(p_cls), "/sys/bus/pci/devices/%s/class", ent->d_name);
        snprintf(p_ven, sizeof(p_ven), "/sys/bus/pci/devices/%s/vendor", ent->d_name);
        snprintf(p_dev, sizeof(p_dev), "/sys/bus/pci/devices/%s/device", ent->d_name);
        if (read_file_str(p_cls, cls, sizeof(cls)) != 0 ||
            read_file_str(p_ven, ven, sizeof(ven)) != 0 ||
            read_file_str(p_dev, dev, sizeof(dev)) != 0)
            continue;

        unsigned long v = strtoul(ven, NULL, 16);
        unsigned long id = strtoul(dev, NULL, 16);

        if (strncmp(cls, "0x0300", 6) == 0) {
            snprintf(hw->gpu_pci, sizeof(hw->gpu_pci), "0x%04lx:0x%04lx", v, id);
            if (v == 0x8086) {
                switch (id) {
                    case 0x0102: case 0x0106: case 0x010a:
                    case 0x0112: case 0x0116: case 0x0122: case 0x0126:
                        hw->gpu_gen = 6;
                        snprintf(hw->gpu_model, sizeof(hw->gpu_model),
                                 "Intel HD Graphics 2000/3000 (Sandy Bridge Gen6, 0x%04lx)", id);
                        snprintf(hw->vaapi_driver, sizeof(hw->vaapi_driver),
                                 "crocus/i965 VA-API (H.264/MPEG2/VC1)");
                        break;
                    case 0x0152: case 0x0156: case 0x015a:
                    case 0x0162: case 0x0166: case 0x016a:
                        hw->gpu_gen = 7;
                        snprintf(hw->gpu_model, sizeof(hw->gpu_model),
                                 "Intel HD Graphics 2500/4000 (Ivy Bridge Gen7, 0x%04lx)", id);
                        snprintf(hw->vaapi_driver, sizeof(hw->vaapi_driver),
                                 "crocus/i965 VA-API (H.264/MPEG2/VC1)");
                        break;
                    default:
                        hw->gpu_gen = 9;
                        snprintf(hw->gpu_model, sizeof(hw->gpu_model),
                                 "Intel Integrated Graphics (0x%04lx)", id);
                        snprintf(hw->vaapi_driver, sizeof(hw->vaapi_driver), "iHD");
                        break;
                }
            } else if (v == 0x1af4 || v == 0x1234 || v == 0x1b36) {
                hw->gpu_gen = 0;
                snprintf(hw->gpu_model, sizeof(hw->gpu_model),
                         "QEMU Virtual Display (0x%04lx:0x%04lx)", v, id);
            }
        } else if (v == 0x10ec && id == 0x8168) {
            snprintf(hw->eth_chip, sizeof(hw->eth_chip), "Realtek RTL8111F GbE");
        } else if (v == 0x8086 && (id == 0x100e || id == 0x10d3)) {
            snprintf(hw->eth_chip, sizeof(hw->eth_chip), "Intel e1000 Ethernet");
        } else if (v == 0x14e4 && id == 0x4727) {
            snprintf(hw->wifi_chip, sizeof(hw->wifi_chip), "Broadcom BCM4313 (14e4:4727)");
        } else if (v == 0x10ec && id == 0x8179) {
            snprintf(hw->wifi_chip, sizeof(hw->wifi_chip), "Realtek RTL8188EE (10ec:8179)");
        } else if (v == 0x10ec && id == 0x8176) {
            snprintf(hw->wifi_chip, sizeof(hw->wifi_chip), "Realtek RTL8188CE (10ec:8176)");
        } else if (v == 0x168c && (id == 0x0032 || id == 0x002b)) {
            snprintf(hw->wifi_chip, sizeof(hw->wifi_chip), "Qualcomm Atheros AR9xxx (168c:%04lx)", id);
        } else if (v == 0x8086 && (id == 0x0887 || id == 0x0888 || id == 0x0892 || id == 0x08b1)) {
            snprintf(hw->wifi_chip, sizeof(hw->wifi_chip), "Intel Wireless (8086:%04lx)", id);
        }
    }
    closedir(d);
}

static void tune_irq_affinity(int threads) {
    if (threads < 2) return;
    FILE *fp = fopen("/proc/interrupts", "r");
    if (!fp) return;
    char line[512];
    int rr = 0;
    while (fgets(line, sizeof(line), fp)) {
        if (!strstr(line, "i915") && !strstr(line, "snd_hda") &&
            !strstr(line, "eth0") && !strstr(line, "r8169") &&
            !strstr(line, "rtl8188") && !strstr(line, "rtl_pci") &&
            !strstr(line, "ahci") && !strstr(line, "xhci") && !strstr(line, "ehci"))
            continue;
        char *p = line;
        while (*p == ' ') p++;
        char *colon = strchr(p, ':');
        if (!colon) continue;
        *colon = 0;
        int irq = atoi(p);
        if (irq <= 0) continue;
        int target_cpu = (rr++) % threads;
        char path[128], val[16];
        snprintf(path, sizeof(path), "/proc/irq/%d/smp_affinity_list", irq);
        snprintf(val, sizeof(val), "%d\n", target_cpu);
        (void)write_file_str(path, val);
    }
    fclose(fp);
}

static void tune_usb_acpi_wakeup(void) {
    FILE *fp = fopen("/proc/acpi/wakeup", "r");
    if (!fp) return;
    char line[256];
    const char *devs[] = {"XHC", "XHCI", "EHC1", "EHC2", "USB1", "USB2", "USB3"};
    while (fgets(line, sizeof(line), fp)) {
        for (size_t i = 0; i < sizeof(devs) / sizeof(devs[0]); i++) {
            size_t dl = strlen(devs[i]);
            if (strncmp(line, devs[i], dl) == 0 && (line[dl] == ' ' || line[dl] == '\t')) {
                if (strstr(line, "*disabled")) {
                    char msg[16];
                    snprintf(msg, sizeof(msg), "%s\n", devs[i]);
                    (void)write_file_str("/proc/acpi/wakeup", msg);
                }
            }
        }
    }
    fclose(fp);
}

static void parse_active_scheduler(const char *sch, char *out, size_t out_sz) {
    const char *lb = strchr(sch, '[');
    const char *rb = lb ? strchr(lb + 1, ']') : NULL;
    if (lb && rb && rb > lb + 1) {
        size_t n = (size_t)(rb - lb - 1);
        if (n >= out_sz) n = out_sz - 1;
        memcpy(out, lb + 1, n);
        out[n] = '\0';
    }
}

static void inspect_storage(Q190HwInfo *hw, int apply_tuning) {
    snprintf(hw->storage_type, sizeof(hw->storage_type), "Live/Optical");
    snprintf(hw->storage_sched, sizeof(hw->storage_sched), "default");

    DIR *d = opendir("/sys/block");
    if (!d) return;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        const char *n = ent->d_name;
        if (strncmp(n, "sd", 2) != 0 && strncmp(n, "vd", 2) != 0 && strncmp(n, "nvme", 4) != 0)
            continue;
        char p_rot[160], p_rem[160], p_sch[160], p_ra[160], p_rnd[160], p_nr[160], rot[16], rem[16], sch[128];
        snprintf(p_rot, sizeof(p_rot), "/sys/block/%s/queue/rotational", n);
        snprintf(p_rem, sizeof(p_rem), "/sys/block/%s/removable", n);
        snprintf(p_sch, sizeof(p_sch), "/sys/block/%s/queue/scheduler", n);
        snprintf(p_ra,  sizeof(p_ra),  "/sys/block/%s/queue/read_ahead_kb", n);
        snprintf(p_rnd, sizeof(p_rnd), "/sys/block/%s/queue/add_random", n);
        snprintf(p_nr,  sizeof(p_nr),  "/sys/block/%s/queue/nr_requests", n);
        if (read_file_str(p_rot, rot, sizeof(rot)) != 0) continue;
        /* Skip removable USB flash drives so they never overwrite internal SSD/HDD profile */
        if (read_file_str(p_rem, rem, sizeof(rem)) == 0 && rem[0] == '1') continue;

        int is_ssd = (rot[0] == '0');
        snprintf(hw->storage_type, sizeof(hw->storage_type), "%s", is_ssd ? "SSD" : "HDD");
        if (read_file_str(p_sch, sch, sizeof(sch)) == 0) {
            parse_active_scheduler(sch, hw->storage_sched, sizeof(hw->storage_sched));
            if (apply_tuning) {
                const char *pick = NULL;
                if (is_ssd) {
                    if (strstr(sch, "none")) pick = "none";
                    else if (strstr(sch, "mq-deadline")) pick = "mq-deadline";
                } else {
                    if (strstr(sch, "bfq")) pick = "bfq";
                    else if (strstr(sch, "mq-deadline")) pick = "mq-deadline";
                }
                if (pick && write_file_str(p_sch, pick) == 0) {
                    snprintf(hw->storage_sched, sizeof(hw->storage_sched), "%s", pick);
                }
            }
        }
        if (apply_tuning) {
            (void)write_file_str(p_ra, is_ssd ? "128" : "512");
            if (is_ssd) (void)write_file_str(p_rnd, "0");
            (void)write_file_str(p_nr, is_ssd ? "64" : "128");
        }
    }
    closedir(d);
}

static void tune_cpusets(int threads) {
    struct stat st;
    if (stat("/dev/cpuset/cpus", &st) != 0) return;

    char all_cpus[32], bg_cpus[32], rest_cpus[32], mems[32];
    if (read_file_str("/dev/cpuset/mems", mems, sizeof(mems)) != 0) snprintf(mems, sizeof(mems), "0");
    int last = (threads > 1) ? (threads - 1) : 0;
    snprintf(all_cpus, sizeof(all_cpus), "0-%d", last);
    if (threads >= 4) {
        snprintf(bg_cpus, sizeof(bg_cpus), "1-%d", last);
        snprintf(rest_cpus, sizeof(rest_cpus), "%d", last);
    } else if (threads == 2) {
        /* 2-core Lenovo Q190 Celeron/Pentium: isolate background noise off Core 0 */
        snprintf(bg_cpus, sizeof(bg_cpus), "1");
        snprintf(rest_cpus, sizeof(rest_cpus), "1");
    } else {
        snprintf(bg_cpus, sizeof(bg_cpus), "0");
        snprintf(rest_cpus, sizeof(rest_cpus), "0");
    }

    const struct { const char *dir; const char *cpus; } sets[] = {
        {"/dev/cpuset/top-app",           all_cpus},
        {"/dev/cpuset/foreground",        all_cpus},
        {"/dev/cpuset/background",        bg_cpus},
        {"/dev/cpuset/system-background", bg_cpus},
        {"/dev/cpuset/restricted",        rest_cpus},
        {"/dev/cpuset/camera-daemon",     all_cpus},
    };
    for (size_t i = 0; i < sizeof(sets) / sizeof(sets[0]); i++) {
        mkdir(sets[i].dir, 0775);
        char p_c[128], p_m[128];
        snprintf(p_c, sizeof(p_c), "%s/cpus", sets[i].dir);
        snprintf(p_m, sizeof(p_m), "%s/mems", sets[i].dir);
        (void)write_file_str(p_c, sets[i].cpus);
        (void)write_file_str(p_m, mems);
    }
}

static void write_all_fd(int fd, const char *s, size_t len) {
    while (len > 0) {
        ssize_t n = write(fd, s, len);
        if (n <= 0) break;
        s += n;
        len -= (size_t)n;
    }
}

static void print_probe(const Q190HwInfo *hw) {
    /* Raw POSIX write(1, ...) avoids musl stdio TIOCGWINSZ ioctl(0x5413) AVC under SELinux Enforcing */
    char buf[1536];
    int len = snprintf(buf, sizeof(buf),
        "CPU_MODEL=%s\n"
        "CPU_PROFILE=%s\n"
        "CPU_FAMILY=0x%x\n"
        "CPU_MODEL_HEX=0x%x\n"
        "CPU_STEPPING=%u\n"
        "CPU_THREADS=%d\n"
        "CPU_MICROCODE=%s\n"
        "CPU_ISA=sse4.2=%s,popcnt=%s,aes=%s,avx=%s,avx2=%s,rdrand=%s\n"
        "GPU_GEN=%d\n"
        "GPU_PCI=%s\n"
        "GPU_MODEL=%s\n"
        "VAAPI_DRIVER=%s\n"
        "ETH_CHIP=%s\n"
        "WIFI_CHIP=%s\n"
        "STORAGE_TYPE=%s\n"
        "STORAGE_SCHED=%s\n"
        "RAM_MB=%lu\n",
        hw->brand, hw->profile, hw->family, hw->model, hw->stepping, hw->threads, hw->microcode,
        hw->sse42 ? "yes" : "no", hw->popcnt ? "yes" : "no",
        hw->aes ? "yes" : "no", hw->avx1 ? "yes" : "no",
        hw->avx2 ? "yes" : "no", hw->rdrand ? "yes" : "no",
        hw->gpu_gen, hw->gpu_pci, hw->gpu_model, hw->vaapi_driver,
        hw->eth_chip, hw->wifi_chip, hw->storage_type, hw->storage_sched, hw->ram_mb);
    if (len > 0) {
        size_t n = ((size_t)len < sizeof(buf)) ? (size_t)len : (sizeof(buf) - 1);
        write_all_fd(STDOUT_FILENO, buf, n);
    }
}

int main(int argc, char **argv) {
    /* Fast direct bind-mount/umount helper in u:r:init:s0 (avoids init->toolbox domain transition under SELinux Enforcing) */
    if (argc >= 4 && strcmp(argv[1], "--bind-mount") == 0) {
        return (mount(argv[2], argv[3], NULL, MS_BIND, NULL) == 0) ? 0 : 1;
    }
    if (argc >= 3 && strcmp(argv[1], "--umount") == 0) {
        return (umount2(argv[2], MNT_DETACH) == 0) ? 0 : 1;
    }

    Q190HwInfo hw;
    memset(&hw, 0, sizeof(hw));
    detect_cpuid(&hw);
    detect_pci(&hw);

    const char *mode = (argc >= 2) ? argv[1] : "--probe";
    if (strcmp(mode, "--tune-early") == 0) {
        tune_irq_affinity(hw.threads);
        tune_usb_acpi_wakeup();
        inspect_storage(&hw, 1);
        tune_cpusets(hw.threads);
        print_probe(&hw);
        return 0;
    } else if (strcmp(mode, "--tune-irqs") == 0) {
        tune_irq_affinity(hw.threads);
        return 0;
    } else if (strcmp(mode, "--tune-cpusets") == 0) {
        tune_cpusets(hw.threads);
        return 0;
    } else if (strcmp(mode, "--report") == 0 && argc >= 3) {
        inspect_storage(&hw, 0);
        char rbuf[1536];
        int rlen = snprintf(rbuf, sizeof(rbuf),
            "=== Q190 TV OS v1.3 Native Hardware Profile ===\n"
            "Profile:   %s\n"
            "CPU:       %s (%d threads, fam=0x%x mod=0x%x step=%u, ucode=%s)\n"
            "ISA:       sse4.2=%s popcnt=%s aes=%s avx=%s avx2=%s rdrand=%s\n"
            "GPU:       %s (Gen=%d, VA-API=%s)\n"
            "RAM:       %lu MB\n"
            "Storage:   %s (scheduler=%s)\n"
            "Ethernet:  %s\n"
            "Wi-Fi:     %s\n",
            hw.profile, hw.brand, hw.threads, hw.family, hw.model, hw.stepping, hw.microcode,
            hw.sse42?"yes":"no", hw.popcnt?"yes":"no", hw.aes?"yes":"no",
            hw.avx1?"yes":"no", hw.avx2?"yes":"no", hw.rdrand?"yes":"no",
            hw.gpu_model, hw.gpu_gen, hw.vaapi_driver, hw.ram_mb,
            hw.storage_type, hw.storage_sched, hw.eth_chip, hw.wifi_chip);
        if (rlen > 0) {
            int fd = open(argv[2], O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (fd >= 0) {
                size_t n = ((size_t)rlen < sizeof(rbuf)) ? (size_t)rlen : (sizeof(rbuf) - 1);
                write_all_fd(fd, rbuf, n);
                close(fd);
                chmod(argv[2], 0644);
            }
        }
        return 0;
    } else {
        inspect_storage(&hw, 0);
        print_probe(&hw);
        return 0;
    }
}
