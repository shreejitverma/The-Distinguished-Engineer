# csh side, case 4: a quoted here-document delimiter must be repeated, quotes included, on the closing line.
cat << 'EOF'
v=$v
'EOF'
echo after
