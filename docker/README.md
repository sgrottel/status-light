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
