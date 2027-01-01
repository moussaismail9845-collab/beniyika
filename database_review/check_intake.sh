#!/usr/bin/env bash
# Run from the source root only, with PostgreSQL 17 binaries on PATH.
# Always start a new local Unix socket cluster. No production URL or secret.
set -euo pipefail
unset PGSERVICE PGSERVICEFILE PGUSER PGPASSWORD PGHOSTADDR PGOPTIONS PGDATABASE
export PGHOST=$(mktemp -d /tmp/otowash-rehearsal.XXXXXXXX)
export PGDATABASE=postgres PGPORT=55490
echo "Local artifacts in $PGHOST"
initdb -D "$PGHOST/db" -A trust --no-locale --encoding=UTF8 > "$PGHOST/init.log"
pg_ctl -D "$PGHOST/db" -o "-k $PGHOST -p $PGPORT -h ''" -l "$PGHOST/server.log" start
trap 'pg_ctl -D "$PGHOST/db" stop' EXIT
psql -X -v ON_ERROR_STOP=1 -f database_review/subscription_fixture_regression.sql \
 -f supabase/migrations/20270101094522_simple_subscription_payments.sql \
 -f database_review/subscription_assertions_regression.sql \
 -f database_review/workflow_regression.sql
# Recreate the fixtures only in this disposable server for independent connections.
sed -e 's/^ROLLBACK;$/COMMIT;/' -e 's|^\\ir ../supabase/|\\i supabase/|' database_review/workflow_regression.sql |psql -X -v ON_ERROR_STOP=1
psql -X -v ON_ERROR_STOP=1 -f database_review/quick_intake_regression.sql
insert="set role authenticated; set request.jwt.claim.sub='00000000-0000-0000-0000-000000000004'; insert into public.wash_tickets(id,wash_id,plate_number,service_name,car_size,scheduled_time) values(gen_random_uuid(),'00000000-0000-0000-0000-000000000011','RACE','Basic','sedan',(((now() at time zone 'Europe/Istanbul')::date+2)+time '10:00') at time zone 'Europe/Istanbul')"
psql -X -v ON_ERROR_STOP=1 -c "begin; $insert; select pg_sleep(3); commit" >>$PGHOST/race.log &
pid=$!
sleep 1
if psql -X -v ON_ERROR_STOP=1 -c "${insert/RACE/RACE2}" >>$PGHOST/race.log 2>&1; then echo race-failure; exit 1; fi
wait "$pid"
grep VISIT_UNAVAILABLE $PGHOST/race.log
test "$(psql -X -Atc "select count(*) from public.wash_tickets where plate_number like 'RACE%' AND price=80")" = 1
echo 'PASS 2 sessions, capacity=1, one booking persisted' |tee -a $PGHOST/race.log
walk="set role authenticated; set request.jwt.claim.sub='00000000-0000-0000-0000-000000000002'; insert into public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price) values('00000000-0000-0000-0000-000000000011','waiting','34 ABC-987','Basic','sedan',80)"
psql -X -v ON_ERROR_STOP=1 -c "begin; $walk; select pg_sleep(2); commit" >>"$PGHOST/race.log" &
pid=$!
sleep 0.5
if psql -X -v ON_ERROR_STOP=1 -c "${walk/34 ABC-987/34abc987}" >>"$PGHOST/race.log" 2>&1; then echo duplicate; exit 1; fi
wait "$pid"
grep wash_active_normalized_plate "$PGHOST/race.log"
test "$(psql -X -Atc "select count(*) from public.wash_tickets where plate_number in ('34 ABC-987','34abc987')")" = 1
echo 'PASS two sessions and one active plate'
