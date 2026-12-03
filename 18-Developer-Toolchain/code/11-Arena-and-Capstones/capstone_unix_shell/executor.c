#include "shell.h"

extern char **environ;
ShellContext g_ctx;

/* Recompute a job's state from its processes.
   A job is STOPPED only when every unfinished process is stopped. */
static void update_job_state(Job *job) {
    int unfinished = 0;
    int unfinished_stopped = 0;
    for (int p = 0; p < job->num_processes; p++) {
        if (!job->processes[p].completed) {
            unfinished++;
            if (job->processes[p].stopped) {
                unfinished_stopped++;
            }
        }
    }
    if (unfinished == 0) {
        job->state = JOB_COMPLETED;
    } else if (unfinished_stopped == unfinished) {
        job->state = JOB_STOPPED;
    } else {
        job->state = JOB_RUNNING;
    }
}

static void record_status(Job *job, pid_t pid, int status) {
    for (int p = 0; p < job->num_processes; p++) {
        if (job->processes[p].pid != pid) continue;
        job->processes[p].status = status;
        if (WIFEXITED(status) || WIFSIGNALED(status)) {
            job->processes[p].completed = 1;
            job->processes[p].stopped = 0;
        } else if (WIFSTOPPED(status)) {
            job->processes[p].stopped = 1;
        } else if (WIFCONTINUED(status)) {
            job->processes[p].stopped = 0;
        }
    }
}

/* Counts handler invocations; the lab uses it to show the handler really ran. */
volatile sig_atomic_t g_sigchld_count;

/* Harvest every pending child state change without blocking. Callers outside the
   handler (the prompt loop, the tests) must block SIGCHLD around the call. */
void harvest_children(void) {
    pid_t pid;
    int status;

    while ((pid = waitpid(-1, &status, WNOHANG | WUNTRACED | WCONTINUED)) > 0) {
        for (int j = 0; j < MAX_JOBS; j++) {
            Job *job = &g_ctx.jobs[j];
            if (job->id == 0) continue;
            record_status(job, pid, status);
            update_job_state(job);
        }
    }
}

/* Only touches g_ctx, the counter and errno: no malloc, no stdio, so it stays async-signal-safe. */
void handle_sigchld(int sig) {
    (void)sig;
    int saved_errno = errno;
    g_sigchld_count++;
    harvest_children();
    errno = saved_errno;
}

void shell_init(int interactive) {
    memset(&g_ctx, 0, sizeof(ShellContext));
    g_ctx.terminal_fd = STDIN_FILENO;
    g_ctx.next_job_id = 1;
    g_ctx.is_interactive = interactive && isatty(g_ctx.terminal_fd);

    if (g_ctx.is_interactive) {
        /* Loop until we are in the foreground process group */
        while (tcgetpgrp(g_ctx.terminal_fd) != (g_ctx.shell_pgid = getpgrp())) {
            kill(-g_ctx.shell_pgid, SIGTTIN);
        }

        /* Ignore interactive and job control signals in the shell */
        signal(SIGINT, SIG_IGN);
        signal(SIGQUIT, SIG_IGN);
        signal(SIGTSTP, SIG_IGN);
        signal(SIGTTIN, SIG_IGN);
        signal(SIGTTOU, SIG_IGN);

        /* Put shell in its own process group */
        g_ctx.shell_pgid = getpid();
        if (setpgid(g_ctx.shell_pgid, g_ctx.shell_pgid) < 0) {
            perror("setpgid failed for shell");
        }
        tcsetpgrp(g_ctx.terminal_fd, g_ctx.shell_pgid);
        tcgetattr(g_ctx.terminal_fd, &g_ctx.shell_tmodes);
    } else {
        g_ctx.shell_pgid = getpid();
    }

    /* Install SIGCHLD handler */
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = handle_sigchld;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;
    sigaction(SIGCHLD, &sa, NULL);
}

Job *find_job_by_id(int id) {
    for (int i = 0; i < MAX_JOBS; i++) {
        if (g_ctx.jobs[i].id == id) {
            return &g_ctx.jobs[i];
        }
    }
    return NULL;
}

Job *find_job_by_pgid(pid_t pgid) {
    for (int i = 0; i < MAX_JOBS; i++) {
        if (g_ctx.jobs[i].id > 0 && g_ctx.jobs[i].pgid == pgid) {
            return &g_ctx.jobs[i];
        }
    }
    return NULL;
}

static Job *allocate_job(void) {
    for (int i = 0; i < MAX_JOBS; i++) {
        if (g_ctx.jobs[i].id == 0) {
            memset(&g_ctx.jobs[i], 0, sizeof(Job));
            g_ctx.jobs[i].id = g_ctx.next_job_id++;
            return &g_ctx.jobs[i];
        }
    }
    return NULL;
}

/* The caller must have SIGCHLD blocked, so the handler cannot reap this job's children
   between the state check and waitpid(). */
