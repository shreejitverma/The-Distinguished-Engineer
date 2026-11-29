#!/usr/bin/env fish
# pipeline.fish MODE FLAGFILE: does the consumer of a pipeline start before its producer finishes?
# MODE internal: both stages are fish functions.
# MODE external: the producer is a /bin/sh child and the consumer is a fish function.
# The producer writes "first", waits one second in an external sleep, creates FLAGFILE, writes "second".
# The consumer reads "first" and reports whether FLAGFILE exists at that moment.
function consumer
    read -l line
    if test -e $argv[1]
        echo producer-finished
    else
        echo producer-running
    end
    cat >/dev/null
end

function producer
    echo first
    /bin/sleep 1
    touch $argv[1]
    echo second
end

switch $argv[1]
    case internal
        producer $argv[2] | consumer $argv[2]
    case external
        sh -c 'echo first; /bin/sleep 1; : > "$1"; echo second' sh $argv[2] | consumer $argv[2]
    case '*'
        echo "pipeline.fish: unknown mode: $argv[1]" >&2
        exit 2
end
