- **SEO-073 also covers terms at the root of the site.** With `/beer/item/` under a `/port/` crumb the
  two paths share no first segment, and the check said nothing. It is now INFO, and only between
  branches that other pages confirm, so `/blog/post/` under a `/news/` crumb stays silent.