int wait_for_job(Job *job) {
    while (job->state == JOB_RUNNING) {
        int status;
        pid_t pid = waitpid(-job->pgid, &status, WUNTRACED);
        if (pid < 0) {
            if (errno == ECHILD) {
                job->state = JOB_COMPLETED;
                break;
            }
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        record_status(job, pid, status);
        update_job_state(job);
    }
    return (job->state == JOB_COMPLETED) ? 0 : -1;
}

int execute_posix_spawn(const char *path, char *const argv[], const char *infile, const char *outfile, pid_t *out_pid) {
    posix_spawnattr_t attr;
    posix_spawn_file_actions_t actions;
    int ret;

    ret = posix_spawnattr_init(&attr);
    if (ret != 0) return ret;

    ret = posix_spawn_file_actions_init(&actions);
    if (ret != 0) {
        posix_spawnattr_destroy(&attr);
        return ret;
    }

    /* Set process group atomically */
    short flags = POSIX_SPAWN_SETPGROUP;
    posix_spawnattr_setflags(&attr, flags);
    posix_spawnattr_setpgroup(&attr, 0);

    if (infile) {
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, infile, O_RDONLY, 0);
    }
    if (outfile) {
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, outfile, O_WRONLY | O_CREAT | O_TRUNC, 0666);
    }

    ret = posix_spawnp(out_pid, path, &actions, &attr, argv, environ);

    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    return ret;
}

int builtin_jobs(FILE *out) {
    int count = 0;
    for (int i = 0; i < MAX_JOBS; i++) {
        Job *job = &g_ctx.jobs[i];
        if (job->id == 0) continue;
        const char *state_str = (job->state == JOB_RUNNING) ? "Running" :
                                (job->state == JOB_STOPPED) ? "Stopped" : "Done";
        fprintf(out, "[%d] %s %s\n", job->id, state_str, job->command_line);
        count++;
    }
    return count;
}

int builtin_fg(int job_id) {
    Job *job = find_job_by_id(job_id);
    if (!job) {
        return -1;
    }

    if (g_ctx.is_interactive) {
        tcsetpgrp(g_ctx.terminal_fd, job->pgid);
    }

    if (job->state == JOB_STOPPED) {
        kill(-job->pgid, SIGCONT);
        job->state = JOB_RUNNING;
        for (int p = 0; p < job->num_processes; p++) {
            job->processes[p].stopped = 0;
        }
    }

    sigset_t chld, prev;
    sigemptyset(&chld);
    sigaddset(&chld, SIGCHLD);
    sigprocmask(SIG_BLOCK, &chld, &prev);
    wait_for_job(job);
    sigprocmask(SIG_SETMASK, &prev, NULL);

    if (g_ctx.is_interactive) {
        tcsetpgrp(g_ctx.terminal_fd, g_ctx.shell_pgid);
        tcsetattr(g_ctx.terminal_fd, TCSADRAIN, &g_ctx.shell_tmodes);
    }

    if (job->state == JOB_COMPLETED) {
        job->id = 0; /* Free job slot */
    }
    return 0;
}

int builtin_bg(int job_id) {
    Job *job = find_job_by_id(job_id);
    if (!job) {
        return -1;
    }

    if (job->state == JOB_STOPPED) {
        kill(-job->pgid, SIGCONT);
        job->state = JOB_RUNNING;
        for (int p = 0; p < job->num_processes; p++) {
            job->processes[p].stopped = 0;
        }
    }
    return 0;
}

