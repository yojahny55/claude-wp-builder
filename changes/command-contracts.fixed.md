- **Commands no longer contradict the agents they dispatch.** `/wp-yolo` ran `/wp-polish` over the
  built site, a command that only rewrites demo HTML; it now sweeps the leftovers itself. A CPT
  teaser that belongs to an inner page is placed there and not on the home page (`/wp-cpt
  --no-inject`). Section and settings fields follow one language rule: the primary language has no
  suffix, posts have no variants under Polylang, options always keep them. `/wp-init` converts a demo
  in place, with a backup, instead of into a file nothing reads. `/wp-init` and `/wp-woo-setup` may
  dispatch the agents they name.
