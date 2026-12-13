# ЕПГУ — Supabase

This directory contains the SQL migrations applied to the ЕПГУ Supabase project.

## Important configuration

- Keep the Data API exposed schemas limited to `public` and `graphql_public`. Do **not** expose the `private` schema.
- The `documents` and `applications` Storage buckets are private.
- Browser and Android clients must use short-lived signed URLs for PDFs. Do not construct public Storage URLs.
- Never put a Supabase service-role key in the website or Android application. Client code uses only the publishable key.

## Access model

- Citizens can read only their own profile, documents, bank records, employment records and MVD stops.
- Administrators are authorized by the protected profile role check in the non-exposed `private` schema.
- A user cannot change their own `profiles.role`; a database trigger blocks it.
- Citizens must use the public RPC wrappers for bank operations: `bank_issue_credit`, `bank_pay_fine`, `bank_repay_credit` and `bank_transfer`. Do not restore direct client-side writes to bank tables.
- Private functions live in `private`; the public RPC wrappers are invoker functions with execute permission restricted to authenticated users.

## Migrations

The numbered SQL files correspond to migrations already applied to the Supabase project. Apply future schema changes through new migration files and the Supabase migration workflow; do not edit an already-applied migration.
