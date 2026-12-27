# Manual review: feature stages 1–6

## Checks performed

- Reviewed each stage diff and commit in sequence; `git diff --check HEAD~6..HEAD` passed.
- Confirmed these six commits do not change `sql/` or `.github/workflows/`.
- Confirmed the commits do not modify the existing owner PIN read/update implementation or add worker accounts.
- Flutter and Dart are unavailable in this environment. No build, analyzer, widget test, or live Supabase operation was run.

## Backend work still required

- The current app schema has no subscription plan, trial start/expiry, currency, archive, or lifecycle fields. The client helpers alone do not implement billing, automatic trial alerts, freeze, or archive. Add a reviewed migration and server-side lifecycle before enabling those behaviors.
- `wash_tickets.service_name` is singular and existing service validation expects one exact service name. Multi-service selection was deliberately left disabled to avoid rejected pickup bookings and incorrect server pricing. Add a secure multi-service schema and price calculation before enabling it.
- Pickup GPS coordinates and the requested window end are currently recorded in `notes`; `scheduled_time` stores the window start. The existing status transition API does not document the requested pickup statuses, so those statuses were not introduced.
- The booking alert stays visible until dismissed during the current app session. Durable alerts across app restarts require persisted alert state or a server notification mechanism.

Apply any backend migration only after reviewing its RLS, grants, validation, and pricing behavior. No SQL in this review was executed against Supabase.
