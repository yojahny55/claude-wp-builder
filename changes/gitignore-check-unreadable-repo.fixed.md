- **`wp-config.mjs gitignore-check` no longer calls an unreadable repository "not a git work
  tree".** When git refused to answer (a tree owned by another user, a broken `.git`) it exited 0,
  so files with secrets went unreported. It now exits 1 and says why.
