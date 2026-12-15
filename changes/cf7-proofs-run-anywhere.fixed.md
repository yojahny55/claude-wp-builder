- **The Contact Form 7 proofs run on a theme the plugin did not write.** They read only
  `cf7/form-*.html`, died on an undefined function when the theme had no hidden-field helper,
  reported a relative privacy link and a blank last line as drift, and did not say when the site
  has no privacy page set. They now read every `cf7/*.html`, name the missing helper or page, and
  compare a relative link by its path.
