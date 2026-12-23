- **SEC-051: vendor request handlers any account can call.** On an adopted site, pattern hits in
  read-only code are notes and not findings, and that rule also silenced real holes: AJAX actions of
  a theme's companion plugin that any customer of the store could call to change its settings. The new
  check asks who can call each handler and what it changes. `list-request-handlers.php` prints the
  handlers the site really registers, with every callback in order, so a module that is switched off
  or a guard in the child theme is not reported as a hole.
