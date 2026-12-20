# Status Light Database

Database schema of the Status Light™ host, for MariaDB 10.11.

[schema.sql](./schema.sql) creates two tables:

* `sl_signals` -- one row per signal: its configuration, its timeout rules, and the latest pushed status.
* `sl_events` -- history of all events pushed by the sources. Old events can be deleted to limit storage.

All `DATETIME` values are UTC.
Status values are `0` black, `1` grey, `2` green, `3` yellow, `4` red.

## Adding a Signal

```sql
INSERT INTO sl_signals
  (slug, name, description, push_token_hash, enabled,
   timeout1_s, timeout1_status, timeout2_s, timeout2_status)
VALUES
  ('nas-backup', 'NAS Backup', 'Nightly backup job of the NAS',
   SHA2('the-secret-push-token', 256), 1,
   93600, 3, 180000, 4);
```

* `slug` -- unique identifier of the signal, used in URLs. Up to 64 characters.
* `name` -- human-readable display name. Up to 128 characters.
* `description` -- optional free text, or `NULL`.
* `push_token_hash` -- SHA-256 hash (64 hex characters) of the secret token the source uses to push events.
  The token itself is not stored; give it to the source only.
* `enabled` -- `1` to include the signal in summaries, `0` to hide it. Defaults to `1`.
* `timeout1_s`, `timeout1_status` -- when no event arrives for `timeout1_s` seconds, the signal shows `timeout1_status`.
  Here: after 26 hours without a backup report, the signal turns yellow.
  Both are `NULL` to disable the timeout.
* `timeout2_s`, `timeout2_status` -- a second, longer timeout. `timeout2_s` must be greater than `timeout1_s`, and requires `timeout1_s` to be set.
  Here: after 50 hours, the signal turns red.

`last_status` and `last_event_at` are left at their defaults (`0` and `NULL`): the signal shows black until its source pushes the first event.

## Automated Testing

This resets the tables to a defined state.
All times are relative to the current time, so the timeout rules always give the same results.
It deletes all signals and events: run it on test databases only!

```sql
DELETE FROM sl_events;
DELETE FROM sl_signals;
ALTER TABLE sl_events AUTO_INCREMENT = 1;
ALTER TABLE sl_signals AUTO_INCREMENT = 1;

SET @now = UTC_TIMESTAMP(3);

INSERT INTO sl_signals
  (id, slug, name, description, push_token_hash,
   timeout1_s, timeout1_status, timeout2_s, timeout2_status,
   last_status, last_event_at)
VALUES
  -- regularly reporting, last event 5 minutes ago: effective status 2 (green)
  (1, 'test-server', 'Test Server', 'Reports every few minutes', SHA2('test-token-server', 256),
   3600, 3, 86400, 4,
   2, @now - INTERVAL 5 MINUTE),
  -- last event 30 hours ago, past timeout1: effective status 3 (yellow)
  (2, 'test-backup', 'Test Backup', 'Nightly job', SHA2('test-token-backup', 256),
   93600, 3, 180000, 4,
   2, @now - INTERVAL 30 HOUR),
  -- no timeouts, last event reported yellow: effective status 3 (yellow)
  (3, 'test-sensor', 'Test Sensor', NULL, SHA2('test-token-sensor', 256),
   NULL, NULL, NULL, NULL,
   3, @now - INTERVAL 10 MINUTE);

INSERT INTO sl_events (signal_id, status, message, received_at) VALUES
  (1, 2, NULL,                    @now - INTERVAL 15 MINUTE),
  (1, 4, 'Disk full',             @now - INTERVAL 10 MINUTE),
  (1, 2, NULL,                    @now - INTERVAL 5 MINUTE),
  (2, 2, 'Backup completed',      @now - INTERVAL 54 HOUR),
  (2, 2, 'Backup completed',      @now - INTERVAL 30 HOUR),
  (3, 2, NULL,                    @now - INTERVAL 1 HOUR),
  (3, 3, 'Temperature high: 31C', @now - INTERVAL 10 MINUTE);
```

The push tokens of the test signals are `test-token-server`, `test-token-backup` and `test-token-sensor`.
