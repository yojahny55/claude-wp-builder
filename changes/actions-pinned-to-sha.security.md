- **Every GitHub Action is pinned to a commit SHA.** `autofix.yml` and `ocr-review.yml` still used
  tags such as `@v4` in jobs that hold a write token or an API key, and a tag can be moved.
  `tests/checks/autofix-guards.sh` now fails on a tag in any of the three workflows.
