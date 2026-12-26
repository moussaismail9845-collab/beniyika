# beniyika

## Supabase security migrations

Apply the SQL files in `sql/` in numbered order in the Supabase SQL editor
(or add them to the project's migration directory).

The migrations enable RLS, add active-plate uniqueness, restrict ticket access,
secure logo storage uploads, replace public ticket RPCs with tracking-token
bound versions, and run final grant validation.