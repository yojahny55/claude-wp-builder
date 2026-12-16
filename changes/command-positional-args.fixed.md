- **A command given arguments no longer breaks its own shell calls.** Claude Code replaces `$1`,
  `$2`... in a command's text with the words typed after it, so `/wp-audit` with flags ran
  `node "--report/bin/wp-config.mjs" validate "--out"` and stopped at the manifest gate. Every
  command that calls `bash -c '... "$1" ...'` had the defect. They now write `${1}`, which bash
  reads the same and Claude Code leaves alone.
