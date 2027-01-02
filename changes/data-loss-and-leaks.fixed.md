- **Backups, restores and clones no longer lose data in silence.** `/wp-backup --uploads` follows
  symlinks: an `uploads` on shared storage was archived as a bare link, counted as zero files and
  called verified. `/wp-restore` works over a database that no longer answers, which its own "to go
  back" command could not: `--yes` accepts an unreadable `siteurl`, and the new `--no-pre-restore`
  skips a copy that cannot be made. An `uploads` symlink survives the restore. `/wp-clone` measures
  its destination with `bin/clone-destination.sh`; the old table count always failed and read as 0,
  so an occupied site was replaced without a backup or `--force`. A remote dump cut short is refused
  by its missing footer, since `gzip -t` passes on it.
- **`/wp-deploy` checks every repository it ships from.** A theme in its own repository was called
  clean while it held uncommitted work. The site's, the theme's and the parent theme's are all
  checked, and the record holds one commit for each.
- **`/wp-woo-setup --force` shows the plan it will apply.** The dry run did not receive `force`.
- **The production gate knows a host by all its spellings.** `shop.com.` and a name with `ñ` were
  taken for other hosts, and requests to production went out ungated.
