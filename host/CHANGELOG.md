# Changelog of the Status Light Host

The version is `VERSION` in [src/inc/version.php](./src/inc/version.php), following [Semantic Versioning](https://semver.org/).

## 0.2.0 -- 2026-12-24

First version with a version number. Database schema: 2, **needs migration [002](./sql/migrations/002-meta.sql)**.

* Added `version.php`, returning the versions of the software and of the database schema. Requires the access token.
* Added the `meta` table, storing the schema version.

## Before 0.2.0

Unnumbered versions. Database schema: up to 1.

* `push.php`: sources push events into their signals, each with its own token.
* `view.php`: lists all signals with their current status, paged. Requires the access token.
* `counts.php`: number of signals per status, freely accessible.
* Up to two timeouts per signal, changing its status when no events arrive.
* Retention per signal: maximum age, maximum number, and minimum number of events to keep.
* Configurable table prefix, separate read-only and read-write database logins, optional SSL.
