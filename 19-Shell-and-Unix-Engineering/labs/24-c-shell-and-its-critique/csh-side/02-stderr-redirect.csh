# csh side, case 2: >&2 names a file called 2, so a script cannot write to its own stderr.
set d = `mktemp -d`
cd $d
echo oops >&2
echo "files: `ls`"
echo "content of 2: `cat 2`"
cd /
rm -rf $d
