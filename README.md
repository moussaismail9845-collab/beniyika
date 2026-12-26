# beniyika

## Supabase security migrations

Apply the SQL files in `sql/` in numbered order in the Supabase SQL editor
(or add them to the project's migration directory).

The migrations enable RLS, add active-plate uniqueness, restrict ticket access,
secure logo storage uploads, replace public ticket RPCs with tracking-token
bound versions, and run final grant validation.

## Owner offline mode

The owner dashboard can be used offline in the same browser after the owner
has signed in and loaded the dashboard online at least once. The web app shell,
wash details, services, vehicles, and recent tickets are cached locally.
Creating a car ticket and advancing a ticket stage are queued on this device
and synchronized in order when the connection returns. Queued work remains
visible if synchronization fails or detects a conflict; resolve the issue and
retry synchronization from the dashboard.

Offline data may be stale and is not shared with other devices until it
synchronizes. Browser storage can be cleared or evicted, private browsing may
not retain it, and offline access still depends on the owner account remaining
valid when the server is reached again. The browser cache is not a backup.
