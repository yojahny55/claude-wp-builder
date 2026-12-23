- **The CSS lints no longer lose rules after a glob.** The reader they share blanked comments before
  strings, so `@source "../inc/*.php"` opened a comment that ran to the next `*/`, and every rule in
  between went unchecked in silence.
