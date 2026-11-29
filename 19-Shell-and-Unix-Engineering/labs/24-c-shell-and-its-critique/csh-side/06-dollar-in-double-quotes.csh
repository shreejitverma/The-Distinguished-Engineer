# csh side, case 6: a dollar sign cannot be escaped inside double quotes.
set foo = "cost is \$5 and home is $HOME"
echo $foo
