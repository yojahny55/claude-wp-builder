- **`/wp-demo-verify --pages <glob>` walks only some pages of a directory.** Looking again at one
  fixed page meant walking the whole demo, or passing the file alone and getting its output in
  another folder. A glob that matches nothing is refused, and the output says how many of the
  pages were walked, so a partial walk does not read as a pass. The build gates never use it.
