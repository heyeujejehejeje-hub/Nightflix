# MARLON backend foundation

This folder is the first server-side foundation for the MARLON app. It is intentionally
not presented as a live backend: no Supabase project has been connected or deployed yet.

## Apply

1. Create a Supabase project.
2. Open SQL Editor and run \`migrations/001_marlon_foundation.sql\`.
5. Promote the first administrator manually from the Supabase dashboard by setting
   \`marlon_profiles.role = 'admin'\` for that user's UUID.
6. Add the project URL and publishable/anon key to the iOS app configuration.
   The service_role key must remain server-side and must never be pasted into chat or
   shipped in the app.

## Planned Edge Functions

- \`heartbeat\`: update presence; admin dashboard should count only recent heartbeats
  (for example, last 90 seconds) and disclose presence collection in the privacy notice.
- \`record-watch-progress\`: validate playback progress server-side, then write a
  one-time reward to \`marlon_coin_ledger\` using an idempotency key.
- \`apply-daily-streak\`: use server timestamps and the user's declared timezone.
  On 30 consecutive qualifying days, award 12,000,000 coins once for that streak.
- \`apply-inactivity-policy\`: after 8 full days without qualifying activity, reset the
  streak and apply a one-time 10% wallet penalty. This must be a single transaction
  and idempotent; never calculate balances from client-provided values.
- \`purchase-store-item\`: atomically check balance, debit coins, and grant inventory.
- \`moderate-community-content\`: filter before publication, allow reports/appeals, and
  route flagged items to staff review. Do not expose private direct messages to staff
  unless the user reports them or a clearly disclosed safety process applies.
- \`admin-settings\`: admin-only maintenance controls and moderation queues.

## Daily streak RPC

After applying both migrations, an authenticated client can call the Supabase RPC
endpoint `POST /rest/v1/rpc/marlon_claim_daily_streak` with JSON body
`{"p_timezone":"America/New_York"}` (replace with the user's IANA timezone).
Send the user's access token and the project's publishable key as usual. The function
returns the authoritative streak, wallet balance, reward, and penalty. Repeated calls
on the same local date return `claimed: false` and do not grant another reward.

## Safety and privacy

- RLS is enabled on every table in the migration.
- Client users cannot write coin balances, streaks, moderation events, or maintenance
  settings. Trusted server functions own those operations.
- Assign staff roles only from a trusted dashboard/server context; never trust a role
  supplied by the iOS client.
- Adult-content search alerts are review signals, not automatic bans. A single keyword
  can be a false positive.
- Publish a clear notice for presence, community moderation, and data retention.
- Define retention periods and provide account deletion/export workflows before launch.

## Reward rules confirmed for this project

- 8 full days inactive: lose the current streak and 10% of the coin balance.
- A 30-day streak: award 12,000,000 coins.
- Rewards and penalties must be server-authoritative and idempotent.
