#!/bin/sh

CMD="crystal run sample/cli/cli.cr -- lustra"

rm -r "./generated"
$CMD generate model -d "./generated" test
