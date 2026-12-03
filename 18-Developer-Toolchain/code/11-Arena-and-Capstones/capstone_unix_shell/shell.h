#ifndef SHELL_H
#define SHELL_H

#define _POSIX_C_SOURCE 200809L

#include <sys/types.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>
#include <signal.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

#define MAX_ARGS 64
#define MAX_COMMANDS 16
#define MAX_JOBS 32

typedef enum {
    TOKEN_WORD,
    TOKEN_PIPE,
    TOKEN_REDIR_IN,
    TOKEN_REDIR_OUT,
    TOKEN_REDIR_APPEND,
    TOKEN_BG,
    TOKEN_EOF
} TokenType;

typedef struct {
    TokenType type;
    char text[256];
} Token;

typedef struct {
    char *argv[MAX_ARGS];
    int argc;
    char *input_file;
    char *output_file;
    int append;
} Command;

typedef struct {
    Command commands[MAX_COMMANDS];
    int num_commands;
    int background;
} Pipeline;

typedef enum {
    JOB_RUNNING,
    JOB_STOPPED,
    JOB_COMPLETED
} JobState;

typedef struct {
    pid_t pid;
    int completed;
    int stopped;
    int status;
} Process;

typedef struct {
    int id;
    pid_t pgid;
    char command_line[256];
    Process processes[MAX_COMMANDS];
    int num_processes;
    JobState state;
    int notified;
} Job;

typedef struct {
    int terminal_fd;
    pid_t shell_pgid;
    struct termios shell_tmodes;
    int is_interactive;
    Job jobs[MAX_JOBS];
    int next_job_id;
} ShellContext;

extern ShellContext g_ctx;

/* Parser APIs */
int tokenize(const char *input, Token *tokens, int max_tokens);
int parse_pipeline(const Token *tokens, int num_tokens, Pipeline *pipeline);
void free_pipeline(Pipeline *pipeline);

/* Executor & Job Control APIs */
void shell_init(int interactive);
int execute_pipeline(Pipeline *pipeline, const char *raw_cmd);
int execute_posix_spawn(const char *path, char *const argv[], const char *infile, const char *outfile, pid_t *out_pid);
void handle_sigchld(int sig);
void harvest_children(void);
extern volatile sig_atomic_t g_sigchld_count;
int wait_for_job(Job *job);
Job *find_job_by_id(int id);
Job *find_job_by_pgid(pid_t pgid);
int builtin_jobs(FILE *out);
int builtin_fg(int job_id);
int builtin_bg(int job_id);

#endif /* SHELL_H */
