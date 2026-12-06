-- MARLON authoritative daily streak and inactivity wallet policy.
-- All coin movements are ledger entries; clients cannot write this table directly.
-- Apply after 001_marlon_foundation.sql.

create or replace function public.marlon_claim_daily_streak(p_timezone text default 'UTC')
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_user_id uuid := auth.uid();
    v_now timestamptz := clock_timestamp();
    v_timezone text := coalesce(nullif(trim(p_timezone), ''), 'UTC');
    v_today date;
    v_last_activity timestamptz;
    v_last_day date;
    v_current_days integer;
    v_longest_days integer;
    v_new_days integer;
    v_balance bigint;
    v_penalty bigint := 0;
    v_reward bigint := 0;
    v_streak_start date;
begin
    if v_user_id is null then
        raise exception 'Debes iniciar sesión.' using errcode = '28000';
    end if;

    if not exists (select 1 from pg_timezone_names where name = v_timezone) then
        raise exception 'Zona horaria no válida.' using errcode = '22023';
    end if;

    v_today := (v_now at time zone v_timezone)::date;

    -- The row lock serializes simultaneous claims for the same account.
    insert into public.marlon_user_streaks(user_id, timezone)
    values (v_user_id, v_timezone)
    on conflict (user_id) do nothing;

    select last_qualifying_activity_at, current_days, longest_days
      into v_last_activity, v_current_days, v_longest_days
      from public.marlon_user_streaks
     where user_id = v_user_id
     for update;

    select coalesce(sum(amount), 0)::bigint
      into v_balance
      from public.marlon_coin_ledger
     where user_id = v_user_id;

    if v_last_activity is not null then
        v_last_day := (v_last_activity at time zone v_timezone)::date;

        -- A claim is allowed once per local calendar day.
        if v_last_day = v_today then
            return jsonb_build_object(
                'claimed', false,
                'reason', 'already_claimed_today',
                'current_days', v_current_days,
                'longest_days', v_longest_days,
                'coin_balance', v_balance,
                'reward', 0,
                'penalty', 0
            );
        end if;

        -- Eight complete elapsed days trigger the 10% wallet penalty.
        if v_now - v_last_activity >= interval '8 days' then
            v_penalty := floor(greatest(v_balance, 0)::numeric * 0.10)::bigint;
            if v_penalty > 0 then
                insert into public.marlon_coin_ledger
                    (user_id, amount, reason, idempotency_key, metadata, created_at)
                values (
                    v_user_id,
                    -v_penalty,
                    'inactivity_penalty',
                    'inactivity:' || v_user_id::text || ':' || v_last_activity::text,
                    jsonb_build_object('inactive_since', v_last_activity, 'applied_at', v_now),
                    v_now
                )
                on conflict (idempotency_key) do nothing;
            end if;
        end if;

        if v_last_day = v_today - 1 then
            v_new_days := v_current_days + 1;
        else
            v_new_days := 1;
        end if;
    else
        v_new_days := 1;
    end if;

    v_longest_days := greatest(v_longest_days, v_new_days);

    -- The 30-day milestone is awarded once for each distinct streak start.
    if v_new_days = 30 then
        v_reward := 12000000;
        v_streak_start := v_today - 29;
        insert into public.marlon_coin_ledger
            (user_id, amount, reason, idempotency_key, metadata, created_at)
        values (
            v_user_id,
            v_reward,
            'thirty_day_streak',
            'streak30:' || v_user_id::text || ':' || v_streak_start::text,
            jsonb_build_object('streak_start', v_streak_start, 'milestone_day', 30),
            v_now
        )
        on conflict (idempotency_key) do nothing;

        if not found then
            v_reward := 0;
        end if;
    end if;

    update public.marlon_user_streaks
       set current_days = v_new_days,
           longest_days = v_longest_days,
           last_qualifying_activity_at = v_now,
           inactivity_penalty_applied_at = case when v_penalty > 0 then v_now else inactivity_penalty_applied_at end,
           timezone = v_timezone,
           updated_at = v_now
     where user_id = v_user_id;

    select coalesce(sum(amount), 0)::bigint
      into v_balance
      from public.marlon_coin_ledger
     where user_id = v_user_id;

    return jsonb_build_object(
        'claimed', true,
        'reason', 'daily_claim_recorded',
        'current_days', v_new_days,
        'longest_days', v_longest_days,
        'coin_balance', v_balance,
        'reward', v_reward,
        'penalty', v_penalty
    );
end;
$$;

-- Do not expose this SECURITY DEFINER function to anonymous or PUBLIC callers.
revoke all on function public.marlon_claim_daily_streak(text) from public;
revoke all on function public.marlon_claim_daily_streak(text) from anon;
grant execute on function public.marlon_claim_daily_streak(text) to authenticated;

comment on function public.marlon_claim_daily_streak(text) is
'Atomically records one daily streak claim, applies the 8-day inactivity penalty, and awards the 30-day milestone. Uses auth.uid(), database time, row locking, and idempotency keys.';
