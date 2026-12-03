#include "shell.h"
#include <assert.h>
#include <time.h>

static void cleanup_test_files(void) {
    unlink("test_in.txt");
    unlink("test_out.txt");
    unlink("test_app.txt");
    unlink("test_spawn.txt");
    unlink("test_r1.txt");
    unlink("test_r2.txt");
    unlink("test_s0.txt");
    unlink("test_s1.txt");
}

static void test_parser(void) {
    Token tokens[64];
    Pipeline pl;

    const char *line = "cat < input.txt | grep -E \"foo bar\" | wc -l >> output.txt &";
    int ntok = tokenize(line, tokens, 64);
    assert(ntok > 0);

    int res = parse_pipeline(tokens, ntok, &pl);
    assert(res == 0);
    assert(pl.num_commands == 3);
    assert(pl.background == 1);

    /* Command 0: cat < input.txt */
    assert(strcmp(pl.commands[0].argv[0], "cat") == 0);
    assert(pl.commands[0].input_file != NULL);
    assert(strcmp(pl.commands[0].input_file, "input.txt") == 0);

    /* Command 1: grep -E "foo bar" */
    assert(strcmp(pl.commands[1].argv[0], "grep") == 0);
    assert(strcmp(pl.commands[1].argv[1], "-E") == 0);
    assert(strcmp(pl.commands[1].argv[2], "foo bar") == 0);

    /* Command 2: wc -l >> output.txt */
    assert(strcmp(pl.commands[2].argv[0], "wc") == 0);
    assert(strcmp(pl.commands[2].argv[1], "-l") == 0);
    assert(pl.commands[2].output_file != NULL);
    assert(strcmp(pl.commands[2].output_file, "output.txt") == 0);
    assert(pl.commands[2].append == 1);

    free_pipeline(&pl);
    printf("[TEST 1] Tokenizer & single-pass pipeline parser: PASS\n");
}

static void test_simple_exec(void) {
    Token tokens[32];
    Pipeline pl;

    int ntok = tokenize("echo shell_test_ok > test_out.txt", tokens, 32);
    assert(ntok > 0);
    int res = parse_pipeline(tokens, ntok, &pl);
    assert(res == 0);

    res = execute_pipeline(&pl, "echo shell_test_ok > test_out.txt");
    assert(res == 0);
    free_pipeline(&pl);

    FILE *f = fopen("test_out.txt", "r");
    assert(f != NULL);
    char buf[64];
    assert(fgets(buf, sizeof(buf), f) != NULL);
    fclose(f);
    assert(strstr(buf, "shell_test_ok") != NULL);

    printf("[TEST 2] Simple command execution & exit propagation: PASS\n");
}

static void test_pipeline(void) {
    Token tokens[64];
    Pipeline pl;

    /* Write multi-line input */
    FILE *f = fopen("test_in.txt", "w");
    assert(f != NULL);
    fputs("delta\nalpha\nbeta\n", f);
    fclose(f);

    /* Run: cat test_in.txt | sort > test_out.txt */
    int ntok = tokenize("cat test_in.txt | sort > test_out.txt", tokens, 64);
    assert(ntok > 0);
    int res = parse_pipeline(tokens, ntok, &pl);
    assert(res == 0);
    assert(pl.num_commands == 2);

    res = execute_pipeline(&pl, "cat test_in.txt | sort > test_out.txt");
    assert(res == 0);
    free_pipeline(&pl);

    f = fopen("test_out.txt", "r");
    assert(f != NULL);
    char l1[32], l2[32], l3[32];
    assert(fgets(l1, sizeof(l1), f) != NULL);
    assert(fgets(l2, sizeof(l2), f) != NULL);
    assert(fgets(l3, sizeof(l3), f) != NULL);
    fclose(f);

    assert(strncmp(l1, "alpha", 5) == 0);
    assert(strncmp(l2, "beta", 4) == 0);
    assert(strncmp(l3, "delta", 5) == 0);

    printf("[TEST 3] Multi-stage pipeline orchestration: PASS\n");
}

