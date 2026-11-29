#!/usr/bin/env nu
# probe.nu DIR SHOWARGS: what Nushell 0.117.0 does with the awkward directory that records.sh uses.
# Run by hand (it is not part of the shell matrix): nu -n probe.nu DIR ../common/showargs.sh
# DIR holds three files: "a b", "c", and one whose name contains a newline.
def main [dir: path, showargs: path] {
  cd $dir
  let names = (glob * | sort)

  print "--- records versus text"
  print $"records: ($names | length)"
  print $"basenames: ($names | path basename | each {|p| $p | str replace --all (char nl) '<NL>' } | to nuon)"
  print $"text round trip: ($names | to text | lines | length)"
  print $"ls name for the newline file exists: (ls | get name | where {|n| $n | str starts-with 'd' } | first | path exists)"
  print $"glob path for the newline file exists: ($names | where {|p| ($p | path basename) | str starts-with 'd' } | first | path exists)"

  print "--- arguments to an external"
  print $"spread: (^$showargs ...$names | str trim)"
  let pattern = "*"
  print $"variable holding a glob: (^$showargs $pattern | str trim)"
  print $"bare glob: (^$showargs * | str trim | lines | length) lines"
  print $"quoted glob: (^$showargs '*' | str trim)"
  print $"no match: (^$showargs *.none | str trim)"

  print "--- environment handed to a child"
  $env.PROBE_LIST = [1 2]
  $env.PROBE_INT = 5
  let seen = (^env | lines | where {|l| $l | str starts-with "PROBE_" })
  print $"children see: ($seen | to nuon)"

  print "--- exit status"
  print $"catch exit_code: (try { ^sh -c 'exit 3' } catch {|e| $e.exit_code })"
  print $"mid-pipeline failure: (try { ^sh -c 'exit 3' | cat | ignore --show-errors; 'no error' } catch {|e| $e.exit_code })"
  print $"complete: (^sh -c 'echo out; exit 3' | complete | select stdout exit_code | to nuon)"
  print $"signal: (try { ^sh -c 'kill -TERM $$' } catch {|e| $e.exit_code })"
  print $"types: (ls | describe) / (^$showargs | describe)"

  print "--- the parser refuses && before running anything"
  let r = (^$nu.current-exe --error-style short -n -c 'print before; true && false' | complete)
  print $"stdout=($r.stdout | to nuon) stderr=($r.stderr | str trim) exit_code=($r.exit_code)"
}
