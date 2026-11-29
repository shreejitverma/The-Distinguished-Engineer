# csh side, case 8: a redirection inside the braces of an if condition.
if ( { echo inner-output > /dev/null } ) echo condition-true
