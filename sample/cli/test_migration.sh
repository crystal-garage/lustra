#!/bin/sh

echo "DROP DATABASE IF EXISTS lustra_spec;" | psql -U postgres
echo "CREATE DATABASE lustra_spec;" | psql -U postgres

CMD="crystal run sample/cli/cli.cr -- lustra --verbose"

$CMD migrate # Go to the version 3

$CMD migrate status # Version 1,2,3 loaded
$CMD migrate set 2 # Go to the version 2

$CMD migrate status # Version 1,2 loaded
$CMD migrate set 3 # Go back to 3

$CMD migrate status # Version 1,2,3 loaded
$CMD migrate down 2 # Down the migration 2

$CMD migrate status # Version 1,3 loaded

$CMD migrate # Go to the version 3

$CMD migrate status # Version 1,2,3 loaded
$CMD migrate rollback # Rollback to 2

$CMD migrate status # Version 1,2 loaded

$CMD migrate down 1 # Remove 1
$CMD migrate rollback # Remove 2

$CMD migrate status # No version loaded
