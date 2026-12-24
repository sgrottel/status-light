<?php
/*
 * Versions of the Status Light host. See host/CHANGELOG.md on when to change them.
 */

declare(strict_types=1);

/** Version of the host software, https://semver.org/ */
const VERSION = '0.2.0';

/** Database schema version this code needs: the number of the last migration in host/sql/migrations */
const SCHEMA_VERSION = 2;
