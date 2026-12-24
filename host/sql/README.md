# Status Light Database

Database schema of the Status Light™ host, for MariaDB 10.11.

[schema.sql](./schema.sql) creates three tables:

* `{prefix}signals` -- one row per signal: its configuration, its timeout rules, and the latest pushed status.
* `{prefix}events` -- history of all events pushed by the sources. Old events can be deleted to limit storage.
* `{prefix}meta` -- facts about the database itself: `schema_version`, see [Migrations](#migrations).

All `DATETIME` values are UTC.
Status values are `0` black, `1` grey, `2` green, `3` yellow, `4` red.

All SQL in this directory uses the placeholder `{prefix}` for the table name prefix, see [Table Prefix](#table-prefix).

## Adding a Signal

```sql
INSERT INTO {prefix}signals
  (slug, name, description, push_token_hash,
   timeout1_s, timeout1_status, timeout2_s, timeout2_status)
VALUES
  ('nas-backup', 'NAS Backup', 'Nightly backup job of the NAS',
   SHA2('the-secret-push-token', 256),
   93600, 3, 180000, 4);
```

* `slug` -- unique identifier of the signal, used in URLs. Up to 64 characters.
* `name` -- human-readable display name. Up to 128 characters.
* `description` -- optional free text, or `NULL`.
* `push_token_hash` -- SHA-256 hash (64 hex characters) of the secret token the source uses to push events.
  The token itself is not stored; give it to the source only.
* `timeout1_s`, `timeout1_status` -- when no event arrives for `timeout1_s` seconds, the signal shows `timeout1_status`.
  Here: after 26 hours without a backup report, the signal turns yellow.
  Both are `NULL` to disable the timeout.
* `timeout2_s`, `timeout2_status` -- a second, longer timeout. `timeout2_s` must be greater than `timeout1_s`, and requires `timeout1_s` to be set.
  Here: after 50 hours, the signal turns red.
* `retention_s` -- events older than this many seconds are deleted. Defaults to `2419200` (4 weeks).
* `max_events` -- at most this many of the signal's newest events are kept. Defaults to `1000`:
  a bit more than 4 weeks of one event per hour (28 × 24 = 672), so for an hourly source `retention_s` applies first.
  A source pushing more often, e.g. every 5 minutes, reaches `max_events` first (after about 3.5 days).
  Either value can be `NULL` for no limit.
* `min_events` -- this many of the signal's newest events are always kept, even if `retention_s` or `max_events` would delete them.
  Defaults to `10`, so rarely reporting signals keep some history. `0` to disable.

Old events are deleted whenever the signal receives a new event (see [../src/push.php](../src/push.php)).
A signal that no longer receives events keeps all events it had after its last push.

`last_status` and `last_event_at` are left at their defaults (`0` and `NULL`): the signal shows black until its source pushes the first event.

## Migrations

[schema.sql](./schema.sql) is for new installations and always up to date.
Existing tables are updated with the scripts in [migrations](./migrations), in the order of their names.
They keep all data. Back up the tables first anyway, e.g. with phpMyAdmin's export.

| Script | Change |
|--------|--------|
| [001-min-events.sql](./migrations/001-min-events.sql) | adds `min_events` to the signals table |
| [002-meta.sql](./migrations/002-meta.sql) | adds the `meta` table with the schema version |

The schema version is the number of the last applied migration. It is stored in the database:

```sql
SELECT value FROM {prefix}meta WHERE name = 'schema_version';
```

If the `meta` table does not exist, the version is older than 2.
[../src/version.php](../src/version.php) returns this version together with the one the code needs.

A new migration has to:

* end with `UPDATE {prefix}meta SET value = '<number>' WHERE name = 'schema_version';`
* be included in [schema.sql](./schema.sql), together with the new schema version there
* raise `SCHEMA_VERSION` in [../src/inc/version.php](../src/inc/version.php)

Run a migration **before** uploading the PHP code that needs it, using the admin login:

```powershell
# local database
.\host\sql\render.ps1 .\host\sql\migrations\002-meta.sql | docker exec -i sgr-statuslight-mysql mariadb -usgrdbuser -psgrdbpassword statuslight

# production: print the SQL to paste into phpMyAdmin; use the production table prefix
.\host\sql\render.ps1 .\host\sql\migrations\002-meta.sql -Prefix sl_
```

## Table Prefix

All table names start with a configurable prefix, so several applications can share one database.
The prefix is set as `table_prefix` in [../src/inc/config.php](../src/inc/config.example.php) (default `sl_`), and is used by the PHP code.

The SQL scripts here contain the placeholder `{prefix}` instead.
[render.ps1](./render.ps1) replaces it and prints SQL ready to run:

```
.\render.ps1 [[-Path] <file.sql>] [-Prefix <prefix>] [-Config <config.php>]
```

Without `-Prefix`, it reads `table_prefix` from `../src/inc/config.php`.
Without `-Path`, it reads the SQL from the pipeline.
It works with PowerShell 7 and Windows PowerShell 5.1.
Use PowerShell 7 for the piping and redirection examples: Windows PowerShell 5.1 does not keep UTF-8 there (it writes `>` files as UTF-16 and pipes text to programs as ASCII).

Creating or changing tables needs the database's admin login, both locally (`sgrdbuser`) and on the web hoster.
The PHP code only has read-write and read-only logins, which cannot change tables (see [../../docker/README.md](../../docker/README.md#database-logins)).

Examples, from the repository root, with the [docker setup](../../docker/README.md) running:

```powershell
# create the tables in the local database
.\host\sql\render.ps1 .\host\sql\schema.sql | docker exec -i sgr-statuslight-mysql mariadb -usgrdbuser -psgrdbpassword statuslight

# render with another prefix, e.g. for the production database, to paste into phpMyAdmin
.\host\sql\render.ps1 .\host\sql\schema.sql -Prefix abc_ > schema-abc.sql
```

The same prefix must be used for the PHP configuration and all SQL scripts.

## Automated Testing

[test-data.sql](./test-data.sql) resets the tables to a defined state, with three signals and a couple of events.
All times are relative to the current time, so the timeout rules always give the same results.
It deletes all signals and events: run it on test databases only!

```powershell
.\host\sql\render.ps1 .\host\sql\test-data.sql | docker exec -i sgr-statuslight-mysql mariadb -usgrdbuser -psgrdbpassword statuslight
```

The push tokens of the test signals are `test-token-server`, `test-token-backup` and `test-token-sensor`.