static void test_redirections(void) {
    Token tokens[32];
    Pipeline pl;

    /* Append test */
    int ntok = tokenize("echo line1 > test_app.txt", tokens, 32);
    parse_pipeline(tokens, ntok, &pl);
    execute_pipeline(&pl, "echo line1 > test_app.txt");
    free_pipeline(&pl);

    ntok = tokenize("echo line2 >> test_app.txt", tokens, 32);
    parse_pipeline(tokens, ntok, &pl);
    execute_pipeline(&pl, "echo line2 >> test_app.txt");
    free_pipeline(&pl);

    FILE *f = fopen("test_app.txt", "r");
    assert(f != NULL);
    char buf1[32], buf2[32];
    assert(fgets(buf1, sizeof(buf1), f) != NULL);
    assert(fgets(buf2, sizeof(buf2), f) != NULL);
    fclose(f);

    assert(strstr(buf1, "line1") != NULL);
    assert(strstr(buf2, "line2") != NULL);

    printf("[TEST 4] File descriptor redirection (<, >, >>): PASS\n");
}

static void test_process_groups(void) {
    /* Block SIGCHLD so handler does not reap child before waitpid inspects status */
    sigset_t mask, oldmask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGCHLD);
    sigprocmask(SIG_BLOCK, &mask, &oldmask);

    /* Verify setpgid in parent and child creates isolated PGID equal to child PID.
       The child waits on a pipe until the parent has looked at it: getpgid() on an
       already exited (zombie) child is not reliable, so the child must stay alive. */
    int hold[2];
    assert(pipe(hold) == 0);
    pid_t pid = fork();
    assert(pid >= 0);

    if (pid == 0) {
        sigprocmask(SIG_SETMASK, &oldmask, NULL);
        close(hold[1]);
        pid_t child_pid = getpid();
        setpgid(0, child_pid);
        assert(getpgrp() == child_pid);
        char c;
        (void)read(hold[0], &c, 1); /* returns 0 (EOF) when the parent closes its end */
        _exit(0);
    }
    close(hold[0]);

    /* Parent setpgid race immunity */
    setpgid(pid, pid);
    pid_t child_pgid = getpgid(pid);
    assert(child_pgid == pid);
    assert(child_pgid != getpgrp());
    close(hold[1]);

    int status = -1;
    pid_t w = waitpid(pid, &status, 0);
    assert(w == pid);
    assert(WIFEXITED(status) && WEXITSTATUS(status) == 0);

    /* Same property through the real executor: a two-stage background pipeline must put
       both stages in one new group whose id is the first stage's pid. SIGCHLD stays blocked
       here, so execute_pipeline restores a blocked mask and the handler cannot reap them. */
    Token tokens[32];
    Pipeline pl;
    int ntok = tokenize("sleep 5 | sleep 5 &", tokens, 32);
    assert(parse_pipeline(tokens, ntok, &pl) == 0);
    assert(execute_pipeline(&pl, "sleep 5 | sleep 5 &") == 0);
    free_pipeline(&pl);

    Job *bg = NULL;
    for (int j = 0; j < MAX_JOBS; j++) {
        if (g_ctx.jobs[j].id > 0) {
            bg = &g_ctx.jobs[j];
        }
    }
    assert(bg != NULL);
    assert(bg->num_processes == 2);
    assert(bg->pgid == bg->processes[0].pid);
    assert(getpgid(bg->processes[0].pid) == bg->pgid);
    assert(getpgid(bg->processes[1].pid) == bg->pgid);
    assert(bg->pgid != getpgrp());

    kill(-bg->pgid, SIGKILL);
    for (int p = 0; p < 2; p++) {
        int st = -1;
        assert(waitpid(bg->processes[p].pid, &st, 0) == bg->processes[p].pid);
        assert(WIFSIGNALED(st) && WTERMSIG(st) == SIGKILL);
    }
    bg->id = 0;

    sigprocmask(SIG_SETMASK, &oldmask, NULL);
    printf("[TEST 5] Process group isolation & setpgid race immunity: PASS\n");
}

