#!/bin/sh
# outside-zle.sh: what the zle builtin does when no line editor is running (a script, not a terminal).
# The zle commands below are plain words, so every shell can parse this file; only zsh can run them.
if ! command -v zle >/dev/null 2>&1; then
  echo "zle=absent"
  exit 0
fi

handler() { :; }

zle -N handler
echo "define-status=$?"

zle
echo "bare-status=$?"

msg=$(zle handler 2>&1)
echo "call-status=$?"
case $msg in
  *"widgets can only be called when ZLE is active"*) echo "call-msg=needs-active-zle" ;;
  *) echo "call-msg=other:$msg" ;;
esac

msg=$(zle -N .self-insert handler 2>&1)
echo "dot-define-status=$?"
case $msg in
  *"is protected"*) echo "dot-define-msg=protected" ;;
  *) echo "dot-define-msg=other:$msg" ;;
esac

msg=$(zle -D .self-insert 2>&1)
echo "dot-delete-status=$?"

zle -l handler
echo "list-user-status=$?"
zle -l self-insert
echo "list-user-vs-builtin-status=$?"
zle -l -a self-insert .self-insert
echo "list-all-status=$?"
zle -l -a no-such-widget
echo "list-missing-status=$?"

count=$(zle -l -a | wc -l)
if [ $((count + 0)) -ge 300 ]; then
  echo "builtin-widget-names-at-least-300=yes"
else
  echo "builtin-widget-names-at-least-300=no ($count)"
fi

maps=$(bindkey -l | LC_ALL=C sort | tr '\n' ' ')
echo "keymaps=$maps"
zmodload zsh/zleparameter
eval 'echo "widget-user=${widgets[handler]} widget-builtin=${widgets[self-insert]} widget-dot=${widgets[.self-insert]}"'
unbound=$(bindkey '^X1')
echo "unbound=$unbound"
