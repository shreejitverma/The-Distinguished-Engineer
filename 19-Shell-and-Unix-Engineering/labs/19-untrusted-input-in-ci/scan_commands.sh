#!/bin/sh
# scan_commands.sh: a simplified model of the runner's scan of step output for workflow commands.
# It is not the runner's parser. It models what ActionCommandManager.TryProcessCommand in
# actions/runner src/Runner.Worker/ActionCommandManager.cs (read 2026-11-29) does with ::stop-commands::
# and its resume token: while stopped, only a line naming the token is acted on, and once it resumes
# the token is no longer a registered command.
# Reads a log on stdin; prints one word per command it would process: the command name, or "resume".
awk '
  {
    cmd = ""
    if (match($0, /^::[A-Za-z0-9_-]+(::| )/)) {
      cmd = $0
      sub(/^::/, "", cmd)
      sub(/(::| ).*$/, "", cmd)
      cmd = tolower(cmd)
    }
  }
  stopped {
    if (cmd != "" && cmd == token) {
      print "resume"
      gone[token] = 1
      stopped = 0
    }
    next
  }
  cmd == "stop-commands" {
    token = $0
    sub(/^::[Ss][Tt][Oo][Pp]-[Cc][Oo][Mm][Mm][Aa][Nn][Dd][Ss]::/, "", token)
    token = tolower(token)
    stopped = 1
    print "stop-commands"
    next
  }
  cmd != "" && !(cmd in gone) { print cmd }
'
