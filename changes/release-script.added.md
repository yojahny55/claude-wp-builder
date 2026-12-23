- **`bin/release.sh X.Y.Z` prepares the files of a release.** The four version references, the
  changelog block and the gates were separate steps by hand, and a missed one only showed when a
  gate went red. The script checks the branch, the tree, the version and the fragments before it
  writes anything, and prints what is left. It leaves the `BACKLOG.md` reconciliation to a person
  and says when it is pending, also on a second release of the same day, which the date gate
  cannot tell. It never commits, pushes, tags or publishes.
