# csh side, case 7: the expression parser is space sensitive.
@ c = 4 / 2
echo spaced=$c
@ c = 4/2
echo unspaced=$c
