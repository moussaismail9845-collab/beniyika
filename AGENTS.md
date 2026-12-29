# Project notes

## Running tests
- This sandbox has no `flutter`/`dart` binary, so `flutter test` cannot run here.
  Verify Dart changes by review; tests live in `test/widget_test.dart`.

## Subscription / trial
- Trial length is centralized in `subscriptionTrialDays` (`lib/dashboard_common.dart`,
  currently 7 days). Set it there, never inline a duration.
- Admin wash list columns are centralized in `adminWashSelectColumns` (includes
  `subscription_plan` and `trial_ends_at`). Add new columns there, not inline.
- Admin subscription plan display accepts only `monthly`/`annual`; trial/unknown
  shows as "not set" via `subscriptionPlanLabel`.
