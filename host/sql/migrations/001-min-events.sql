-- Migration 001: adds min_events, the number of newest events each signal always keeps.
-- For tables created before min_events was part of schema.sql. Keeps all data; can safely be run again.
-- Run before uploading the push.php that uses the column; the previous push.php works with it, too.
-- Table names contain a prefix placeholder: render with render.ps1 before running, see ../README.md.

ALTER TABLE {prefix}signals
  ADD COLUMN IF NOT EXISTS min_events INT UNSIGNED NOT NULL DEFAULT 10
    COMMENT 'newest events to always keep' AFTER max_events;
