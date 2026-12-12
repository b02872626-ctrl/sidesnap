-- Every counter as one number per UTC day. Nothing about the person is stored:
-- no IPs, no user agents, no cookies, no IDs. `key` is only ever one of:
--   download: site | homebrew | update | other    (where the .dmg went)
--   check:    an app version such as 1.0.5         (the app's daily update check)
--   view:     ''                                   (a homepage visit)
--   ref:      a referring site's domain, or direct (for visits)
--   country:  a two-letter country code            (for visits, from Cloudflare)
CREATE TABLE IF NOT EXISTS counts (
  day   TEXT NOT NULL,             -- e.g. 2026-12-12 (UTC)
  kind  TEXT NOT NULL,
  key   TEXT NOT NULL DEFAULT '',
  count INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (day, kind, key)
);

-- Keep the site-download history counted so far.
INSERT OR IGNORE INTO counts (day, kind, key, count)
  SELECT day, 'download', 'site', count FROM downloads;
