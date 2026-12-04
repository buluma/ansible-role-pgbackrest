#!/bin/sh
set -eu

work_dir=$(mktemp -d)
restore_dir="$work_dir/restore"
cron_service=${1:?Expected the cron service name}
if ! pg_ctl=$(command -v pg_ctl); then
    pg_ctl="/usr/lib/postgresql/$(psql -XAtqc 'SHOW server_version_num' | cut -c1-2)/bin/pg_ctl"
fi
cleanup() {
    result=$?
    if [ "$result" -ne 0 ] && [ -f "$work_dir/postgresql.log" ]; then
        cat "$work_dir/postgresql.log" >&2
    fi
    if [ -f "$restore_dir/postmaster.pid" ]; then
        "$pg_ctl" -D "$restore_dir" -m fast -w stop
    fi
    rm -rf -- "$work_dir"
}
trap cleanup EXIT

backrest() {
    pgbackrest --config=/etc/pgbackrest-buluma.conf --stanza=main "$@"
}

systemctl is-active --quiet "$cron_service"
grep -Fxq '0 2 * * 0 postgres /usr/bin/pgbackrest --config=/etc/pgbackrest-buluma.conf --stanza=main --type=full backup' /etc/cron.d/pgbackrest-buluma
grep -Fxq '0 2 * * 1-6 postgres /usr/bin/pgbackrest --config=/etc/pgbackrest-buluma.conf --stanza=main --type=diff backup' /etc/cron.d/pgbackrest-buluma

psql -X -v ON_ERROR_STOP=1 -qc 'SET client_min_messages = warning; CREATE TABLE IF NOT EXISTS pitr_test (id integer PRIMARY KEY); TRUNCATE pitr_test'
backrest check
backrest --type=full backup
backrest --type=diff backup
backrest --output=json info | python3 -c '
import json
import sys

stanza, = json.load(sys.stdin)
assert [backup["type"] for backup in stanza["backup"]][-2:] == ["full", "diff"], stanza["backup"]
'
psql -X -v ON_ERROR_STOP=1 -qc 'INSERT INTO pitr_test VALUES (1)'
target=$(psql -XAtqc 'SELECT clock_timestamp()')
psql -X -v ON_ERROR_STOP=1 -qc 'INSERT INTO pitr_test VALUES (2)'
backrest check

mkdir -m 700 "$restore_dir"
backrest --pg1-path="$restore_dir" --type=time --target="$target" --target-action=promote --archive-mode=off restore
cat > "$restore_dir/postgresql.conf" <<CONFIG
listen_addresses = ''
unix_socket_directories = '$work_dir'
port = 55432
CONFIG
printf 'local all all peer\n' > "$restore_dir/pg_hba.conf"
"$pg_ctl" -D "$restore_dir" -l "$work_dir/postgresql.log" -w start
restored_psql() {
    psql -XAtq -h "$work_dir" -p 55432 "$@"
}

# pg_ctl can return once a hot standby accepts connections, before it promotes.
for attempt in $(seq 1 30); do
    [ "$(restored_psql -c 'SELECT pg_is_in_recovery()')" = "f" ] && break
    sleep 1
done
test "$(restored_psql -c 'SELECT pg_is_in_recovery()')" = "f"
source_rows=$(psql -XAtqc 'SELECT id FROM pitr_test ORDER BY id')
restored_rows=$(restored_psql -c 'SELECT id FROM pitr_test ORDER BY id')
test "$source_rows" = "$(printf '1\n2')"
if [ "$restored_rows" != "1" ]; then
    printf 'Expected only row 1 after recovery, got <%s>\n' "$restored_rows" >&2
    exit 1
fi

backrest --type=full backup
backrest --type=full backup
backrest --output=json info | python3 -c '
import json
import sys

stanza, = json.load(sys.stdin)
assert stanza["status"]["code"] == 0, stanza["status"]
assert [backup["type"] for backup in stanza["backup"]] == ["full", "full"], stanza["backup"]
'