int execute_pipeline(Pipeline *pipeline, const char *raw_cmd) {
    if (pipeline->num_commands == 0) return 0;

    /* Handle single built-in command executed in parent shell */
    if (pipeline->num_commands == 1) {
        Command *cmd = &pipeline->commands[0];
        if (strcmp(cmd->argv[0], "cd") == 0) {
            const char *target = (cmd->argc > 1) ? cmd->argv[1] : getenv("HOME");
            if (!target) target = ".";
            return chdir(target);
        } else if (strcmp(cmd->argv[0], "exit") == 0) {
            int code = (cmd->argc > 1) ? atoi(cmd->argv[1]) : 0;
            exit(code);
        } else if (strcmp(cmd->argv[0], "jobs") == 0) {
            builtin_jobs(stdout);
            return 0;
        } else if (strcmp(cmd->argv[0], "fg") == 0) {
            int jid = (cmd->argc > 1) ? atoi(cmd->argv[1]) : 1;
            return builtin_fg(jid);
        } else if (strcmp(cmd->argv[0], "bg") == 0) {
            int jid = (cmd->argc > 1) ? atoi(cmd->argv[1]) : 1;
            return builtin_bg(jid);
        }
    }

    Job *job = allocate_job();
    if (!job) {
        fprintf(stderr, "shell: job table full\n");
        return -1;
    }
    strncpy(job->command_line, raw_cmd ? raw_cmd : "pipeline", sizeof(job->command_line) - 1);
    job->num_processes = pipeline->num_commands;
    job->state = JOB_RUNNING;

    int num_pipes = pipeline->num_commands - 1;
    int pipefds[MAX_COMMANDS][2];

    for (int i = 0; i < num_pipes; i++) {
        if (pipe(pipefds[i]) < 0) {
            perror("pipe");
            job->id = 0;
            return -1;
        }
    }

    pid_t pgid = 0;

    /* Keep SIGCHLD blocked from before the first fork until every child is registered
       (and, for a foreground job, until it has been waited for), so the handler cannot
       reap a child that the job table does not know about yet. */
    sigset_t chld, prev;
    sigemptyset(&chld);
    sigaddset(&chld, SIGCHLD);
    sigprocmask(SIG_BLOCK, &chld, &prev);

    for (int i = 0; i < pipeline->num_commands; i++) {
        Command *cmd = &pipeline->commands[i];
        pid_t pid = fork();

        if (pid < 0) {
            perror("fork");
            job->id = 0;
            sigprocmask(SIG_SETMASK, &prev, NULL);
            return -1;
        }

        if (pid == 0) {
            /* Child process */
            sigprocmask(SIG_SETMASK, &prev, NULL);
            pid_t child_pid = getpid();
            if (pgid == 0) pgid = child_pid;

            /* Put child in process group */
            setpgid(0, pgid);

            /* Hand over the terminal while SIGTTOU is still ignored (inherited from the shell):
               this child is in a background group until the call succeeds. */
            if (g_ctx.is_interactive && !pipeline->background) {
                tcsetpgrp(g_ctx.terminal_fd, pgid);
            }

            /* Restore default signal handlers */
            signal(SIGINT, SIG_DFL);
            signal(SIGQUIT, SIG_DFL);
            signal(SIGTSTP, SIG_DFL);
            signal(SIGTTIN, SIG_DFL);
            signal(SIGTTOU, SIG_DFL);
            signal(SIGCHLD, SIG_DFL);

            /* Pipe ends first, then explicit redirections, so a redirection overrides the pipe
               exactly as in POSIX (`a > f | b` sends a's output to f and gives b an empty stdin). */
            if (i > 0) {
                dup2(pipefds[i - 1][0], STDIN_FILENO);
            }
            if (cmd->input_file) {
                int in_fd = open(cmd->input_file, O_RDONLY);
                if (in_fd < 0) {
                    perror("open input");
                    _exit(1);
                }
                dup2(in_fd, STDIN_FILENO);
                close(in_fd);
            }

            if (i < num_pipes) {
                dup2(pipefds[i][1], STDOUT_FILENO);
            }
            if (cmd->output_file) {
                int flags = O_WRONLY | O_CREAT | (cmd->append ? O_APPEND : O_TRUNC);
                int out_fd = open(cmd->output_file, flags, 0666);
                if (out_fd < 0) {
                    perror("open output");
                    _exit(1);
                }
                dup2(out_fd, STDOUT_FILENO);
                close(out_fd);
            }

            /* Close all pipe descriptors in child */
            for (int p = 0; p < num_pipes; p++) {
                close(pipefds[p][0]);
                close(pipefds[p][1]);
            }

            execvp(cmd->argv[0], cmd->argv);
            perror(cmd->argv[0]);
            _exit(127);
        }

        /* Parent process */
        if (pgid == 0) {
            pgid = pid;
            job->pgid = pgid;
        }

        /* Essential setpgid race prevention: call setpgid in parent too! */
        setpgid(pid, pgid);

        job->processes[i].pid = pid;
        job->processes[i].completed = 0;
        job->processes[i].stopped = 0;

        /* Close pipe ends that are finished */
        if (i > 0) {
            close(pipefds[i - 1][0]);
            close(pipefds[i - 1][1]);
        }
    }

    if (!pipeline->background) {
        if (g_ctx.is_interactive) {
            tcsetpgrp(g_ctx.terminal_fd, pgid);
        }

        wait_for_job(job);
        sigprocmask(SIG_SETMASK, &prev, NULL);

        if (g_ctx.is_interactive) {
            tcsetpgrp(g_ctx.terminal_fd, g_ctx.shell_pgid);
            tcsetattr(g_ctx.terminal_fd, TCSADRAIN, &g_ctx.shell_tmodes);
        }

        if (job->state == JOB_COMPLETED) {
            job->id = 0; /* Reclaim job slot */
        }
    } else {
        /* Background job remains tracked; any SIGCHLD that arrived is delivered now */
        sigprocmask(SIG_SETMASK, &prev, NULL);
        if (g_ctx.is_interactive) {
            /* POSIX 2.9.3.1: the "[job] pid" notice goes to standard error. */
            fprintf(stderr, "[%d] %d\n", job->id, (int)job->pgid);
        }
    }

    return 0;
}
