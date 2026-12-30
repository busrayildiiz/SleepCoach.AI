#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# No host port, cloud URL, real credential or persistent database volume.
db=$(docker run -d --rm --network none -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine)
trap 'docker stop -t 2 "$db" >/dev/null' EXIT
for _ in {1..60}; do
    if docker exec "$db" pg_isready -h 127.0.0.1 -U postgres >/dev/null; then break; fi
    sleep 1
done
sql() { docker exec -i "$db" psql -X -qAt -U postgres -v ON_ERROR_STOP=1 "$@"; }
sql < tests/local_auth.sql
for file in migrations/*.sql; do
    echo "Applying $file"
    sql < "$file"
done
sql < verify.sql
sql < tests/access.sql

# Two independent connections, same base revision. Keep the winning transaction
# open briefly so the other writer must recheck after acquiring the profile lock.
edit() {
    sql -v actor="00000000-0000-4000-8000-00000000000$1" -v minutes="$2" <<'SQL'
begin;
set local role authenticated;
set local request.jwt.claim.sub = :'actor';
select public.sc_apply('10000000-0000-4000-8000-000000000002', gen_random_uuid(),
    '20000000-0000-4000-8000-000000000001', 1,
    jsonb_build_object('kind','nap','time',800000000,'duration',:minutes,'isOngoing',false),
    (select membership_id from public.sc_profiles()
     where profile_id='10000000-0000-4000-8000-000000000002'));
select pg_sleep(0.5);
commit;
SQL
}
out=$(mktemp -d)
trap 'docker stop -t 2 "$db" >/dev/null; rm -f "$out/a" "$out/b"; rmdir "$out"' EXIT
edit 1 20 >"$out/a" 2>&1 & first=$!
edit 2 30 >"$out/b" 2>&1 & second=$!
wins=0
for process in "$first" "$second"; do
    if wait "$process"; then wins=$((wins + 1)); fi
done
if [[ "$wins" != 1 ]] || ! grep -q 'revision_conflict' "$out/a" "$out/b"; then
    cat "$out/a" "$out/b" >&2
    exit 1
fi
sql <<'SQL'
select verify((select revision = 2 from sleepcoach.observations)
    and (select count(*) = 2 from sleepcoach.receipts), 'two writers, one accepted revision');
delete from auth.users where id = '00000000-0000-4000-8000-000000000002';
select verify(not exists(select from sleepcoach.parents)
    and (select count(*) = 1 from sleepcoach.observations), 'removing parent account keeps family history');
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-4000-8000-000000000002';
select expect_error($q$select public.sc_snapshot('10000000-0000-4000-8000-000000000002')$q$,
    '42501', 'deleted parent session cannot read');
SQL
