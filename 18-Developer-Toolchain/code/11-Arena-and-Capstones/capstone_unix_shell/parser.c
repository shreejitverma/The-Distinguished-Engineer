#include "shell.h"
#include <ctype.h>

int tokenize(const char *input, Token *tokens, int max_tokens) {
    int count = 0;
    const char *p = input;

    while (*p && count < max_tokens - 1) {
        while (*p && isspace((unsigned char)*p)) {
            p++;
        }
        if (!*p || *p == '#') {
            break;
        }

        if (*p == '|') {
            tokens[count].type = TOKEN_PIPE;
            strcpy(tokens[count].text, "|");
            count++;
            p++;
        } else if (*p == '&') {
            tokens[count].type = TOKEN_BG;
            strcpy(tokens[count].text, "&");
            count++;
            p++;
        } else if (*p == '<') {
            tokens[count].type = TOKEN_REDIR_IN;
            strcpy(tokens[count].text, "<");
            count++;
            p++;
        } else if (*p == '>') {
            if (*(p + 1) == '>') {
                tokens[count].type = TOKEN_REDIR_APPEND;
                strcpy(tokens[count].text, ">>");
                count++;
                p += 2;
            } else {
                tokens[count].type = TOKEN_REDIR_OUT;
                strcpy(tokens[count].text, ">");
                count++;
                p++;
            }
        } else {
            /* Parse word with quote handling */
            tokens[count].type = TOKEN_WORD;
            int idx = 0;
            char quote = 0;

            while (*p && idx < 255) {
                if (quote) {
                    if (*p == quote) {
                        quote = 0;
                        p++;
                    } else if (*p == '\\' && quote == '"' && (*(p + 1) == '"' || *(p + 1) == '\\')) {
                        p++;
                        tokens[count].text[idx++] = *p++;
                    } else {
                        tokens[count].text[idx++] = *p++;
                    }
                } else {
                    if (*p == '\'' || *p == '"') {
                        quote = *p++;
                    } else if (isspace((unsigned char)*p) || *p == '|' || *p == '&' || *p == '<' || *p == '>' || *p == '#') {
                        break;
                    } else if (*p == '\\' && *(p + 1)) {
                        p++;
                        tokens[count].text[idx++] = *p++;
                    } else {
                        tokens[count].text[idx++] = *p++;
                    }
                }
            }
            tokens[count].text[idx] = '\0';
            count++;
        }
    }

    tokens[count].type = TOKEN_EOF;
    tokens[count].text[0] = '\0';
    return count;
}

int parse_pipeline(const Token *tokens, int num_tokens, Pipeline *pipeline) {
    memset(pipeline, 0, sizeof(Pipeline));
    int cmd_idx = 0;
    int i = 0;

    while (i < num_tokens && tokens[i].type != TOKEN_EOF) {
        if (cmd_idx >= MAX_COMMANDS) {
            return -1;
        }

        Command *cmd = &pipeline->commands[cmd_idx];

        if (tokens[i].type == TOKEN_WORD) {
            if (cmd->argc < MAX_ARGS - 1) {
                cmd->argv[cmd->argc++] = strdup(tokens[i].text);
            }
            i++;
        } else if (tokens[i].type == TOKEN_REDIR_IN) {
            i++;
            if (i >= num_tokens || tokens[i].type != TOKEN_WORD) return -1;
            if (cmd->input_file) free(cmd->input_file);
            cmd->input_file = strdup(tokens[i].text);
            i++;
        } else if (tokens[i].type == TOKEN_REDIR_OUT) {
            i++;
            if (i >= num_tokens || tokens[i].type != TOKEN_WORD) return -1;
            if (cmd->output_file) free(cmd->output_file);
            cmd->output_file = strdup(tokens[i].text);
            cmd->append = 0;
            i++;
        } else if (tokens[i].type == TOKEN_REDIR_APPEND) {
            i++;
            if (i >= num_tokens || tokens[i].type != TOKEN_WORD) return -1;
            if (cmd->output_file) free(cmd->output_file);
            cmd->output_file = strdup(tokens[i].text);
            cmd->append = 1;
            i++;
        } else if (tokens[i].type == TOKEN_PIPE) {
            if (cmd->argc == 0) return -1;
            cmd->argv[cmd->argc] = NULL;
            cmd_idx++;
            i++;
        } else if (tokens[i].type == TOKEN_BG) {
            pipeline->background = 1;
            i++;
            break;
        } else {
            return -1;
        }
    }

    if (cmd_idx < MAX_COMMANDS && pipeline->commands[cmd_idx].argc > 0) {
        pipeline->commands[cmd_idx].argv[pipeline->commands[cmd_idx].argc] = NULL;
        cmd_idx++;
    }

    pipeline->num_commands = cmd_idx;
    return (pipeline->num_commands > 0) ? 0 : -1;
}

void free_pipeline(Pipeline *pipeline) {
    /* Walk every slot, not num_commands: a failed parse leaves num_commands at 0
       but may already have duplicated words and file names. */
    for (int c = 0; c < MAX_COMMANDS; c++) {
        Command *cmd = &pipeline->commands[c];
        for (int a = 0; a < cmd->argc; a++) {
            if (cmd->argv[a]) {
                free(cmd->argv[a]);
                cmd->argv[a] = NULL;
            }
        }
        cmd->argc = 0;
        if (cmd->input_file) {
            free(cmd->input_file);
            cmd->input_file = NULL;
        }
        if (cmd->output_file) {
            free(cmd->output_file);
            cmd->output_file = NULL;
        }
    }
    pipeline->num_commands = 0;
}
