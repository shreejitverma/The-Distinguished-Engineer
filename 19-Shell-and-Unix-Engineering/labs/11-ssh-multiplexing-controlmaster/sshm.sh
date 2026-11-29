#!/bin/sh
# sshm.sh DIR [ssh args...]: run ssh with the lab's client config (host alias "mux").
dir=$1
shift
exec ssh -F "$dir/ssh_config" "$@"
