# Project notes

## Running tests
- This sandbox has no `flutter`/`dart` binary, so `flutter test` cannot run here.
  Verify Dart changes by review; tests live in `test/widget_test.dart`.

## Subscription / trial
- Trial length is centralized in `subscriptionTrialDays` (`lib/dashboard_common.dart`,
  currently 7 days). Set it there, never inline a duration.
- Wash reads must always use explicit column lists (never `select()` or `select('*')`).
  Centralized constants in `lib/dashboard_common.dart`: `adminWashSelectColumns`,
  `customerWashSelectColumns`, `ownerWashSelectColumns`. Add new columns there, not inline.
- Never select `owner_pin`/`staff_pin` directly; they are only reachable via the
  `get_wash_pins` RPC.
- Admin subscription plan display accepts only `monthly`/`annual`; trial/unknown
  shows as "not set" via `subscriptionPlanLabel`.
