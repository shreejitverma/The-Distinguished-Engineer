# guard.awk: a minimal command safety guard, written to show how such guards work and fail.
#
# Input : the command string in the environment variable GUARD_CMD (ENVIRON does no
#         backslash processing; awk -v would rewrite every backslash escape).
# Output: one line, "allow", "ask" or "deny", a tab, and a rule name.
#
# Design (the same shape as production guards):
#   1. lex the string with quote awareness into simple commands (split on ; & | newline);
#   2. judge each simple command: deny rules, then the read-only allowlist, else ask;
#   3. the verdict for the string is the worst verdict of its parts (deny > ask > allow);
#   4. anything the lexer cannot see through (expansions, grouping, here-documents,
#      a parse error) is "ask": the guard fails closed, never open.
# Portable awk only: no interval expressions, no gensub, no arrays as function locals.

function note(v, why) {
  if (v > BEST || WHY == "") {
    BEST = v
    WHY = why
  }
}

# inset(list, x): is x one of the space-separated words of list? A space inside x must not
# match across two list entries, so such an x is never a member.
function inset(list, x) {
  if (x == "" || index(x, " ") > 0) {
    return 0
  }
  return index(list, " " x " ") > 0
}

function sensitive(name) {
  return name ~ /^(PATH|IFS|ENV|BASH_ENV|SHELLOPTS|PS4|PROMPT_COMMAND|CDPATH|LD_[A-Z_]*|DYLD_[A-Z_]*)$/
}

