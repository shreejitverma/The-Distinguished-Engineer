# Topologically sort the lab's prerequisite pairs when tsort is unavailable.
# A pair of identical names includes that script without adding a dependency.
function node(name) {
  if (!(name in index_of)) {
    index_of[name] = ++node_count
    names[node_count] = name
  }
  return index_of[name]
}

{
  from = node($1)
  to = node($2)
  if (from != to) {
    successors[from] = successors[from] " " to
    incoming[to]++
  }
}

END {
  for (i = 1; i <= node_count; i++)
    if (!incoming[i])
      queue[++tail] = i

  for (head = 1; head <= tail; head++) {
    count = split(substr(successors[queue[head]], 2), children, " ")
    for (i = 1; i <= count; i++)
      if (--incoming[children[i]] == 0)
        queue[++tail] = children[i]
  }

  if (tail < node_count)
    exit 1
  for (i = 1; i <= tail; i++)
    print names[queue[i]]
}
