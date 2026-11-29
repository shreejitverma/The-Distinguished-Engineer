# csh side, case 1: variable substitution runs before the expression is evaluated, so && cannot guard.
unset X
if ($?X && $X == foo) echo guard-taken
echo after-if