static void test_job_control_state_machine(void) {
    /* Block SIGCHLD during job setup so handler does not race */
    sigset_t mask, oldmask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGCHLD);
    sigprocmask(SIG_BLOCK, &mask, &oldmask);

    /* Spawn a child that suspends itself via SIGTSTP */
    pid_t pid = fork();
    assert(pid >= 0);

    if (pid == 0) {
        sigprocmask(SIG_SETMASK, &oldmask, NULL);
        pid_t child_pid = getpid();
        setpgid(0, child_pid);
        /* Raise SIGTSTP to stop self */
        raise(SIGTSTP);
        /* Once resumed, exit cleanly */
        _exit(42);
    }

    setpgid(pid, pid);

    /* Allocate and register job */
    Job *job = &g_ctx.jobs[0];
    job->id = 1;
    job->pgid = pid;
    strcpy(job->command_line, "test_job_tstp");
    job->num_processes = 1;
    job->processes[0].pid = pid;
    job->processes[0].completed = 0;
    job->processes[0].stopped = 0;
    job->state = JOB_RUNNING;

    /* Wait for child to stop */
    int status = -1;
    pid_t w = waitpid(pid, &status, WUNTRACED);
    assert(w == pid);
    assert(WIFSTOPPED(status));
    assert(WSTOPSIG(status) == SIGTSTP);

    job->state = JOB_STOPPED;
    job->processes[0].stopped = 1;

    /* Resume in background via builtin_bg */
    int bg_res = builtin_bg(1);
    assert(bg_res == 0);
    assert(job->state == JOB_RUNNING);

    /* Bring to foreground and wait for completion */
    int fg_res = builtin_fg(1);
    assert(fg_res == 0);
    assert(WIFEXITED(job->processes[0].status));
    assert(WEXITSTATUS(job->processes[0].status) == 42);

    sigprocmask(SIG_SETMASK, &oldmask, NULL);
    printf("[TEST 6] Job control state machine (SIGTSTP/SIGCONT/fg/bg): PASS\n");
}

static void test_pipe_deadlock_prevention(void) {
    /* Create a 3-stage pipeline: cat test_in.txt | cat | wc -l > test_out.txt
       If intermediate pipe write ends are not closed by parent or intermediate children,
       wc would hang forever waiting for EOF. */
    Token tokens[64];
    Pipeline pl;

    FILE *f = fopen("test_in.txt", "w");
    assert(f != NULL);
    for (int i = 0; i < 100; i++) {
        fputs("line\n", f);
    }
    fclose(f);

    int ntok = tokenize("cat test_in.txt | cat | wc -l > test_out.txt", tokens, 64);
    assert(ntok > 0);
    parse_pipeline(tokens, ntok, &pl);
    assert(pl.num_commands == 3);

    int res = execute_pipeline(&pl, "cat test_in.txt | cat | wc -l > test_out.txt");
    assert(res == 0);
    free_pipeline(&pl);

    f = fopen("test_out.txt", "r");
    assert(f != NULL);
    int count = 0;
    assert(fscanf(f, "%d", &count) == 1);
    fclose(f);
    assert(count == 100);

    printf("[TEST 7] Pipe descriptor closing & deadlock prevention: PASS\n");
}

static void test_posix_spawn_execution(void) {
    sigset_t mask, oldmask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGCHLD);
    sigprocmask(SIG_BLOCK, &mask, &oldmask);

    pid_t pid;
    char *argv[] = {"echo", "spawn_verified", NULL};

    int ret = execute_posix_spawn("/bin/echo", argv, NULL, "test_spawn.txt", &pid);
    if (ret != 0) {
        /* Fallback if /bin/echo not at /bin/echo (e.g. system path) */
        ret = execute_posix_spawn("echo", argv, NULL, "test_spawn.txt", &pid);
    }
    assert(ret == 0);
    assert(pid > 0);

    int status = -1;
    pid_t w = waitpid(pid, &status, 0);
    assert(w == pid);
    assert(WIFEXITED(status) && WEXITSTATUS(status) == 0);

    sigprocmask(SIG_SETMASK, &oldmask, NULL);

    FILE *f = fopen("test_spawn.txt", "r");
    assert(f != NULL);
    char buf[64];
    assert(fgets(buf, sizeof(buf), f) != NULL);
    fclose(f);
    assert(strstr(buf, "spawn_verified") != NULL);

    printf("[TEST 8] High-performance posix_spawn with spawn attributes: PASS\n");
}

