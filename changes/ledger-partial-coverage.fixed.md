- **`--reconcile` closed findings nobody had looked at again.** One report listing a check in
  `checks_executed` was enough to resolve every open entry of that check. A shard that read part of
  the plugins therefore closed the findings of all of them: in one real audit, 19 of 34 re-read by
  hand were still there. Agents now return `paths_covered`, and an entry about a theme or plugin
  file closes only when a report that ran its check read that file. A path with no theme or plugin
  in it (`inc/x.php`) is looked up on disk, and stays open unless every place it can be was read;
  agents are now asked for the path from the site root. A shard that declares no paths
  closes no file, and the render says so. The report's comparison follows the same rule. Entries
  filed under a code before the catalog gave that code to another check are no longer closed or
  merged by the new check; `bin/lib/check-since.json` holds the day each id entered its catalog.
