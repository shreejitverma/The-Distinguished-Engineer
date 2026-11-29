# csh side, case 5: end | cmd forks the builtin end, so the loop does not repeat in the parent shell.
foreach i (a b c)
  echo $i
end | sort -r