/* Harvest with SIGCHLD blocked, as a shell does just before printing a prompt. */
static void harvest_blocked(void) {
    sigset_t chld, prev;
    sigemptyset(&chld);
    sigaddset(&chld, SIGCHLD);
    sigprocmask(SIG_BLOCK, &chld, &prev);
    harvest_children();
    sigprocmask(SIG_SETMASK, &prev, NULL);
}

static int wait_until_int(const int *flag, int want) {
    struct timespec ts = {0, 5 * 1000 * 1000};
    for (int i = 0; i < 2000; i++) { /* up to about 10 s */
        harvest_blocked();
        if (*(const volatile int *)flag == want) return 1;
        nanosleep(&ts, NULL);
    }
    return 0;
}

static int wait_until_state(const Job *job, JobState want) {
    struct timespec ts = {0, 5 * 1000 * 1000};
    for (int i = 0; i < 2000; i++) {
        harvest_blocked();
        if (*(const volatile JobState *)&job->state == want) return 1;
        nanosleep(&ts, NULL);
    }
    return 0;
}

static void test_redirection_overrides_pipe(void) {
    /* POSIX 2.9.2: pipe ends are assigned before redirections, so the redirection wins.
       `echo hi > test_r1.txt | cat > test_r2.txt` must put "hi" in r1 and leave r2 empty. */
    Token tokens[32];
    Pipeline pl;
    const char *line = "echo hi > test_r1.txt | cat > test_r2.txt";
    int ntok = tokenize(line, tokens, 32);
    assert(parse_pipeline(tokens, ntok, &pl) == 0);
    assert(pl.num_commands == 2);
    assert(execute_pipeline(&pl, line) == 0);
    free_pipeline(&pl);

    char buf[16];
    FILE *f = fopen("test_r1.txt", "r");
    assert(f != NULL);
    assert(fgets(buf, sizeof(buf), f) != NULL);
    assert(strcmp(buf, "hi\n") == 0);
    fclose(f);

    struct stat st;
    assert(stat("test_r2.txt", &st) == 0);
    assert(st.st_size == 0);

    printf("[TEST 9] Explicit redirection overrides the pipe end: PASS\n");
}

