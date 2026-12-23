- **`image-gen.mjs plan --max-usd <n>` sets a ceiling on generated images.** The number is kept in
  the plan file: `plan` and `run` both exit 2 before any request when the estimate is over it.
  Unknown flags are now refused, so a mistyped ceiling cannot be ignored. The figures are
  estimates; a hard limit belongs in the provider's console.
