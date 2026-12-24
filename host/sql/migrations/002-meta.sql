-- Migration 002: adds the meta table, which stores the schema version.
-- For tables created before the meta table was part of schema.sql. Keeps all data; can safely be run again.
-- Requires migration 001.
-- Table names contain a prefix placeholder: render with render.ps1 before running, see ../README.md.

CREATE TABLE IF NOT EXISTS {prefix}meta (
  name   VARCHAR(64)  NOT NULL,
  value  VARCHAR(255) NOT NULL,
  PRIMARY KEY (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- IGNORE: keeps the version if a later migration has already raised it
INSERT IGNORE INTO {prefix}meta (name, value) VALUES ('schema_version', '2');
