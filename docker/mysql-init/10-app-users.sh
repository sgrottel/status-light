#!/bin/sh
# Creates the database users the PHP code uses, mirroring the web hoster's logins:
#   MYSQL_WRITE_USER  read-write: SELECT, INSERT, UPDATE, DELETE   (push.php)
#   MYSQL_READ_USER   read-only:  SELECT                           (view.php, counts.php)
# MYSQL_USER (created by the image) has all rights on the database and takes the admin role:
# creating tables and resetting test data.
#
# The image runs this automatically only when it initializes an empty dbdata directory.
# For an existing database, run it once by hand (it can be repeated safely):
#   docker exec sgr-statuslight-mysql sh /docker-entrypoint-initdb.d/10-app-users.sh
set -e

mariadb --protocol=socket -uroot -p"$MYSQL_ROOT_PASSWORD" <<EOSQL
CREATE USER IF NOT EXISTS '$MYSQL_WRITE_USER'@'%' IDENTIFIED BY '$MYSQL_WRITE_PASSWORD';
ALTER USER '$MYSQL_WRITE_USER'@'%' IDENTIFIED BY '$MYSQL_WRITE_PASSWORD';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM '$MYSQL_WRITE_USER'@'%';
GRANT SELECT, INSERT, UPDATE, DELETE ON \`$MYSQL_DATABASE\`.* TO '$MYSQL_WRITE_USER'@'%';

CREATE USER IF NOT EXISTS '$MYSQL_READ_USER'@'%' IDENTIFIED BY '$MYSQL_READ_PASSWORD';
ALTER USER '$MYSQL_READ_USER'@'%' IDENTIFIED BY '$MYSQL_READ_PASSWORD';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM '$MYSQL_READ_USER'@'%';
GRANT SELECT ON \`$MYSQL_DATABASE\`.* TO '$MYSQL_READ_USER'@'%';
EOSQL
