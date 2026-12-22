- **The shell scripts pass shellcheck 0.12.** It reports `cp -r` as implementation-defined, so the
  lint check failed on machines with that version. The scripts use `cp -R`.
