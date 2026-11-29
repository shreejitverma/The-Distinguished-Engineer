# csh side, case 9: the shell script has no way to catch SIGTERM; onintr names SIGINT only.
onintr handler
echo before
kill -INT $$
echo not-reached
handler:
echo intr-handler-ran
