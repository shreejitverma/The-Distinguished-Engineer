# inventory.awk: classify and score one batch of files; inventory.sh runs it through find -exec.
# Input: file names on the command line. Output: one TAB-separated record per file.
#   score path tier F I kind dialect via sloc flags
# Environment (read through ENVIRON, because awk -v would process backslash escapes in a path):
#   INV_ROOT  the scanned directory, without a trailing slash
#   INV_META  optional TSV: path, user, runs_per_day, owner (a missing owner means "ownerless")
# Variable X is 1 when the files have an owner-execute bit, else 0.
# The weights below are policy, not measurement; see the note for how to tune them.

function base(p,   n, a) {
  n = split(p, a, "/")
  return a[n]
}

# parse_shebang: sets sb_prog (interpreter basename, looking through env) and sb_args.
function parse_shebang(s,   t, n, i, p) {
  sb_prog = ""
  sb_args = ""
  if (substr(s, 1, 2) != "#!") return 0
  s = substr(s, 3)
  sub(/^[ \t]+/, "", s)
  n = split(s, t, /[ \t]+/)
  if (n < 1 || t[1] == "") return 1
  p = base(t[1])
  i = 2
  if (p == "env") {
    p = ""
    while (i <= n) {
      if (t[i] ~ /^--split-string=/) {
        p = base(substr(t[i], 16))
        i++
        break
      }
      if (t[i] ~ /^-/ || t[i] ~ /=/) {
        i++
        continue
      }
      p = base(t[i])
      i++
      break
    }
  }
  sb_prog = p
  while (i <= n) {
    sb_args = sb_args " " t[i]
    i++
  }
  return 1
}

function dialect_of(p) {
  if (p == "sh" || p == "bash" || p == "dash" || p == "ash" || p == "zsh") return p
  if (p == "yash" || p == "posh" || p == "mksh" || p == "busybox") return p
  if (p == "rbash") return "bash"
  if (p ~ /^(ksh|ksh88|ksh93|pdksh|oksh)$/) return "ksh"
  return ""
}

function begin_file(name, first,   b, d, fl) {
  cur = name
  rel = name
  if (index(name, root "/") == 1) rel = substr(name, length(root) + 2)
  shown = rel
  gsub(/[^[:print:]]/, "?", shown)
  b = base(rel)
  kind = "script"
  dialect = ""
  via = ""
  other = ""
  sloc = 0
  units = 0
  nbash = 0
  strict = 0
  crlf = 0
  f_rm = 0
  f_eval = 0
  f_pipe = 0
  f_sudo = 0
  f_net = 0
  f_dest = 0
  f_secret = 0
  f_inject = 0
  if (rel ~ /^\.github\/workflows\/[^\/]+\.ya?ml$/) kind = "workflow"
  else if (b == "Dockerfile" || b == "Containerfile" || b ~ /^Dockerfile\./ || b ~ /\.dockerfile$/) kind = "dockerfile"
  else if (b == "Makefile" || b == "makefile" || b == "GNUmakefile" || b ~ /\.mk$/) kind = "makefile"
  fl = first
  if (substr(fl, length(fl)) == "\r") {
    crlf = 1
    fl = substr(fl, 1, length(fl) - 1)
  }
  hasbang = parse_shebang(fl)
  if (kind == "script") {
    if (hasbang) {
      d = dialect_of(sb_prog)
      if (d == "") {
        kind = "other"
        other = sb_prog
        if (other == "") other = "?"
      } else {
        dialect = d
        via = "shebang"
        if (sb_args ~ /(^| )-[a-zA-Z]*e[a-zA-Z]*( |$)/) strict = 1
      }
    } else if (b ~ /\.(bash|bats)$/) {
      dialect = "bash"
      via = "ext"
    } else if (b ~ /\.ksh$/) {
      dialect = "ksh"
      via = "ext"
    } else if (b ~ /\.zsh$/) {
      dialect = "zsh"
      via = "ext"
    } else if (b ~ /\.sh$/) {
      dialect = "sh?"
      via = "ext"
    } else {
      kind = "ignore"
    }
  } else {
    via = "surface"
    if (kind == "workflow") dialect = "bash"
    else dialect = "sh"
  }
}

