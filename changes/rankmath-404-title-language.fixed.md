- **The seeded Rank Math 404 title follows the site's primary language.** `/wp-audit` seeded
  `404_title` as the English "Page Not Found" on every site, so the 404 tab title of a site whose
  primary language is not English was in English. It is now seeded in the primary language, and the
  docs say its translation lives in Polylang string translations (Rank Math registers `404_title`
  there, group `rank-math`).
