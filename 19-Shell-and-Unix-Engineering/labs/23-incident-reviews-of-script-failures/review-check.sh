#!/bin/sh
# Lint a script-failure review for the properties that make its action items likely to work.
# usage: review-check.sh REVIEW.md
# Required sections: Summary, Impact, Timeline, Contributing factors, Detection, Action items.
# Each line under Action items reads:  - TYPE | OWNER | YYYY-MM-DD | TEXT
# TYPE is prevent, detect, mitigate, or process. At least one item must be prevent.
# Prints one FINDING line per problem and exits 1 if there is any.
file=${1:?usage: review-check.sh REVIEW.md}
[ -r "$file" ] || {
  echo "review-check: cannot read $file" >&2
  exit 2
}

findings=0
finding() {
  findings=$((findings + 1))
  printf 'FINDING %s\n' "$*"
}

# trim VALUE: strip leading and trailing spaces into the global t.
trim() {
  t=$1
  while :; do
    case $t in
      " "*) t=${t# } ;;
      *) break ;;
    esac
  done
  while :; do
    case $t in
      *" ") t=${t% } ;;
      *) break ;;
    esac
  done
}

seen='|'
section=
prevent=0
while IFS= read -r line; do
  lc=$(printf '%s' "$line" | tr '[:upper:]' '[:lower:]')
  case $lc in
    *"human error"* | *"operator error"* | *careless*)
      finding "blame-language: $line"
      ;;
    *) ;;
  esac
  case $line in
    "## "*)
      section=${line#"## "}
      seen="$seen$section|"
      continue
      ;;
    *) ;;
  esac
  [ "$section" = "Action items" ] || continue
  case $line in
    "- "*) ;;
    *) continue ;;
  esac
  item=${line#"- "}
  IFS='|' read -r type owner due text <<EOT
$item
EOT
  trim "$type"
  type=$t
  trim "$owner"
  owner=$t
  trim "$due"
  due=$t
  trim "$text"
  text=$t
  case $type in
    prevent) prevent=$((prevent + 1)) ;;
    detect | mitigate | process) ;;
    *) finding "bad-type: $type" ;;
  esac
  [ -n "$owner" ] || finding "no-owner: $item"
  case $due in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
    *) finding "bad-due-date: $item" ;;
  esac
  [ -n "$text" ] || finding "no-text: $item"
  lc=$(printf '%s' "$text" | tr '[:upper:]' '[:lower:]')
  case $lc in
    *"be more careful"* | *"be careful"* | *"pay attention"* | *"more training"* | *"remind everyone"*)
      finding "vigilance-item: $text"
      ;;
    *) ;;
  esac
done <"$file"

for want in "Summary" "Impact" "Timeline" "Contributing factors" "Detection" "Action items"; do
  case $seen in
    *"|$want|"*) ;;
    *) finding "missing-section: $want" ;;
  esac
done
[ "$prevent" -gt 0 ] || finding "no-prevent-item: no action item has type prevent"

if [ "$findings" -gt 0 ]; then
  echo "review-check: $findings finding(s)"
  exit 1
fi
echo "review-check: ok"
