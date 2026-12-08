/*
 * Q190 TV OS v1.3 - Clean Opt-In AOSP userdebug /system/xbin/su (SELinux Enforcing)
 * Target: x86_64-v2 (Lenovo IdeaCentre Q190 Sandy/Ivy Bridge, ZERO AVX/AVX2)
 * Installed as: /system/xbin/su (0:2000, mode 4750, u:object_r:su_exec:s0)
 *
 * Security model:
 *  - Mode 4750 (root:shell) + SELinux plat_sepolicy.cil typetransition shell su_exec -> su
 *  - Untrusted apps CANNOT execute su_exec (preserves AOSP neverallow & full app sandboxing)
 *  - Authorized for uid 0 (root) always, and uid 2000 (adb shell) when Rooted Debugging
 *    is enabled (/data/adbroot/enabled == "1" OR persist.sys.root_access >= 2).
 *  - Zero popen() (uses direct pipe+fork+execve with clean env), full clearenv() before exec.
 */

#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <limits.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static int read_getprop_root_access(void) {
    int pfd[2];
    if (pipe(pfd) != 0) return 0;

    pid_t pid = fork();
    if (pid < 0) {
        close(pfd[0]);
        close(pfd[1]);
        return 0;
    }
    if (pid == 0) {
        close(pfd[0]);
        if (dup2(pfd[1], STDOUT_FILENO) < 0) _exit(127);
        close(pfd[1]);
        int dn = open("/dev/null", O_RDWR);
        if (dn >= 0) {
            dup2(dn, STDIN_FILENO);
            dup2(dn, STDERR_FILENO);
            if (dn > 2) close(dn);
        }
        char *const argv[] = { (char *)"getprop", (char *)"persist.sys.root_access", NULL };
        char *const envp[] = { (char *)"PATH=/system/bin", NULL };
        execve("/system/bin/getprop", argv, envp);
        _exit(127);
    }

    close(pfd[1]);
    char pbuf[32];
    ssize_t n = read(pfd[0], pbuf, sizeof(pbuf) - 1);
    close(pfd[0]);
    int st = 0;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    if (n > 0) {
        pbuf[n] = '\0';
        int v = atoi(pbuf);
        if (v >= 2) return 1;
    }
    return 0;
}

static int is_adbroot_enabled(void) {
    int fd = open("/data/adbroot/enabled", O_RDONLY);
    if (fd >= 0) {
        char buf[16];
        ssize_t n = read(fd, buf, sizeof(buf) - 1);
        close(fd);
        if (n > 0) {
            buf[n] = '\0';
            if (buf[0] == '1') return 1;
        }
    }
    return read_getprop_root_access();
}

static int parse_uid_gid(const char *s, uid_t *uid_out, gid_t *gid_out) {
    if (!s || !s[0]) return 0;
    if (strcmp(s, "root") == 0) {
        *uid_out = 0;
        *gid_out = 0;
        return 1;
    }
    if (!isdigit((unsigned char)s[0])) return 0;
    errno = 0;
    char *end = NULL;
    unsigned long u = strtoul(s, &end, 10);
    if (errno != 0 || end == s || u > UINT_MAX) return 0;
    if (*end == '\0') {
        *uid_out = (uid_t)u;
        *gid_out = (gid_t)u;
        return 1;
    }
    if (*end == ':' && isdigit((unsigned char)end[1])) {
        char *end2 = NULL;
        errno = 0;
        unsigned long g = strtoul(end + 1, &end2, 10);
        if (errno == 0 && end2 != end + 1 && *end2 == '\0' && g <= UINT_MAX) {
            *uid_out = (uid_t)u;
            *gid_out = (gid_t)g;
            return 1;
        }
    }
    return 0;
}

