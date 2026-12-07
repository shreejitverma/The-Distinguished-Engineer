#!/bin/sh
# shellcheck disable=SC2016,SC2030,SC2031,SC2034,SC2046,SC2048,SC2059,SC2086,SC2089,SC2090,SC2145,SC2154,SC2223,SC2248,SC2312,SC3009 # the probe exists to expand unquoted on purpose
# expand-order: probes for the order and the rules of shell word expansion.
# Usage: expand-order.sh MODE [DIR]
# Every mode prints what the shell running this script produced; nothing is precomputed.
# The glob mode needs a scratch DIR (it creates files there and nothing else).
# The tilde mode reads HOME from the environment, so the caller sets it before starting the shell.
LC_ALL=C
export LC_ALL
# Native zsh does not field split unquoted parameters; make it follow the POSIX rules like the rest.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate sh
fi

# show ARGS...: print the argument count, then each argument between angle brackets.
show() {
  printf '%d:' "$#"
  if [ "$#" -gt 0 ]; then
    printf ' <%s>' "$@"
  fi
  printf '\n'
}

mode=${1-}
case $mode in
  once)
    # An expansion result is never scanned for another expansion.
    a='$b'
    b=x
    set -- $a
    show "$@"
    c='$(echo hi)'
    set -- $c
    show "$@"
    ;;
  tilde)
    # Tilde expansion runs first and applies to the text of the word, not to an expansion result.
    t='~'
    set -- $t
    show "$@"
    set -- ~
    show "$@"
    x=1
    set -- ~/"$x"
    show "$@"
    ;;
  quote-removal)
    # Quote removal is last and removes only quotes that were in the word, not in a value.
    q='"a b"'
    set -- $q
    show "$@"
    q="'x'"
    set -- $q
    show "$@"
    set -- "a b" 'c d'
    show "$@"
    ;;
  glob)
    # Field splitting happens before pathname expansion, and pathname results are never split again.
    cd "$2" || exit 2
    : >a.txt
    : >b.txt
    : >'c d.txt'
    p='*.txt'
    set -- $p
    show "$@"
    set -f
    set -- $p
    show "$@"
    set +f
    set -- "$p"
    show "$@"
    p='c*'
    set -- $p
    show "$@"
    ;;
  empty)
    # An unquoted expansion that is empty vanishes; a quoted empty string is one field.
    e=
    set -- $e
    show "$@"
    set -- "$e"
    show "$@"
    set -- $e""
    show "$@"
    set -- ""$e
    show "$@"
    set -- $e$e
    show "$@"
    set -- "$e"$e
    show "$@"
    unset u
    set -- $u
    show "$@"
    set -- ${u-}
    show "$@"
    IFS=
    set -- $e
    show "$@"
    ;;
  at-star)
    set -- a b c
    IFS=:
    show "$*"
    show "$@"
    show $*
    IFS=
    show "$*"
    show "$@"
    show $*
    unset IFS
    show "$*"
    show "$@"
    set -- 1 2 3
    show x"$@"y
    show "x$*y"
    set --
    show "$@"
    show x"$@"y
    show "" "$@"
    show "$*"
    ;;
  at-twice)
    # POSIX 2.5.2: with no positional parameters "$@" generates zero fields; two in a row is one word.
    set --
    show "$@""$@"
    ;;
  ifs-trailing)
    IFS=:
    v=':a::b:'
    set -- $v
    show "$@"
    ;;
  ifs-white)
    IFS=' :'
    v=' a : b '
    set -- $v
    show "$@"
    IFS=': '
    v='a: :b'
    set -- $v
    show "$@"
    IFS=' '
    v='   '
    set -- $v
    show "$@"
    ;;
  ifs-literal)
    # IFS applies to the result of an expansion, never to characters written in the word itself.
    IFS=:
    set -- a:b
    show "$@"
    v=b
    set -- a:$v
    show "$@"
    v=:b
    set -- a$v
    show "$@"
    ;;
  comsub)
    v=$(printf 'a\n\n\n')
    show "${#v}" "$v"
    v=$(printf 'a\n\nb\n')
    show "${#v}"
    v=$(printf '\n\na')
    show "${#v}"
    y=0
    x=$(
      y=1
      echo hi
    )
    show "$x" "$y"
    x=$(exit 3)
    show "$?"
    : $(exit 3)
    show "$?"
    set -- $(printf 'a\nb')
    show "$@"
    set -- "$(printf 'a\nb')"
    show "$@"
    ;;
  lazy)
    # The word of ${x:-word} is expanded only when it is needed, in the current shell.
    unset x y
    x=1
    : ${x:-${y=set}}
    show "${y-unset}"
    unset x y
    : ${x:-${y=set}}
    show "${y-unset}"
    unset y
    : ${x:+${y=set}}
    show "${y-unset}"
    unset v
    : ${v:=a b}
    show "$v"
    ;;
  assign)
    # An assignment right-hand side and a case word are expanded but neither split nor globbed.
    s='a  b'
    v=$s
    show "$v"
    set -- $s
    show "$@"
    case $s in
      'a  b') echo matched ;;
      *) echo nomatch ;;
    esac
    ;;
  brace)
    # Brace expansion, where a shell has it, is a separate step that runs before all the others.
    set -- {a,b}
    show "$@"
    ;;
  brace-result)
    v='{a,b}'
    set -- $v
    show "$@"
    ;;
  ctl-sweep)
    # Every byte 1..255 must survive an unquoted expansion with IFS null and globbing off.
    IFS=
    set -f
    i=1
    bad=
    while [ "$i" -le 255 ]; do
      # The octal escape comes from arithmetic, so each byte costs one command substitution, not two.
      o=$((i / 64))$((i / 8 % 8))$((i % 8))
      v=$(printf "a\\${o}c.")
      set -- $v
      if [ "$#" -ne 1 ] || [ "$1" != "$v" ] || [ "${#v}" -ne 4 ]; then
        bad="$bad $i"
      fi
      i=$((i + 1))
    done
    printf 'bad bytes:%s\n' "${bad:- none}"
    ;;
  ifs-sweep)
    # Every byte used as the whole of IFS must split a<byte>b into exactly two fields.
    # The bytes of the letters a and b are skipped because the probe string is built from them.
    set -f
    i=1
    low=
    high=
    while [ "$i" -le 255 ]; do
      if [ "$i" -ne 97 ] && [ "$i" -ne 98 ]; then
        o=$((i / 64))$((i / 8 % 8))$((i % 8))
        sep=$(printf "\\${o}.")
        sep=${sep%.}
        v=a${sep}b
        IFS=$sep
        set -- $v
        if [ "$#" -ne 2 ] || [ "$1" != a ] || [ "$2" != b ]; then
          if [ "$i" -lt 128 ]; then
            low="$low $i"
          else
            high="$high $i"
          fi
        fi
      fi
      i=$((i + 1))
    done
    printf 'low:%s\n' "${low:- none}"
    case $high in
      ' 128 129 130 131 132 133 134 135 136 137 138 139 140 141 142 143 144 145 146 147 148 149 150 151 152 153 154 155 156 157 158 159 160 161 162 163 164 165 166 167 168 169 170 171 172 173 174 175 176 177 178 179 180 181 182 183 184 185 186 187 188 189 190 191 192 193 194 195 196 197 198 199 200 201 202 203 204 205 206 207 208 209 210 211 212 213 214 215 216 217 218 219 220 221 222 223 224 225 226 227 228 229 230 231 232 233 234 235 236 237 238 239 240 241 242 243 244 245 246 247 248 249 250 251 252 253 254 255') echo 'high: all' ;;
      '') echo 'high: none' ;;
      *) printf 'high:%s\n' "$high" ;;
    esac
    ;;
  *)
    echo "usage: expand-order.sh MODE [DIR]" >&2
    exit 2
    ;;
esac
