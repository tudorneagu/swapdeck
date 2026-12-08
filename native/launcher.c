/*
 * Swapdeck in-bundle launcher shim.
 * Adapted from TrackMyUsage (Apache-2.0), native/launcher/launcher.c — see NOTICE.
 *
 * Claude Desktop hardcodes app.setName("Claude"), so a copied bundle would open the main
 * account's data. This shim is installed as the copy's CFBundleExecutable and re-execs the
 * real Electron binary (a sibling in the same Contents/MacOS) with --user-data-dir added.
 *
 * Exec'ing a sibling (not another app's binary) keeps the enclosing bundle, so macOS keeps
 * seeing this copy's own CFBundleIdentifier: its own Dock tile, notifications and links.
 *
 * Compile with -DREAL_BINARY="..." -DUSER_DATA_DIR="..." and optionally
 * -DCODE_CONFIG_DIR="..." (sets CLAUDE_CONFIG_DIR for Claude Code sessions started here).
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <limits.h>
#include <mach-o/dyld.h>

#ifndef REAL_BINARY
#error "REAL_BINARY must be defined"
#endif
#ifndef USER_DATA_DIR
#error "USER_DATA_DIR must be defined"
#endif
#ifndef CODE_CONFIG_DIR
#define CODE_CONFIG_DIR ""
#endif

#define FLAG "--user-data-dir="

int main(int argc, char *argv[]) {
    char self[PATH_MAX];
    uint32_t size = sizeof(self);
    if (_NSGetExecutablePath(self, &size) != 0) {
        fprintf(stderr, "swapdeck: executable path too long\n");
        return 127;
    }
    char *slash = strrchr(self, '/');
    if (!slash) {
        fprintf(stderr, "swapdeck: unexpected executable path\n");
        return 127;
    }
    *slash = '\0';

    char real[PATH_MAX];
    if (snprintf(real, sizeof(real), "%s/%s", self, REAL_BINARY) >= (int)sizeof(real)) {
        fprintf(stderr, "swapdeck: target path too long\n");
        return 127;
    }

    if (CODE_CONFIG_DIR[0] != '\0') {
        setenv("CLAUDE_CONFIG_DIR", CODE_CONFIG_DIR, 1);
    }

    int already = 0;
    for (int i = 1; i < argc; i++) {
        if (strncmp(argv[i], FLAG, strlen(FLAG)) == 0) { already = 1; break; }
    }

    char **out = calloc((size_t)argc + 2, sizeof(char *));
    if (!out) { fprintf(stderr, "swapdeck: out of memory\n"); return 127; }

    int n = 0;
    out[n++] = real;
    if (!already) out[n++] = (char *)(FLAG USER_DATA_DIR);
    for (int i = 1; i < argc; i++) out[n++] = argv[i];
    out[n] = NULL;

    execv(real, out);
    perror("swapdeck: execv");
    return 127;
}