static void sanitize_env(uid_t target_uid, int keep_reexec_guard) {
    char safe_term[40] = "xterm";
    const char *orig_term = getenv("TERM");
    if (orig_term && orig_term[0] && strlen(orig_term) < sizeof(safe_term)) {
        int ok = 1;
        for (const char *p = orig_term; *p; p++) {
            if (!isalnum((unsigned char)*p) && *p != '-' && *p != '_' && *p != '.') {
                ok = 0;
                break;
            }
        }
        if (ok) snprintf(safe_term, sizeof(safe_term), "%s", orig_term);
    }

    clearenv();
    setenv("PATH", "/product/bin:/apex/com.android.runtime/bin:/apex/com.android.art/bin:/system_ext/bin:/system/bin:/system/xbin:/odm/bin:/vendor/bin:/vendor/xbin", 1);
    setenv("HOME", target_uid == 0 ? "/" : "/data/local/tmp", 1);
    setenv("USER", target_uid == 0 ? "root" : "shell", 1);
    setenv("TERM", safe_term, 1);
    /* Preserve mandatory Android 14 APEX/ICU/ART roots so sqlite3/cmd/pm/am never SIGABRT under su! */
    setenv("ANDROID_ROOT", "/system", 1);
    setenv("ANDROID_DATA", "/data", 1);
    setenv("ANDROID_STORAGE", "/storage", 1);
    setenv("EXTERNAL_STORAGE", "/sdcard", 1);
    setenv("ANDROID_ART_ROOT", "/apex/com.android.art", 1);
    setenv("ANDROID_I18N_ROOT", "/apex/com.android.i18n", 1);
    setenv("ANDROID_TZDATA_ROOT", "/apex/com.android.tzdata", 1);
    setenv("ANDROID_RUNTIME_ROOT", "/apex/com.android.runtime", 1);
    if (keep_reexec_guard) {
        setenv("Q190_SU_REEXEC", "1", 1);
    }
}

int main(int argc, char **argv) {
    if (argc >= 2 && (strcmp(argv[1], "-v") == 0 || strcmp(argv[1], "--version") == 0)) {
        printf("13:Q190-TV-OS-v1.3-SU\n");
        return 0;
    }

    int had_reexec = (getenv("Q190_SU_REEXEC") != NULL);

    uid_t caller_uid = getuid();
    if (caller_uid != 0) {
        if (caller_uid != 2000) {
            fprintf(stderr, "su: Zugriff verweigert (uid=%u). Nur root/shell berechtigt.\n", (unsigned)caller_uid);
            return 1;
        }
        if (!is_adbroot_enabled()) {
            fprintf(stderr, "su: Root-Zugriff ist deaktiviert.\n");
            fprintf(stderr, "    Aktivieren unter Einstellungen -> Entwickleroptionen -> Root-Debugging\n");
            fprintf(stderr, "    oder per 'adb root' / 'q190-root-ctl enable --confirm'.\n");
            return 1;
        }
    }

    uid_t target_uid = 0;
    gid_t target_gid = 0;
    int argi = 1;

    /* Skip optional '-' login shell marker */
    if (argi < argc && strcmp(argv[argi], "-") == 0) argi++;

    /* Optional strictly validated numeric uid[:gid] or 'root' */
    if (argi < argc && argv[argi][0] != '-') {
        if (parse_uid_gid(argv[argi], &target_uid, &target_gid)) {
            argi++;
        }
    }

    /* Validate bare -c early before privilege changes */
    if (argi < argc && strcmp(argv[argi], "-c") == 0 && argi + 1 >= argc) {
        fprintf(stderr, "su: Option -c erfordert einen Befehl.\n");
        return 1;
    }

    if (setgroups(0, NULL) != 0 && errno != EPERM) { /* best-effort */ }
    if (setresgid(target_gid, target_gid, target_gid) != 0) {
        perror("su: setresgid");
        return 1;
    }
    if (setresuid(target_uid, target_uid, target_uid) != 0) {
        perror("su: setresuid");
        return 1;
    }

    sanitize_env(target_uid, had_reexec);

    const char *sh = "/system/bin/sh";
    if (argi >= argc) {
        char *sh_argv[] = { (char *)"sh", NULL };
        execv(sh, sh_argv);
        perror("su: execv /system/bin/sh");
        return 127;
    }

    if (strcmp(argv[argi], "-c") == 0) {
        if (argi + 2 == argc) {
            char *sh_argv[] = { (char *)"sh", (char *)"-c", argv[argi + 1], NULL };
            execv(sh, sh_argv);
        } else {
            size_t total = 0;
            for (int i = argi + 1; i < argc; i++) total += strlen(argv[i]) + 1;
            char *joined = malloc(total + 1);
            if (!joined) return 1;
            joined[0] = '\0';
            for (int i = argi + 1; i < argc; i++) {
                if (i > argi + 1) strcat(joined, " ");
                strcat(joined, argv[i]);
            }
            char *sh_argv[] = { (char *)"sh", (char *)"-c", joined, NULL };
            execv(sh, sh_argv);
            free(joined);
        }
        perror("su: execv /system/bin/sh -c");
        return 127;
    }

    /* Direct command execution (zero shell interpretation): su 0 /system/bin/cmd arg1 arg2 */
    execvp(argv[argi], &argv[argi]);
    perror("su: execvp");
    return 127;
}
