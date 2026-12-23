- **`ssl-generate` signs with `mkcert` when the user already has it.** Every local site got a
  self-signed certificate, so the browser stopped at a warning on each one, even on a machine whose
  `mkcert` CA was already trusted. The certificate now comes from that CA, the one of the user who
  called `sudo` and not root's, at the same paths, and `--json` names the `issuer`. With no
  `mkcert`, no CA, a CA the system does not trust or an error, it is `openssl` as before. The plugin never installs `mkcert` or runs
  `mkcert -install`.
