-- WERO account, streaks, coins and community. Run in Supabase SQL Editor.
-- Keep the service_role key on a trusted server only; never embed it in the iOS app.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique,
  coins integer not null default 0 check (coins >= 0),
  streak integer not null default 0 check (streak >= 0),
  role text not null default 'member' check (role in ('member','admin')),
  last_check_in date,
  created_at timestamptz not null default now()
);
create table if not exists public.community_posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  username text,
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index if not exists community_posts_created_at_idx on public.community_posts(created_at desc);

create or replace function public.handle_new_wero_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles(id, username)
  values (new.id, nullif(new.raw_user_meta_data ->> 'username', ''))
  on conflict (id) do nothing;
  return new;
end;
$$;
drop trigger if exists on_auth_user_created_wero on auth.users;
create trigger on_auth_user_created_wero after insert on auth.users
for each row execute procedure public.handle_new_wero_user();

alter table public.profiles enable row level security;
alter table public.community_posts enable row level security;
drop policy if exists "Authenticated users read profiles" on public.profiles;
create policy "Authenticated users read profiles" on public.profiles for select to authenticated using (true);
-- No client UPDATE policy: role, coins and streak cannot be edited directly.
drop policy if exists "Authenticated users read posts" on public.community_posts;
create policy "Authenticated users read posts" on public.community_posts for select to authenticated using (true);

create or replace function public.claim_daily_reward()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare p public.profiles%rowtype; today_utc date := (now() at time zone 'utc')::date; reward integer := 10;
begin
  select * into p from public.profiles where id = (select auth.uid()) for update;
  if not found then raise exception 'Profile not found'; end if;
  if p.last_check_in = today_utc then
    return jsonb_build_object('claimed', false, 'coins_added', 0, 'streak', p.streak);
  end if;
  update public.profiles
  set streak = case when last_check_in = today_utc - 1 then streak + 1 else 1 end,
      coins = coins + reward, last_check_in = today_utc
  where id = (select auth.uid()) returning * into p;
  return jsonb_build_object('claimed', true, 'coins_added', reward, 'streak', p.streak);
end;
$$;

create or replace function public.create_community_post(p_body text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare new_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if char_length(trim(p_body)) not between 1 and 1000 then raise exception 'Post must be 1-1000 characters'; end if;
  insert into public.community_posts(user_id, username, body)
  select id, username, trim(p_body) from public.profiles where id = (select auth.uid())
  returning id into new_id;
  return new_id;
end;
$$;

create or replace function public.admin_adjust_coins(p_user_id uuid, p_amount integer)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.profiles where id = (select auth.uid()) and role = 'admin') then
    raise exception 'Admin access required';
  end if;
  if p_amount = 0 or abs(p_amount) > 10000 then raise exception 'Invalid coin adjustment'; end if;
  update public.profiles set coins = greatest(0, coins + p_amount) where id = p_user_id;
end;
$$;

revoke all on function public.claim_daily_reward() from public;
revoke all on function public.create_community_post(text) from public;
revoke all on function public.admin_adjust_coins(uuid, integer) from public;
grant execute on function public.claim_daily_reward() to authenticated;
grant execute on function public.create_community_post(text) to authenticated;
grant execute on function public.admin_adjust_coins(uuid, integer) to authenticated;
grant select on public.profiles to authenticated;
grant select on public.community_posts to authenticated;
