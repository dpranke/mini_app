// launcher.c — launch a command with STARTUP and BENCHMARK env vars set,
//              capture and echo its stdout, then print a final timestamp.
//
// Usage: ./launcher <command> [args...]
//
// Sets STARTUP=<unix-epoch-float> and BENCHMARK=quit in the child's
// environment, then echoes everything the child writes to stdout, and
// finally prints one timestamp line of its own.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
#include <sys/wait.h>
#include <errno.h>

extern char **environ;

static void iso8601(struct timespec ts, char *buf, size_t len) {
    struct tm u;
    gmtime_r(&ts.tv_sec, &u);
    char date[32];
    strftime(date, sizeof date, "%Y-%m-%dT%H:%M:%S", &u);
    snprintf(buf, len, "%s.%03ldZ", date, ts.tv_nsec / 1000000L);
}

int main(int argc, char *argv[]) {
    if (argc < 2) {
        fprintf(stderr, "Usage: %s <command> [args...]\n", argv[0]);
        return 1;
    }

    // ── Record launch time; this becomes the STARTUP value ───────────────────
    struct timespec launchTs;
    clock_gettime(CLOCK_REALTIME, &launchTs);
    double launchSec = (double)launchTs.tv_sec + (double)launchTs.tv_nsec * 1e-9;

    char launchIso[64];
    iso8601(launchTs, launchIso, sizeof launchIso);
    printf("Launcher start: %s\n", launchIso);
    fflush(stdout);

    // ── Build child environment ───────────────────────────────────────────────
    // Inherit all current vars, but override/add STARTUP and BENCHMARK.
    char startupVar[80];
    snprintf(startupVar, sizeof startupVar, "STARTUP=%.9f", launchSec);

    int envCount = 0;
    while (environ[envCount]) envCount++;

    char **childEnv = malloc(sizeof(char *) * (size_t)(envCount + 3));
    if (!childEnv) { perror("malloc"); return 1; }

    int j = 0;
    for (int i = 0; i < envCount; i++) {
        if (strncmp(environ[i], "STARTUP=",   8) != 0 &&
            strncmp(environ[i], "BENCHMARK=", 10) != 0) {
            childEnv[j++] = environ[i];
        }
    }
    childEnv[j++] = startupVar;
    childEnv[j++] = "BENCHMARK=quit";
    childEnv[j]   = NULL;

    // ── Create pipe to capture child's stdout ─────────────────────────────────
    int pfd[2];
    if (pipe(pfd) != 0) { perror("pipe"); free(childEnv); return 1; }

    // ── Fork ──────────────────────────────────────────────────────────────────
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); free(childEnv); return 1; }

    if (pid == 0) {
        // Child: wire stdout → pipe write-end, then exec.
        close(pfd[0]);
        if (dup2(pfd[1], STDOUT_FILENO) < 0) { perror("dup2"); _exit(1); }
        close(pfd[1]);
        // Replace environ so execvp picks up our modified environment,
        // while still searching PATH for the command.
        environ = childEnv;
        execvp(argv[1], argv + 1);
        // execvp only returns on error.
        perror(argv[1]);
        _exit(127);
    }

    // ── Parent: drain child's stdout and echo it ──────────────────────────────
    close(pfd[1]);
    free(childEnv);  // child has its own copy after fork; safe to free here

    char buf[4096];
    ssize_t n;
    while ((n = read(pfd[0], buf, sizeof buf)) > 0) {
        fwrite(buf, 1, (size_t)n, stdout);
        fflush(stdout);
    }
    close(pfd[0]);

    // Wait for the child to finish.
    int status = 0;
    if (waitpid(pid, &status, 0) < 0) perror("waitpid");

    // ── Launcher's own final timestamp ────────────────────────────────────────
    struct timespec doneTs;
    clock_gettime(CLOCK_REALTIME, &doneTs);
    char doneIso[64];
    iso8601(doneTs, doneIso, sizeof doneIso);
    printf("Launcher done:  %s\n", doneIso);
    fflush(stdout);

    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
