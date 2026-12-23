- **`/wp-deploy` ships a local site to staging or production without shipping what the clone
  changed to be safe.** `/wp-clone` turns indexing and the payment gateways off and captures all
  mail, `/wp-anonymize` replaces the customers, and a sync tool takes all of it for work: measured
  between two stores, one ordinary push left the target out of the search engines, with Stripe off,
  its mail captured and a customer renamed. `bin/deploy.mjs` checks the plan and refuses it. The
  command measures the target's key pages before and after, has the production host typed to
  confirm, stops on a regression with the rollback ready, and records each deploy outside the
  project. It pushes through EnvSync; other transports are measured, not driven.
