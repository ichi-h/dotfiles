#!/bin/sh
# Exercise the shipped hook with the real PHP parser and fixture occ/DB.
set -eu
hook=$(dirname "$0")/../chart/files/upgrade.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
sed 's|^cd /var/www/html$|cd "$TEST_ROOT"|' "$hook" > "$t/hook"
export TEST_ROOT="$t"
cd "$t"
mkdir lib
cat > lib/base.php <<'PHP'
<?php namespace OCP;
class Server {
    static function get($id) { return new self; }
    function executeQuery($sql) {
        if (getenv('CASE_NAME') === 'db-error') throw new \RuntimeException('DB unavailable');
        return $this;
    }
    function fetchOne() { return 1; }
}
PHP
cat > occ <<'PHP'
<?php
$case = getenv('CASE_NAME');
if ($argv[1] === 'upgrade') {
    touch('attempted');
    exit($case === 'upgrade-error' ? 1 : 0);
}
if ($case === 'status-error') exit(1);
if ($case === 'bad-json') { echo 'invalid'; exit; }
echo json_encode(['installed' => true, 'maintenance' => false,
    'needsDbUpgrade' => $case === 'still-pending' ||
        (in_array($case, ['upgrade', 'upgrade-error']) && !file_exists('attempted'))]);
PHP
for CASE_NAME in ready upgrade db-error upgrade-error status-error bad-json still-pending; do
    export CASE_NAME
    rm -f attempted
    rc=0
    sh hook || rc=$?
    case "$CASE_NAME" in
        ready|upgrade) test "$rc" -eq 0 ;;
        *) test "$rc" -ne 0 ;;
    esac
    case "$CASE_NAME" in
        upgrade|upgrade-error|still-pending) test -f attempted ;;
        *) test ! -f attempted ;;
    esac
    echo "PASS: $CASE_NAME"
done
