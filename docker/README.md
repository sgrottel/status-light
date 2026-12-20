# Status Light Test Docker

You can use this docker setup to develop and locally test the web service.

Before the first start, copy [../host/src/inc/config.example.php](../host/src/inc/config.example.php) to `config.php` in the same directory.
Its values already match this docker setup.

Execute the following commands in this directory, where [docker-compose.yaml](./docker-compose.yaml) is stored.

Start Backend:
`docker compose up -d`

Stop Backend:
`docker compose down`

Access Webserver (serves [../host/src](../host/src)):
http://localhost:48100/

Access PhpMyAdmin:
http://localhost:48180/

Database files are stored in `dbdata/`, logs in `dblog/`. Both are git-ignored.
Delete `dbdata/` to start over with a clean database.

## Database Logins

Like the production web hoster, the database has separate logins, all defined in [.env](./.env):

| Login | `.env` | Rights | Used by |
|-------|--------|--------|---------|
| admin | `MYSQL_USER` | all rights on the database | you, for creating tables (see [../host/sql/README.md](../host/sql/README.md)), and the tests for resetting test data |
| read-write | `MYSQL_WRITE_USER` | `SELECT`, `INSERT`, `UPDATE`, `DELETE` | `push.php` |
| read-only | `MYSQL_READ_USER` | `SELECT` | `view.php`, `counts.php` |

The read-write and read-only logins are created by [mysql-init/10-app-users.sh](./mysql-init/10-app-users.sh)
when the database is initialized, i.e. on the first start with an empty `dbdata/`.
For a database created before this script existed, run it once by hand:

```powershell
docker exec sgr-statuslight-mysql sh /docker-entrypoint-initdb.d/10-app-users.sh
```
