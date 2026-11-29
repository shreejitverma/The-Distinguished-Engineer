# csh side, case 3: the untaken branch is skipped by scanning words, not parsed, so exit (i) is never noticed.
if (0) then
  exit (i)
endif
echo ran-ok
