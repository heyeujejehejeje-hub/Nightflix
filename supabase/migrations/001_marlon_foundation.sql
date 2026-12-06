-- MARLON backend foundation
-- Apply with the Supabase SQL Editor or Supabase CLI after creating your project.
-- Client apps must NEVER receive the service_role key.

create table if not exists public.marlon_profiles (
    user_id uuid primary key references auth.users(id) on delete cascade,
    username text not null default 'Usuario',
    avatar_url text,
    role text not null default 'user' check (role in ('user', 'moderator', 'admin')),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.marlon_app_settings (
    singleton boolean primary key default true check (singleton),
    maintenance_enabled boolean not null default false,
    maintenance_message text not null default 'MARLON está en mantenimiento. Vuelve pronto.',
    updated_at timestamptz not null default now()
);

insert into public.marlon_app_settings(singleton)
values (true)
on conflict (singleton) do nothing;

create table if not exists public.marlon_presence (
    user_id uuid primary key references auth.users(id) on delete cascade,
    last_seen_at timestamptz not null default now(),
    app_version text
);

create table if not exists public.marlon_moderation_events (
    id uuid primary key default gen_random_uuid(),
    user_id uuid references auth.users(id) on delete set null,
    event_type text not null check (event_type in ('adult_search', 'message_flagged', 'user_report', 'rate_limit')),
    reason text not null,
    status text not null default 'pending' check (status in ('pending', 'reviewed', 'dismissed', 'actioned')),
    created_at timestamptz not null default now(),
    reviewed_at timestamptz,
    reviewed_by uuid references auth.users(id) on delete set null
);

create table if not exists public.marlon_community_messages (
    id uuid primary key default gen_random_uuid(),
    author_id uuid not null references auth.users(id) on delete cascade,
    body text not null check (char_length(body) between 1 and 2000),
    status text not null default 'pending' check (status in ('pending', 'published', 'hidden')),
    created_at timestamptz not null default now(),
    reviewed_at timestamptz,
    reviewed_by uuid references auth.users(id) on delete set null
);

create table if not exists public.marlon_coin_ledger (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    amount bigint not null check (amount <> 0),
    reason text not null check (reason in ('watch_reward', 'daily_streak', 'thirty_day_streak', 'inactivity_penalty', 'store_purchase', 'admin_adjustment')),
    idempotency_key text not null unique,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);

create table if not exists public.marlon_user_streaks (
    user_id uuid primary key references auth.users(id) on delete cascade,
    current_days integer not null default 0 check (current_days >= 0),
    longest_days integer not null default 0 check (longest_days >= 0),
    last_qualifying_activity_at timestamptz,
    inactivity_penalty_applied_at timestamptz,
    timezone text not null default 'UTC',
    updated_at timestamptz not null default now()
);

create table if not exists public.marlon_store_items (
    id text primary key,
    name text not null,
    description text not null default '',
    category text not null check (category in ('avatar', 'frame', 'background', 'badge')),
    coin_price bigint not null check (coin_price >= 0),
    asset_key text not null,
    is_active boolean not null default true,
    created_at timestamptz not null default now()
);

create table if not exists public.marlon_user_inventory (
    user_id uuid not null references auth.users(id) on delete cascade,
    item_id text not null references public.marlon_store_items(id),
    purchased_at timestamptz not null default now(),
    primary key (user_id, item_id)
);

create or replace function public.marlon_handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    insert into public.marlon_profiles(user_id, username)
    values (
        new.id,
        coalesce(nullif(new.raw_user_meta_data ->> 'name', ''), 'Usuario')
    )
    on conflict (user_id) do nothing;

    insert into public.marlon_user_streaks(user_id)
    values (new.id)
    on conflict (user_id) do nothing;

    return new;
end;
$$;

drop trigger if exists on_auth_user_created_marlon on auth.users;
create trigger on_auth_user_created_marlon
after insert on auth.users
for each row execute procedure public.marlon_handle_new_user();

create index if not exists marlon_presence_last_seen_idx on public.marlon_presence(last_seen_at desc);
create index if not exists marlon_moderation_status_created_idx on public.marlon_moderation_events(status, created_at desc);
create index if not exists marlon_messages_status_created_idx on public.marlon_community_messages(status, created_at desc);
create index if not exists marlon_coin_ledger_user_created_idx on public.marlon_coin_ledger(user_id, created_at desc);

create or replace function public.marlon_is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
    select exists (
        select 1 from public.marlon_profiles
        where user_id = auth.uid() and role in ('moderator', 'admin')
    );
$$;

create or replace function public.marlon_is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
    select exists (
        select 1 from public.marlon_profiles
        where user_id = auth.uid() and role = 'admin'
    );
$$;

alter table public.marlon_profiles enable row level security;
alter table public.marlon_app_settings enable row level security;
alter table public.marlon_presence enable row level security;
alter table public.marlon_moderation_events enable row level security;
alter table public.marlon_community_messages enable row level security;
alter table public.marlon_coin_ledger enable row level security;
alter table public.marlon_user_streaks enable row level security;
alter table public.marlon_store_items enable row level security;
alter table public.marlon_user_inventory enable row level security;

create policy "profile owner or staff can read"
on public.marlon_profiles for select to authenticated
using (user_id = auth.uid() or public.marlon_is_staff());

create policy "profile owner can update safe fields"
on public.marlon_profiles for update to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid() and role = 'user');

create policy "signed in users can read maintenance state"
on public.marlon_app_settings for select to authenticated
using (true);

create policy "admins can update maintenance state"
on public.marlon_app_settings for update to authenticated
using (public.marlon_is_admin())
with check (public.marlon_is_admin());

create policy "owner or staff can read presence"
on public.marlon_presence for select to authenticated
using (user_id = auth.uid() or public.marlon_is_staff());

create policy "staff can review moderation events"
on public.marlon_moderation_events for select to authenticated
using (public.marlon_is_staff());

create policy "staff can update moderation events"
on public.marlon_moderation_events for update to authenticated
using (public.marlon_is_staff())
with check (public.marlon_is_staff());

create policy "users can read published community messages"
on public.marlon_community_messages for select to authenticated
using (status = 'published' or author_id = auth.uid() or public.marlon_is_staff());

create policy "users can submit pending community messages"
on public.marlon_community_messages for insert to authenticated
with check (author_id = auth.uid() and status = 'pending');

create policy "staff can moderate community messages"
on public.marlon_community_messages for update to authenticated
using (public.marlon_is_staff())
with check (public.marlon_is_staff());

create policy "users can read own coin history"
on public.marlon_coin_ledger for select to authenticated
using (user_id = auth.uid() or public.marlon_is_admin());

create policy "users can read own streak"
on public.marlon_user_streaks for select to authenticated
using (user_id = auth.uid() or public.marlon_is_admin());

create policy "everyone can read active store items"
on public.marlon_store_items for select to authenticated
using (is_active = true or public.marlon_is_admin());

create policy "users can read own inventory"
on public.marlon_user_inventory for select to authenticated
using (user_id = auth.uid() or public.marlon_is_admin());

-- No authenticated INSERT/UPDATE/DELETE policies are intentionally provided for:
-- coin ledger, streaks, app settings, or moderation events.
-- Trusted Edge Functions using the server-side service role must perform those writes.
-- Never expose service_role credentials in the iOS app.
