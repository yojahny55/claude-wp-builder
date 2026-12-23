- **`wp-env-setup.sh doctor --domain=`.** When a local site did not open, the vhost, the
  certificate, the hosts entry and the PHP-FPM socket were each checked by hand, and `/wp-debug`
  only looked inside WordPress. `doctor` follows the web server's includes to the block that
  serves the domain, whatever its file is called, and checks what that block names. It needs no
  sudo and changes nothing. What only root can read is `unmeasured`, never a failure: exit `0`
  nothing failed, `1` a check failed, `2` something could not be measured. `/wp-debug` runs it on
  native sites that do not load.
