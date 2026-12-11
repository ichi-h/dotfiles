#!/bin/sh
set -eu
cd /var/www/html

upgrade_state() {
    json=$(php occ status --output=json) || return 1
    printf '%s' "$json" | php -r '
        $s = json_decode(stream_get_contents(STDIN), true, 512, JSON_THROW_ON_ERROR);
        if (($s["installed"] ?? null) !== true || ($s["maintenance"] ?? null) !== false
            || !is_bool($s["needsDbUpgrade"] ?? null)) {
            fwrite(STDERR, "Expected an installed instance outside maintenance mode with a valid upgrade status.\n");
            exit(1);
        }
        echo $s["needsDbUpgrade"] ? "upgrade" : "ready";
    '
}

state=$(upgrade_state)
# Status alone is not a DB connectivity check.
php -r 'define("OC_CONSOLE", true); require "lib/base.php";
    \OCP\Server::get(\OCP\IDBConnection::class)->executeQuery("SELECT 1")->fetchOne();'
if [ "$state" = upgrade ]; then
    php occ upgrade --no-interaction
    state=$(upgrade_state)
fi
if [ "$state" != ready ]; then
    echo "Database upgrade is still required; refusing to start Apache." >&2
    exit 1
fi
