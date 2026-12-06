-- Read-only, server-authoritative summary for the signed-in user's MARLON wallet.
-- Apply after 001_marlon_foundation.sql and 002_marlon_streak_rewards.sql.

create or replace function public.marlon_get_streak_summary()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
    v_user_id uuid := auth.uid();
    v_current_days integer := 0;
    v_longest_days integer := 0;
    v_balance bigint := 0;
begin
    if v_user_id is null then
        raise exception 'Debes iniciar sesión.' using errcode = '28000';
    end if;

    select current_days, longest_days
      into v_current_days, v_longest_days
      from public.marlon_user_streaks
     where user_id = v_user_id;

    select coalesce(sum(amount), 0)::bigint
      into v_balance
      from public.marlon_coin_ledger
     where user_id = v_user_id;

    return jsonb_build_object(
        'current_days', coalesce(v_current_days, 0),
        'longest_days', coalesce(v_longest_days, 0),
        'coin_balance', v_balance
    );
end;
$$;

revoke all on function public.marlon_get_streak_summary() from public;
revoke all on function public.marlon_get_streak_summary() from anon;
grant execute on function public.marlon_get_streak_summary() to authenticated;

comment on function public.marlon_get_streak_summary() is
'Returns the authenticated user current streak, longest streak, and exact ledger balance without exposing another user ID.';
