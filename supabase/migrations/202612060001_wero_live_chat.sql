-- WERO shared community chat. Run after 202612050001_wero_account_community.sql.
create table if not exists public.community_messages (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  username text,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists community_messages_created_at_idx
  on public.community_messages(created_at asc);

alter table public.community_messages enable row level security;
drop policy if exists "Authenticated users read community messages" on public.community_messages;
create policy "Authenticated users read community messages"
  on public.community_messages for select to authenticated using (true);
grant select on public.community_messages to authenticated;

create or replace function public.send_community_message(p_body text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare new_id uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required';
  end if;
  if char_length(trim(p_body)) not between 1 and 500 then
    raise exception 'Message must be 1-500 characters';
  end if;
  insert into public.community_messages(user_id, username, body)
  select id, username, trim(p_body)
  from public.profiles
  where id = (select auth.uid())
  returning id into new_id;
  return new_id;
end;
$$;

revoke all on function public.send_community_message(text) from public;
grant execute on function public.send_community_message(text) to authenticated;
