# Security and privacy

The app reads local conversation logs. They may contain prompts, project
paths, source code and credentials. Treat them as private.

Please use GitHub's private vulnerability reporting feature for security
issues. If the feature is unavailable, contact the maintainer privately.
Never include actual logs, secrets, account details, unredacted screenshots
or private CSV exports. A minimal, synthetic example is preferable.

## Trust boundaries

- The collector reads usage fields from local JSONL and SQLite files. It
  opens SQLite databases in read-only mode. It never evaluates log contents.
- The worker retains normalized events and deduplication identifiers in
  memory until the app quits. It sends aggregates to the UI over a pipe.
- The app uses a local Python interpreter in isolated mode. Use a trusted
  Python installation and build from a checkout you control.
- Settings store display preferences locally. CSV export writes only to the
  chosen destination. The app has no analytics, update server or login.
  Opening a source link in Settings uses your default browser.
- Unknown model identifiers use generic display labels. Usage estimates
  can still reveal work patterns. Review any data you plan to share.
