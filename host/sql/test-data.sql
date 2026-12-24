-- Status Light test data: resets the tables to a defined state.
-- Deletes all signals and events: run on test databases only!
-- Table names contain a prefix placeholder: render with render.ps1 before running, see README.md.
-- All times are relative to the current time, so the timeout rules always give the same results.
-- Push tokens: test-token-server, test-token-backup, test-token-sensor

DELETE FROM {prefix}events;
DELETE FROM {prefix}signals;
ALTER TABLE {prefix}events AUTO_INCREMENT = 1;
ALTER TABLE {prefix}signals AUTO_INCREMENT = 1;

SET @now = UTC_TIMESTAMP(3);

INSERT INTO {prefix}signals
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

INSERT INTO {prefix}events (signal_id, status, message, received_at) VALUES
  (1, 2, NULL,                    @now - INTERVAL 15 MINUTE),
  (1, 4, 'Disk full',             @now - INTERVAL 10 MINUTE),
  (1, 2, NULL,                    @now - INTERVAL 5 MINUTE),
  (2, 2, 'Backup completed',      @now - INTERVAL 54 HOUR),
  (2, 2, 'Backup completed',      @now - INTERVAL 30 HOUR),
  (3, 2, NULL,                    @now - INTERVAL 1 HOUR),
  (3, 3, 'Temperature high: 31C', @now - INTERVAL 10 MINUTE);