function scan(line,   l, bl) {
  if (kind == "other" || kind == "ignore") return
  if (FNR == 1 && hasbang) return
  if (substr(line, length(line)) == "\r") line = substr(line, 1, length(line) - 1)
  if (line ~ /^[ \t]*$/ || line ~ /^[ \t]*#/) return
  sloc++
  l = tolower(line)
  if (kind == "workflow" && l ~ /^[ \t-]*run:/) units++
  if (kind == "dockerfile" && l ~ /^run[ \t]/) units++
  if (kind == "makefile" && line ~ /^\t/) units++
  if (l ~ /(^|[^a-z0-9_])rm[ \t]+-[a-z]*(rf|fr)/ && index(l, "$") > 0) f_rm = 1
  if (l ~ /(^|[;&|({ \t])eval[ \t]/) f_eval = 1
  if (l ~ /(curl|wget)[^|]*\|[ \t]*(sudo[ \t]+)?(ba|z|da)?sh([ \t]|$)/) f_pipe = 1
  if (l ~ /(^|[;&|({ \t])(sudo|doas)[ \t]/) f_sudo = 1
  if (l ~ /(^|[^a-z0-9_])(curl|wget|ssh|scp|rsync|nc|ftp)([ \t]|$)/) f_net = 1
  if (l ~ /(mkfs|dd[ \t]+if=|drop[ \t]+(table|database)|kubectl[ \t]+delete|terraform[ \t]+destroy|git[ \t]+push[ \t]+-f|shutdown|reboot)/) f_dest = 1
  if (line ~ /(PASSWORD|PASSWD|SECRET|TOKEN|API_KEY)[A-Z0-9_]*=["']?[A-Za-z0-9]/) f_secret = 1
  if (kind == "workflow" && l ~ /\$\{\{[ \t]*github\.event\./) f_inject = 1
  if (kind == "script" && strict == 0 && l ~ /(^|[;&| \t])set[ \t]+(-[a-z]*e|-o[ \t]+errexit)/) strict = 1
  if (kind == "script") {
    bl = 0
    if (l ~ /(^|[ \t;&|(])\[\[[ \t]/) bl = 1
    if (l ~ /\$\{[A-Za-z_][A-Za-z_0-9]*(\/\/?|,,|\^\^|:[0-9])/) bl = 1
    if (l ~ /[<>]\(/) bl = 1
    if (l ~ /(^|[^a-z0-9_])echo[ \t]+-e/) bl = 1
    if (l ~ /^[ \t]*function[ \t]+[a-z_]/) bl = 1
    if (line ~ /\$\{?(RANDOM|BASH_[A-Z]+|PIPESTATUS|EUID|OSTYPE|SECONDS)/) bl = 1
    if (l ~ /(^|[;&|( \t])source[ \t]/) bl = 1
    if (l ~ /[a-z_][a-z_0-9]*=\(/) bl = 1
    if (index(line, "$'") > 0) bl = 1
    if (l ~ /(^|[ \t;&|(])\[[ \t][^]]*[ \t]==[ \t]/) bl = 1
    nbash += bl
  }
}

function add(flag) {
  flags = (flags == "" ? flag : flags "," flag)
}

function flush(   mismatch, F, I, risk, tier, key, ownerless, root_user, frequent, is_sh) {
  if (kind == "ignore") return
  if (kind == "other") {
    printf "0\t%s\t-\t0\t0\tother\t%s\tshebang\t0\t-\n", shown, other
    return
  }
  flags = ""
  is_sh = (dialect == "sh" || dialect == "dash" || dialect == "ash" || dialect == "busybox" || dialect == "posh")
  mismatch = (via == "shebang" && is_sh && nbash > 0)
  key = rel
  ownerless = 0
  root_user = 0
  frequent = 0
  if (have_meta) {
    if (!(key in mk) || mo[key] == "") ownerless = 1
    if (mu[key] == "root") root_user = 1
    if (mr[key] >= 1) frequent = 1
  }
  if (crlf) add("crlf")
  if (kind == "script" && via != "shebang") add("no-shebang")
  if (mismatch) add("mismatch")
  else if (nbash > 0) add("bashisms")
  if (f_rm) add("rm-rf-var")
  if (f_eval) add("eval")
  if (f_pipe) add("pipe-to-sh")
  if (f_sudo) add("sudo")
  if (f_net) add("net")
  if (f_dest) add("destructive")
  if (f_secret) add("secret")
  if (kind == "script" && strict == 0 && (hasbang || X == 1)) add("no-errexit")
  if (f_inject) add("ci-injection")
  if (ownerless) add("ownerless")
  if (root_user) add("root")
  if (frequent) add("frequent")
  if (flags == "") flags = "-"
  F = 1
  if (mismatch) F += 2
  if (f_rm) F++
  if (f_eval) F++
  if (f_pipe) F++
  if (f_inject) F += 2
  if (sloc >= 200) F++
  if (kind == "script" && via != "shebang") F++
  if (crlf) F++
  if (ownerless) F++
  if (F > 5) F = 5
  I = 1
  if (root_user || f_sudo) I += 2
  if (f_dest || f_rm) I++
  if (f_net) I++
  if (f_pipe) I++
  if (f_secret) I++
  if (frequent) I++
  if (kind == "workflow") I++
  if (I > 5) I = 5
  risk = F * I
  if (risk >= 16) tier = "critical"
  else if (risk >= 9) tier = "high"
  else if (risk >= 4) tier = "medium"
  else tier = "low"
  printf "%d\t%s\t%s\t%d\t%d\t%s\t%s\t%s\t%d\t%s\n", risk, shown, tier, F, I, kind, dialect, via, sloc, flags
}

BEGIN {
  root = ENVIRON["INV_ROOT"]
  meta = ENVIRON["INV_META"]
  have_meta = (meta != "")
  if (have_meta) {
    while ((getline m < meta) > 0) {
      if (m ~ /^[ \t]*(#|$)/) continue
      split(m, f, "\t")
      mk[f[1]] = 1
      mu[f[1]] = f[2]
      mr[f[1]] = f[3] + 0
      mo[f[1]] = f[4]
    }
    close(meta)
  }
}

FNR == 1 {
  if (cur != "") flush()
  begin_file(FILENAME, $0)
}

{ scan($0) }

END { if (cur != "") flush() }
