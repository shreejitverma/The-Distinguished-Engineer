#!/bin/sh
# plist_lint.sh FILE.plist
# Check a launchd.plist(5) for mistakes that make launchd refuse, ignore, or misread a key.
# FILE must be an XML property list with one element per line (mkplist.sh and `plutil -convert xml1`
# both write that). Each finding is one line "FILE CODE SEVERITY message"; the exit status is 1
# when any finding has severity error, else 0, and 2 when FILE cannot be read.
#   L001 error  no Label                           L002 error  neither Program nor ProgramArguments
#   L003 error  Program is not an absolute path    L004 warn   an argv element holds shell syntax
#   L005 error  StartInterval is not positive      L006 error  a StartCalendarInterval value is out of range
#   L007 warn   KeepAlive true with a timer key    L008 warn   a path key starts with ~ (never expanded)
#   L009 warn   a path key is relative             L010 warn   an EnvironmentVariables value is not a string
#   L011 warn   the file name is not LABEL.plist
file=${1:-}
if [ ! -r "$file" ]; then
  echo "plist_lint: cannot read ${file:-<none>}" >&2
  exit 2
fi
base=${file##*/}

awk -v file="$file" -v base="$base" '
function report(code, sev, msg) {
  printf "%s %s %s %s\n", file, code, sev, msg
  if (sev == "error") errors++
}
function check_calendar(k, v,    lo, hi) {
  lo = 0; hi = 59
  if (k == "Minute") { lo = 0; hi = 59 }
  else if (k == "Hour") { lo = 0; hi = 23 }
  else if (k == "Day") { lo = 1; hi = 31 }
  else if (k == "Weekday") { lo = 0; hi = 7 }
  else if (k == "Month") { lo = 1; hi = 12 }
  else { report("L006", "error", "StartCalendarInterval has unknown key " k); return }
  if (v < lo || v > hi) report("L006", "error", "StartCalendarInterval " k "=" v " is outside " lo "-" hi)
}
function value_of(line, tag,    s) {
  s = line
  sub("^[ \t]*<" tag ">", "", s)
  sub("</" tag ">[ \t]*$", "", s)
  return s
}
BEGIN { depth = 0; nargs = 0 }
/<dict>|<array>/ { depth++; next }
/<\/dict>|<\/array>/ { depth--; next }
/<key>/ {
  key = value_of($0, "key")
  if (depth == 1) { top = key; seen[key] = 1 }
  else if (top == "StartCalendarInterval") { subkey = key }
  else if (top == "EnvironmentVariables") { subkey = key }
  next
}
/<(string|integer|true\/|false\/)/ {
  type = $0
  sub(/^[ \t]*</, "", type)
  sub(/[>\/ ].*$/, "", type)
  val = ""
  if (type == "string") val = value_of($0, "string")
  else if (type == "integer") val = value_of($0, "integer")
  else val = (type == "true") ? "true" : "false"
  if (depth == 1) {
    top_val[top] = val
    top_type[top] = type
  } else if (top == "ProgramArguments" && depth == 2) {
    args[++nargs] = val
  } else if (top == "StartCalendarInterval") {
    if (type != "integer") report("L006", "error", "StartCalendarInterval " subkey " is not an integer")
    else check_calendar(subkey, val + 0)
  } else if (top == "EnvironmentVariables" && type != "string") {
    report("L010", "warn", "EnvironmentVariables " subkey " is not a string, so launchd ignores it")
  }
  next
}
END {
  if (!("Label" in seen) || top_val["Label"] == "") report("L001", "error", "no Label")
  if (!("Program" in seen) && nargs == 0) report("L002", "error", "neither Program nor ProgramArguments")
  if (("Program" in seen) && substr(top_val["Program"], 1, 1) != "/") report("L003", "error", "Program " top_val["Program"] " is not an absolute path")
  for (i = 1; i <= nargs; i++) {
    if (args[i] ~ /(&&|\|\||[|;<>`]|\$\()/) report("L004", "warn", "ProgramArguments[" i - 1 "] holds shell syntax, but launchd runs no shell")
  }
  if (("StartInterval" in seen) && (top_type["StartInterval"] != "integer" || top_val["StartInterval"] + 0 <= 0)) report("L005", "error", "StartInterval must be a positive integer")
  if (top_val["KeepAlive"] == "true" && (("StartInterval" in seen) || ("StartCalendarInterval" in seen))) report("L007", "warn", "KeepAlive true restarts the job after every exit, so the timer key gates nothing")
  n = split("Program StandardInPath StandardOutPath StandardErrorPath WorkingDirectory", paths, " ")
  for (i = 1; i <= n; i++) {
    p = paths[i]
    if (!(p in seen)) continue
    if (substr(top_val[p], 1, 1) == "~") report("L008", "warn", p " starts with ~, which launchd does not expand")
    else if (p != "Program" && substr(top_val[p], 1, 1) != "/") report("L009", "warn", p " is not an absolute path")
  }
  if (base ~ /\.plist$/ && ("Label" in seen) && base != top_val["Label"] ".plist") report("L011", "warn", "file name " base " is not the Label " top_val["Label"] ".plist")
  exit(errors > 0)
}
' "$file"
