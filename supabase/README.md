# MARLON backend foundation

This folder contains the Supabase schema and server-authoritative operations for MARLON.
A migration committed to GitHub is not automatically applied to the Supabase project.

## Apply migrations

Run these files in the Supabase SQL Editor, in order:

1. `migrations/001_marlon_foundation.sql`
2. `migrations/002_marlon_streak_rewards.sql`
3. `migrations/003_marlon_streak_summary.sql`

Configure Auth providers and redirect URLs. Promote the first administrator only from a trusted dashboard context by setting `marlon_profiles.role = 'admin'` for that user's UUID.

Add the project URL and publishable/anon key to the iOS app configuration. Never put the service_role key in chat or in the iOS app.

## Daily streak RPC

After applying all three migrations, an authenticated client can call:

- Endpoint: `POST /rest/v1/rpc/marlon_claim_daily_streak`
- JSON body: `{"p_timezone":"America/New_York"}` (use the user's IANA timezone)
- Authentication: the user's Supabase access token and the project's publishable key

The function uses `auth.uid()`, database time, a per-user row lock, and unique idempotency keys. It returns the authoritative streak, wallet balance, reward, and penalty. Repeated calls on the same local date return `claimed: false`.

To display the profile wallet without downloading the full coin ledger, the app also calls `POST /rest/v1/rpc/marlon_get_streak_summary` with an empty JSON object (`{}`). This read-only function returns the exact current streak, longest streak, and coin balance for `auth.uid()` only.

## Reward rules

- One daily claim per local calendar day.
- Missing a calendar day resets the consecutive-day streak.
- After 8 full elapsed days without qualifying activity, the next claim resets the streak and applies a 10% penalty to the positive coin balance.
- On day 30 of a consecutive streak, award 12,000,000 coins once for that streak.

All coin changes are ledger entries. The client cannot insert arbitrary ledger rows or edit streaks/balances.

## Planned server operations

- `heartbeat`: update presence; disclose presence collection in the privacy notice.
- `record-watch-progress`: validate playback progress server-side before issuing any eligible one-time watch reward.
- `purchase-store-item`: atomically check balance, debit coins, and grant inventory.
- `moderate-community-content`: filter before publication, allow reports/appeals, and route flagged items to staff review. Do not expose private direct messages to staff unless reported or covered by a clearly disclosed safety process.
- `admin-settings`: admin-only maintenance controls and moderation queues.

## Safety and privacy

- RLS is enabled on every table in the foundation migration.
- Clients cannot write coin ledger entries, streaks, moderation events, or maintenance settings directly.
- Assign staff roles only from a trusted dashboard/server context; never trust a role supplied by the iOS client.
- Adult-content search alerts are review signals, not automatic bans; a single keyword can be a false positive.
- Publish a clear notice for presence, community moderation, and data retention.
- Define retention periods and provide account deletion/export workflows before launch.