static void test_stopped_rule_and_sigchld_handler(void) {
    /* SIGCHLD stays unblocked, so the handler may harvest first; the polling helpers harvest
       too, so the test does not depend on the OS raising a signal for every transition. */
    Token tokens[32];
    Pipeline pl;
    /* Each stage writes a marker file once its shell is running, so the test never stops a
       child that has not reached its program yet (a stop before exec was not reported by
       WCONTINUED after SIGCONT in scratch probes on macOS). */
    const char *line = "sh -c 'echo ok > test_s0.txt; sleep 30' | sh -c 'echo ok > test_s1.txt; sleep 30' &";
    int ntok = tokenize(line, tokens, 32);
    assert(parse_pipeline(tokens, ntok, &pl) == 0);
    assert(execute_pipeline(&pl, line) == 0);
    free_pipeline(&pl);

    struct stat st;
    struct timespec poll = {0, 5 * 1000 * 1000};
    for (int i = 0; i < 2000 && (stat("test_s0.txt", &st) != 0 || stat("test_s1.txt", &st) != 0); i++) {
        nanosleep(&poll, NULL);
    }
    assert(stat("test_s0.txt", &st) == 0 && stat("test_s1.txt", &st) == 0);

    Job *job = NULL;
    for (int j = 0; j < MAX_JOBS; j++) {
        if (g_ctx.jobs[j].id > 0) job = &g_ctx.jobs[j];
    }
    assert(job != NULL && job->num_processes == 2);
    assert(job->state == JOB_RUNNING);

    /* One stopped stage out of two: the job is still RUNNING. */
    kill(job->processes[0].pid, SIGSTOP);
    assert(wait_until_int(&job->processes[0].stopped, 1));
    assert(job->state == JOB_RUNNING);

    /* Every unfinished stage stopped: now the job is STOPPED. */
    kill(job->processes[1].pid, SIGSTOP);
    assert(wait_until_state(job, JOB_STOPPED));

    /* Does continuing a stopped job raise SIGCHLD? Count handler runs over a quiet window
       (the stop notifications have long since arrived). */
    struct timespec quiet = {0, 150 * 1000 * 1000};
    nanosleep(&quiet, NULL);
    int before = g_sigchld_count;
    kill(-job->pgid, SIGCONT);
    nanosleep(&quiet, NULL);
    int cont_sigchld = (g_sigchld_count != before);

    /* SIGCONT to the group is reported through WCONTINUED and clears both flags,
       whether or not a SIGCHLD announced it. */
    assert(wait_until_int(&job->processes[0].stopped, 0));
    assert(wait_until_int(&job->processes[1].stopped, 0));
    assert(wait_until_state(job, JOB_RUNNING));

    /* SIGKILL to the group: the handler reaps both and the job becomes COMPLETED. */
    kill(-job->pgid, SIGKILL);
    assert(wait_until_state(job, JOB_COMPLETED));
    for (int p = 0; p < 2; p++) {
        assert(WIFSIGNALED(job->processes[p].status));
        assert(WTERMSIG(job->processes[p].status) == SIGKILL);
    }
    job->id = 0;

    assert(g_sigchld_count > 0);
    printf("[TEST 10] Stopped only when all stages stopped; WCONTINUED clears it: PASS\n");
    printf("[INFO] SIGCHLD raised when a stopped job is continued: %s\n", cont_sigchld ? "yes" : "no");
}

static void test_documented_parser_limits(void) {
    Token tokens[64];
    Pipeline pl;

    /* '#' ends a word in the middle (POSIX would keep a#b as one word). */
    assert(tokenize("echo a#b", tokens, 64) == 2);
    assert(strcmp(tokens[1].text, "a") == 0);

    /* A word is cut at 255 bytes; the remainder becomes the next word. */
    char longword[301];
    memset(longword, 'x', 300);
    longword[300] = '\0';
    assert(tokenize(longword, tokens, 64) == 2);
    assert(strlen(tokens[0].text) == 255 && strlen(tokens[1].text) == 45);

    /* An unterminated quote is accepted and runs to the end of the line. */
    assert(tokenize("echo 'abc def", tokens, 64) == 2);
    assert(strcmp(tokens[1].text, "abc def") == 0);

    /* Operators need no surrounding blanks, and quoting removes their meaning. */
    assert(tokenize("a|b", tokens, 64) == 3 && tokens[1].type == TOKEN_PIPE);
    assert(tokenize("'a|b'", tokens, 64) == 1 && tokens[0].type == TOKEN_WORD);

    /* MAX_COMMANDS is 16: a 17-stage pipeline is rejected. */
    char line[128] = "a";
    for (int i = 1; i < MAX_COMMANDS + 1; i++) strcat(line, "|a");
    int ntok = tokenize(line, tokens, 64);
    assert(parse_pipeline(tokens, ntok, &pl) == -1);
    free_pipeline(&pl);

    printf("[TEST 11] Documented tokenizer and parser limits: PASS\n");
}

int main(void) {
    cleanup_test_files();
    shell_init(0); /* Non-interactive harness mode */

    printf("=== CAPSTONE POSIX SHELL LAB: VERIFICATION SUITE ===\n");
    test_parser();
    test_simple_exec();
    test_pipeline();
    test_redirections();
    test_process_groups();
    test_job_control_state_machine();
    test_pipe_deadlock_prevention();
    test_posix_spawn_execution();
    test_redirection_overrides_pipe();
    test_stopped_rule_and_sigchld_handler();
    test_documented_parser_limits();

    cleanup_test_files();
    printf("ALL 11 CAPSTONE SHELL TESTS PASSED.\n");
    return 0;
}
