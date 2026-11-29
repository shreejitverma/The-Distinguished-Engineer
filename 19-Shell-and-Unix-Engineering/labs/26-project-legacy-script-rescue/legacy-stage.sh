#!/bin/sh
# shellcheck disable=SC2003,SC2030,SC2031,SC2035,SC2045,SC2086,SC2162,SC2164 # deliberately defective legacy fixture: each finding is a defect the rescue fixes
# stage.sh - stage the nightly *.txt reports and publish them (written 2009, never touched since)
SRC=$1
OUT=$2
STAGE_ROOT=${STAGE_ROOT:-${TMPDIR:-/tmp}}
LIMIT=${LIMIT:-1000}
STAGE=$STAGE_ROOT/stage.$$
mkdir $STAGE
cd $SRC
count=0
total=0
big=0
echo "staging in $STAGE"
for f in $(ls *.txt); do
  size=$(wc -c <$f)
  if [ $size -eq 0 ]; then
    echo skipping $f
    continue
  fi
  cp $f $STAGE/$f
  echo "$f $size" >>$STAGE/MANIFEST
  count=$(expr $count + 1)
  total=$(expr $total + $size)
done
cat $STAGE/MANIFEST | while read name size; do
  echo "  $name $size"
  if [ $size -gt $LIMIT ]; then
    big=$(expr $big + 1)
  fi
done
echo "$big large files"
echo "staged $count files, $total bytes"
cp $STAGE/* $OUT
cd $STAGE
rm -rf *
rmdir $STAGE
exit 0
