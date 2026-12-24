-- Status Light database schema
-- Target: MariaDB 10.11, InnoDB, utf8mb4
-- Table names contain a prefix placeholder: render with render.ps1 before running, see README.md.
-- All DATETIME values are UTC.
-- Status values: 0 black, 1 grey, 2 green, 3 yellow, 4 red

-- One signal per source: its configuration plus the latest known state
CREATE TABLE {prefix}signals (
  id               INT UNSIGNED     NOT NULL AUTO_INCREMENT,
  slug             VARCHAR(64)      NOT NULL,
  name             VARCHAR(128)     NOT NULL,
  description      TEXT             NULL,
  push_token_hash  CHAR(64)         NOT NULL COMMENT 'SHA-256 of the push token',

  -- staleness rules: after timeoutN without events, the signal switches to timeoutN_status
  timeout1_s       INT UNSIGNED     NULL COMMENT 'seconds since last event',
  timeout1_status  TINYINT UNSIGNED NULL,
  timeout2_s       INT UNSIGNED     NULL COMMENT 'seconds since last event, > timeout1_s',
  timeout2_status  TINYINT UNSIGNED NULL,

  -- retention of the signal's events in {prefix}events; NULL = no limit; min_events has priority
  retention_s      INT UNSIGNED     NULL DEFAULT 2419200 COMMENT 'seconds to keep events; default 4 weeks',
  max_events       INT UNSIGNED     NULL DEFAULT 1000 COMMENT 'events to keep at most',
  min_events       INT UNSIGNED     NOT NULL DEFAULT 10 COMMENT 'newest events to always keep',

  -- latest state, denormalized from {prefix}events
  last_status      TINYINT UNSIGNED NOT NULL DEFAULT 0,
  last_event_at    DATETIME(3)      NULL COMMENT 'UTC',

  PRIMARY KEY (id),
  UNIQUE KEY uq_signal_slug (slug),
  CONSTRAINT ck_last_status CHECK (last_status BETWEEN 0 AND 4),
  CONSTRAINT ck_timeout1 CHECK ((timeout1_s IS NULL) = (timeout1_status IS NULL)
                                AND (timeout1_status IS NULL OR timeout1_status BETWEEN 0 AND 4)),
  CONSTRAINT ck_timeout2 CHECK ((timeout2_s IS NULL) = (timeout2_status IS NULL)
                                AND (timeout2_status IS NULL OR timeout2_status BETWEEN 0 AND 4)
                                AND (timeout2_s IS NULL OR (timeout1_s IS NOT NULL AND timeout2_s > timeout1_s))),
  CONSTRAINT ck_retention CHECK ((retention_s IS NULL OR retention_s > 0) AND (max_events IS NULL OR max_events > 0))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- History of pushed events (pruned per signal, see retention_s, max_events and min_events)
CREATE TABLE {prefix}events (
  id           BIGINT UNSIGNED  NOT NULL AUTO_INCREMENT,
  signal_id    INT UNSIGNED     NOT NULL,
  status       TINYINT UNSIGNED NOT NULL,
  message      TEXT             NULL,
  received_at  DATETIME(3)      NOT NULL COMMENT 'UTC, set by server',
  PRIMARY KEY (id),
  KEY ix_event_signal_time (signal_id, received_at),  -- foreign key, per-signal history
  KEY ix_event_time (received_at),                    -- retention cleanup
  CONSTRAINT {prefix}fk_event_signal FOREIGN KEY (signal_id) REFERENCES {prefix}signals (id) ON DELETE CASCADE,
  CONSTRAINT ck_event_status CHECK (status BETWEEN 0 AND 4)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- Facts about the database itself
CREATE TABLE {prefix}meta (
  name   VARCHAR(64)  NOT NULL,
  value  VARCHAR(255) NOT NULL,
  PRIMARY KEY (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- Number of the last migration included in this file, see README.md
INSERT INTO {prefix}meta (name, value) VALUES ('schema_version', '2');
