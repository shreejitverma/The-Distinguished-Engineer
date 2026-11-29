#!/usr/bin/env bats
# Tests for execstart-argv.sh, the model of systemd's ExecStart= word splitting and variable
# substitution. The first group reproduces the examples in systemd.service(5) "Command lines".
# shellcheck disable=SC2016 # the single-quoted text is a unit-file command line, not shell code

setup() {
  load ../lib/lab
  ARGV="$BATS_TEST_DIRNAME/execstart-argv.sh"
  NL='
'
}

@test "man page example: \$ONE \$TWO \${TWO} gives four arguments" {
  run_lab "$ARGV" -e ONE=one -e 'TWO=two two' 'echo $ONE $TWO ${TWO}'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[one]${NL}[two]${NL}[two]${NL}[two two]" ]
}

@test "man page example: braces keep one argument, no braces split and drop an empty variable" {
  run_lab "$ARGV" -e ONE=one -e "TWO='two two' too" -e THREE= '/bin/echo ${ONE} ${TWO} ${THREE}'
  [ "$status" -eq 0 ]
  [ "$output" = "[/bin/echo]${NL}[one]${NL}['two two' too]${NL}[]" ]
  run_lab "$ARGV" -e ONE=one -e "TWO='two two' too" -e THREE= '/bin/echo $ONE $TWO $THREE'
  [ "$status" -eq 0 ]
  [ "$output" = "[/bin/echo]${NL}[one]${NL}[two two]${NL}[too]" ]
}

@test "man page example: the : prefix disables substitution, - and + are reported" {
  run_lab "$ARGV" -e USER=u ':echo $USER'
  [ "$status" -eq 0 ]
  [ "$output" = "prefix=:${NL}[echo]${NL}[\$USER]" ]
  run_lab "$ARGV" -e TEST=t '-false'
  [ "$status" -eq 0 ]
  [ "$output" = "prefix=-${NL}[false]" ]
  run_lab "$ARGV" -e TEST=t '+:@true $TEST'
  [ "$status" -eq 0 ]
  [ "$output" = "prefix=+:@${NL}[true]${NL}[\$TEST]" ]
}

@test "man page example: shell metacharacters are plain arguments and \; is a semicolon argument" {
  run_lab "$ARGV" 'echo / >/dev/null & \; ls'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[/]${NL}[>/dev/null]${NL}[&]${NL}[;]${NL}[ls]" ]
}

@test "a pipe is an argument, so a pipeline needs an explicit sh -c" {
  run_lab "$ARGV" 'dmesg | tac'
  [ "$status" -eq 0 ]
  [ "$output" = "[dmesg]${NL}[|]${NL}[tac]" ]
  run_lab "$ARGV" "sh -c 'dmesg | tac'"
  [ "$status" -eq 0 ]
  [ "$output" = "[sh]${NL}[-c]${NL}[dmesg | tac]" ]
}

@test "double quotes do not stop splitting: \"\$A\" is two arguments where a shell gives one" {
  run_lab "$ARGV" -e 'A=x y' 'echo "$A"'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[x]${NL}[y]" ]
  run_lab_c 'A="x y"; printf "[%s]\n" "$A"'
  [ "$status" -eq 0 ]
  [ "$output" = "[x y]" ]
}

@test "\${A} keeps the whole value as one argument, quoted or not" {
  run_lab "$ARGV" -e 'A=x y' 'echo ${A} "${A}"'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[x y]${NL}[x y]" ]
}

@test "\$\$ is one dollar sign and a dollar in any other position stays literal" {
  run_lab "$ARGV" -e HOME=/h 'echo $$ a$$b x$HOME ${HOME}x'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[\$]${NL}[a\$b]${NL}[x\$HOME]${NL}[/hx]" ]
}

@test "a word that is a lone dollar sign is dropped, as replace_env_argv() treats it as a variable with an empty name" {
  run_lab "$ARGV" 'echo $ x'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[x]" ]
}

@test "an unset variable vanishes as a whole word and is empty inside a word" {
  run_lab "$ARGV" 'echo $NOPE x${NOPE}y'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[xy]" ]
}

@test "a later -e assignment wins, as a later Environment= setting does" {
  run_lab "$ARGV" -e V=old -e V=new 'echo ${V}'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[new]" ]
}

@test "an empty quoted word is kept as an empty argument" {
  run_lab "$ARGV" 'echo "" x'
  [ "$status" -eq 0 ]
  [ "$output" = "[echo]${NL}[]${NL}[x]" ]
}