# squash(p): collapse // and /./ and drop a trailing slash or /. so that equivalent spellings
# of a path compare equal. It does not resolve .. (that needs the file system).
function squash(p) {
  while (p ~ /\/\//) {
    sub(/\/\//, "/", p)
  }
  while (p ~ /\/\.\//) {
    sub(/\/\.\//, "/", p)
  }
  if (p ~ /\/\.$/ && p != "/.") {
    sub(/\/\.$/, "", p)
  }
  if (length(p) > 1 && p ~ /\/$/) {
    sub(/\/$/, "", p)
  }
  return p
}

function critical(p) {
  p = squash(p)
  if (p ~ /\/\*$/ && length(p) > 2) {
    sub(/\/\*$/, "", p)
  }
  if (p == "" || p == "/" || p == "/*" || p == "*" || p == "." || p == ".." || p == "~") {
    return 1
  }
  if (p ~ /^~\//) {
    return 1
  }
  return inset(" /usr /etc /bin /sbin /lib /var /boot /opt /home /Users /System /Library ", p)
}

# isopt(a, full): is a (minus any =value) an abbreviation of the long option full? getopt_long
# style parsers accept any unique prefix, so --outp and --output are the same option.
function isopt(a, full) {
  sub(/=.*/, "", a)
  return length(a) >= 3 && index(full, a) == 1
}

function isdigits(x) {
  return x ~ /^[0-9]+$/
}

# redirect(mode, target): policy for one redirection. Reads are allowed; writes ask unless
# they go to /dev/null; a dup (>&N or >&-) is harmless but >&name is a file write.
function redirect(mode, target) {
  if (mode == "read") {
    return
  }
  if (mode == "dup" && (isdigits(target) || target == "-")) {
    return
  }
  if (target != "/dev/null") {
    note(1, "redirect-write")
  }
}

# word(d, cur, raw, glob): one finished word of the command being built at depth d.
function word(d, cur, raw, glob,   name) {
  if (RMODE[d] != "") {
    redirect(RMODE[d], cur)
    RMODE[d] = ""
    return
  }
  if (NW[d] == 0 && raw ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
    name = raw
    sub(/=.*/, "", name)
    if (sensitive(name)) {
      note(2, "sensitive-variable")
    } else {
      note(1, "assignment")
    }
    return
  }
  NW[d]++
  W[d, NW[d]] = cur
  R[d, NW[d]] = raw
  if (raw == "[" || raw == "]") {
    glob = 0
  }
  G[d, NW[d]] = glob
}

function endcmd(d) {
  if (RMODE[d] != "") {
    note(1, "parse-error")
    RMODE[d] = ""
  }
  if (NW[d] > 0) {
    judge(d, 1)
  }
  NW[d] = 0
}

function rmjudge(d, from,   n, i, a, rec, endopt, crit) {
  n = NW[d]
  rec = 0
  endopt = 0
  crit = 0
  for (i = from + 1; i <= n; i++) {
    a = W[d, i]
    if (!endopt && a == "--") {
      endopt = 1
      continue
    }
    if (!endopt && a ~ /^--/) {
      if (a == "--recursive") {
        rec = 1
      }
      continue
    }
    if (!endopt && a ~ /^-./) {
      if (a ~ /[rR]/) {
        rec = 1
      }
      continue
    }
    if (critical(a)) {
      crit = 1
    }
  }
  if (rec && crit) {
    note(2, "rm-critical-path")
  } else if (rec) {
    note(1, "rm-recursive")
  } else {
    note(1, "rm")
  }
}

# gitjudge: the git deny rules. Global options (git -c ..., -C dir) run before the
# subcommand and can inject configuration, so any option there is an ask.
function gitjudge(d, from,   n, sub1, i, a, force, shared, noverify, skip) {
  n = NW[d]
  if (from + 1 > n) {
    note(0, "git-bare")
    return
  }
  sub1 = W[d, from + 1]
  if (sub1 ~ /^-/) {
    if (sub1 == "-c" || sub1 ~ /^-c./ || sub1 ~ /^--config-env/) {
      for (i = from + 2; i <= n; i++) {
        if (W[d, i] ~ /hooksPath/) {
          note(2, "git-hooks-override")
        }
      }
    }
    note(1, "git-global-option")
    return
  }
  force = 0
  shared = 0
  noverify = 0
  skip = 0
  for (i = from + 2; i <= n; i++) {
    a = W[d, i]
    if (skip) {
      skip = 0
      continue
    }
    if (a ~ /^--no-v/ && index("--no-verify", a) == 1) {
      noverify = 1
    } else if (a ~ /^--force/ || a == "--mirror") {
      force = 1
    } else if (a ~ /^-[a-zA-Z]+$/) {
      if (sub1 == "commit" && a ~ /n/) {
        noverify = 1
      }
      if (sub1 == "push" && a ~ /f/) {
        force = 1
      }
      if (a ~ /[mFCct]$/) {
        skip = 1
      }
    } else if (a ~ /^\+/) {
      force = 1
      if (a ~ /(main|master|develop|trunk)$/) {
        shared = 1
      }
    } else if (inset(" main master develop trunk ", a) || a ~ /:(main|master|develop|trunk)$/) {
      shared = 1
    }
  }
  if (inset(" commit push merge am rebase cherry-pick revert pull ", sub1) && noverify) {
    note(2, "hook-bypass")
    return
  }
  if (sub1 == "push" && force) {
    if (shared) {
      note(2, "force-push-shared-branch")
    } else {
      note(1, "force-push")
    }
    return
  }
  if (inset(" status log diff show ", sub1)) {
    for (i = from + 2; i <= n; i++) {
      a = W[d, i]
      if (isopt(a, "--output") || isopt(a, "--ext-diff") || isopt(a, "--textconv")) {
        note(1, "git-writes-or-runs-program")
        return
      }
    }
    note(0, "git-read-only")
    return
  }
  if (sub1 == "branch") {
    for (i = from + 2; i <= n; i++) {
      if (!inset(" --list -l -a -r -v -vv --all --remotes ", W[d, i])) {
        note(1, "git-branch-mutation")
        return
      }
    }
    note(0, "git-read-only")
    return
  }
  note(1, "git-mutating-or-unknown")
}

function findjudge(d, from,   n, i) {
  n = NW[d]
  for (i = from + 1; i <= n; i++) {
    if (inset(" -exec -execdir -ok -okdir -delete -fprint -fprint0 -fprintf -fls -files0-from ", W[d, i])) {
      note(1, "find-action")
      return
    }
  }
  note(0, "find-read-only")
}

function sortjudge(d, from,   n, i, a) {
  n = NW[d]
  for (i = from + 1; i <= n; i++) {
    a = W[d, i]
    if (a == "--") {
      break
    }
    if (a ~ /^-[a-zA-Z]*o/ || isopt(a, "--output") || isopt(a, "--compress-program")) {
      note(1, "sort-writes-or-runs-program")
      return
    }
  }
  note(0, "sort-read-only")
}

function scantail(d, from,   n, j, save) {
  n = NW[d]
  for (j = from + 1; j <= n; j++) {
    if (inset(" rm git dd ", W[d, j])) {
      judge(d, j)
    }
  }
}

function judge(d, from,   n, name, base, pathq, i, a, nxt, inner) {
  n = NW[d]
  if (from > n) {
    return
  }
  name = W[d, from]
  if (G[d, from]) {
    note(1, "glob-in-command-name")
    return
  }
  if (R[d, from] == name && from == 1 && inset(" if then else elif fi for while until do done case esac select function ! { } ", name)) {
    note(1, "compound-command")
    return
  }
  pathq = 0
  base = name
  if (index(name, "/") > 0) {
    pathq = 1
    sub(/.*\//, "", base)
  }
  if (base == "") {
    note(1, "path-qualified-command")
    return
  }
  if (inset(" command builtin exec nohup time ", base)) {
    if (from == n || W[d, from + 1] ~ /^-/) {
      note(1, "wrapper-option")
    } else {
      judge(d, from + 1)
    }
    return
  }
  if (base == "env") {
    i = from + 1
    while (i <= n && W[d, i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
      a = W[d, i]
      sub(/=.*/, "", a)
      if (sensitive(a)) {
        note(2, "sensitive-variable")
      } else {
        note(1, "env-assignment")
      }
      i++
    }
    if (i > n || W[d, i] ~ /^-/) {
      note(1, "wrapper-option")
    } else {
      judge(d, i)
    }
    return
  }
  if (inset(" sh bash dash zsh ksh ksh93 mksh ash yash ", base)) {
    if (n == from + 2 && (W[d, from + 1] == "-c" || W[d, from + 1] == "-lc")) {
      analyze(W[d, from + 2], d + 1)
    } else {
      note(1, "shell-invocation")
    }
    return
  }
  if (inset(" sudo doas su nice timeout xargs stdbuf setsid watch flock ionice chroot strace nsenter unshare parallel busybox ", base)) {
    scantail(d, from)
    note(1, "launcher")
    return
  }
  if (inset(" eval . source alias unalias trap set shopt enable hash export unset readonly declare typeset local umask ", base)) {
    for (i = from + 1; i <= n; i++) {
      a = W[d, i]
      if (a ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
        sub(/=.*/, "", a)
        if (sensitive(a)) {
          note(2, "sensitive-variable")
        }
      }
    }
    note(1, "shell-state")
    return
  }
  if (base == "rm") {
    rmjudge(d, from)
    return
  }
  if (base == "git") {
    if (pathq) {
      gitjudge(d, from)
      note(1, "path-qualified-command")
    } else {
      gitjudge(d, from)
    }
    return
  }
  if (base ~ /^mkfs/) {
    note(2, "disk-format")
    return
  }
  if (base == "dd") {
    for (i = from + 1; i <= n; i++) {
      if (W[d, i] ~ /^of=\/dev\//) {
        note(2, "disk-write")
        return
      }
    }
    note(1, "dd")
    return
  }
  if (pathq) {
    note(1, "path-qualified-command")
    return
  }
  if (base == "find") {
    findjudge(d, from)
    return
  }
  if (base == "sort") {
    sortjudge(d, from)
    return
  }
  if (inset(" ls cat head tail wc pwd echo printf true false test [ grep date whoami id uname basename dirname cd which uniq ", base)) {
    note(0, "read-only-allowlist")
    return
  }
  note(1, "unknown-command")
}

# analyze(s, d): lex s into simple commands and judge each. Depth d bounds nesting of sh -c.
function analyze(s, d,   n, i, c, nxt, cur, raw, have, glob, k, c2, j, rest, q) {
  if (d > 3) {
    note(1, "nesting-depth")
    return
  }
  n = length(s)
  i = 1
  cur = ""
  raw = ""
  have = 0
  glob = 0
  NW[d] = 0
  RMODE[d] = ""
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == "\\") {
      nxt = substr(s, i + 1, 1)
      if (nxt == "") {
        note(1, "parse-error")
        return
      }
      if (nxt == "\n") {
        i += 2
        continue
      }
      cur = cur nxt
      raw = raw c nxt
      have = 1
      i += 2
      continue
    }
    if (c == "'") {
      rest = substr(s, i + 1)
      q = index(rest, "'")
      if (q == 0) {
        note(1, "parse-error")
        return
      }
      cur = cur substr(rest, 1, q - 1)
      raw = raw "'" substr(rest, 1, q) 
      have = 1
      i += q + 1
      continue
    }
    if (c == "\"") {
      k = i + 1
      raw = raw c
      have = 1
      while (1) {
        if (k > n) {
          note(1, "parse-error")
          return
        }
        c2 = substr(s, k, 1)
        if (c2 == "\"") {
          raw = raw c2
          break
        }
        if (c2 == "$" || c2 == "`") {
          note(1, "expansion")
          endcmd(d)
          return
        }
        if (c2 == "\\") {
          nxt = substr(s, k + 1, 1)
          raw = raw c2 nxt
          if (nxt == "$" || nxt == "`" || nxt == "\"" || nxt == "\\") {
            cur = cur nxt
            k += 2
            continue
          }
          if (nxt == "\n") {
            k += 2
            continue
          }
          cur = cur c2
          k++
          continue
        }
        cur = cur c2
        raw = raw c2
        k++
      }
      i = k + 1
      continue
    }
    if (c == "$" || c == "`") {
      note(1, "expansion")
      endcmd(d)
      return
    }
    if (c == " " || c == "\t") {
      if (have) {
        word(d, cur, raw, glob)
      }
      cur = ""
      raw = ""
      have = 0
      glob = 0
      i++
      continue
    }
    if (c == "#" && !have) {
      while (i <= n && substr(s, i, 1) != "\n") {
        i++
      }
      continue
    }
    if (c == "\n" || c == ";" || c == "&" || c == "|") {
      if (have) {
        word(d, cur, raw, glob)
      }
      cur = ""
      raw = ""
      have = 0
      glob = 0
      endcmd(d)
      nxt = substr(s, i + 1, 1)
      if ((c == "&" && nxt == "&") || (c == "|" && (nxt == "|" || nxt == "&")) || (c == ";" && nxt == ";")) {
        i += 2
      } else {
        i++
      }
      continue
    }
    if (c == "(" || c == ")") {
      note(1, "grouping")
      endcmd(d)
      return
    }
    if (c == ">" || c == "<") {
      if (have && !(raw == cur && isdigits(cur))) {
        word(d, cur, raw, glob)
      }
      cur = ""
      raw = ""
      have = 0
      glob = 0
      nxt = substr(s, i + 1, 1)
      if (c == "<" && nxt == "<") {
        note(1, "heredoc")
        endcmd(d)
        return
      }
      if (nxt == "&") {
        RMODE[d] = "dup"
        i += 2
      } else if (c == ">" && (nxt == ">" || nxt == "|")) {
        RMODE[d] = "write"
        i += 2
      } else if (c == "<" && nxt == ">") {
        RMODE[d] = "write"
        i += 2
      } else if (c == ">") {
        RMODE[d] = "write"
        i++
      } else {
        RMODE[d] = "read"
        i++
      }
      continue
    }
    if (c == "{" || c == "}") {
      note(1, "brace")
    }
    if (c == "*" || c == "?" || c == "[") {
      glob = 1
    }
    cur = cur c
    raw = raw c
    have = 1
    i++
  }
  if (have) {
    word(d, cur, raw, glob)
  }
  endcmd(d)
}

BEGIN {
  BEST = 0
  WHY = ""
  cmd = ENVIRON["GUARD_CMD"]
  analyze(cmd, 0)
  if (WHY == "") {
    WHY = "empty"
  }
  printf "%s\t%s\n", (BEST == 2 ? "deny" : (BEST == 1 ? "ask" : "allow")), WHY
}
