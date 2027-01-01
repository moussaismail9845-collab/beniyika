#!/usr/bin/env bash
# Run from the application root. The sourced test creates its OWN disposable
# PostgreSQL cluster and shuts it down with the inherited EXIT trap.
set -euo pipefail
source database_review/check_intake.sh
test -f "$PGHOST/db/PG_VERSION"
w=00000000-0000-0000-0000-000000000010
debt=00000000-0000-0000-0000-000000009999
owner="set role authenticated; set request.jwt.claim.sub='00000000-0000-0000-0000-000000000002';"
psql -X -v ON_ERROR_STOP=1 -c "insert into public.wash_tickets(id,wash_id,price,plate_number,status,payment_status,payment_method,completed_at) values('$debt','$w',129.95,'06SET999','delivered','unpaid','debt',now()-interval '1 day')"
collect="update public.wash_tickets set payment_status='paid',payment_method='cash' where id='$debt' and wash_id='$w' and payment_status='unpaid' and payment_method='debt' returning id"
psql -X -v ON_ERROR_STOP=1 -c "begin; $owner $collect; select pg_sleep(3); commit" >"$PGHOST/one" &
pid=$!
sleep 1
psql -X -v ON_ERROR_STOP=1 -c "$owner $collect" >"$PGHOST/two"
wait "$pid"
grep 'UPDATE 1' "$PGHOST/one"
grep 'UPDATE 0' "$PGHOST/two"
echo 'PASS two simultaneous attempts to collect the same debt, one persisted'
close="insert into public.daily_closings values('$w',(now() at time zone 'Europe/Istanbul')::date,now(),0,0,129.95,0,"
psql -X -v ON_ERROR_STOP=1 -c "begin; $owner insert into public.expenses(wash_id,title,amount) values('$w','Cleaner',9.95); select pg_sleep(3); commit" >"$PGHOST/expense" &
pid=$!
sleep 1
if psql -X -v ON_ERROR_STOP=1 -c "$owner ${close}0)" >"$PGHOST/close" 2>&1; then echo stale-close-accepted; exit 1; fi
wait "$pid"
grep CASH_CHANGED "$PGHOST/close"
psql -X -v ON_ERROR_STOP=1 -c "$owner ${close}9.95)"
test "$(psql -X -Atc "select count(*) from public.daily_closings where wash_id='$w' and cars_count=0 and total_cash-total_expenses=120")" = 1
echo 'PASS old debt collected today, stale close rejected, refreshed close accepted with 120 TRY net and zero new sales'
