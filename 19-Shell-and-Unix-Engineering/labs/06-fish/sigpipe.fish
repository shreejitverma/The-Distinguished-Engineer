#!/usr/bin/env fish
# sigpipe.fish FLAGFILE: the same probe as sigpipe.sh, written in fish.
# fish ignores SIGPIPE in its own process, so a function writing to a pipe that has no reader
# gets an error from echo and keeps running.
# Prints "killed" if FLAGFILE was never created and "survived" if it was.
function producer
    echo first
    /bin/sleep 1
    echo second
    touch $argv[1]
end

producer $argv[1] | head -n 1 >/dev/null
if test -e $argv[1]
    echo survived
else
    echo killed
end
