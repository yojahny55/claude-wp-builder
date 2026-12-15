- **The SEO audit reads the head of every sitemap URL.** New `bin/head-sweep.mjs` fetches each
  one (at most 4 in flight) and measures the served title, description and H1. SEO-023, SEO-035,
  SEO-036 and SEO-037 now come from it. They used to query posts and pages in the database, so
  they missed custom post types and archives, descriptions the SEO plugin fills from the
  excerpt, and the site name it appends to titles. Three checks are new: SEO-070 (title or
  description shared by two URLs), SEO-071 (the plugin's default "<Type> Archive" title) and
  SEO-072 (H1 missing, repeated, or shared by every page of a template).
