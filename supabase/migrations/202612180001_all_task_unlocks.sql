-- NOVAEARN: enforce permanent unlocks for every active earning task.
-- Apply this migration in the Supabase SQL Editor as a NEW QUERY.

create or replace function public.admin_grant_task_unlock(
  p_user_id uuid,
  p_task_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_admin uuid := auth.uid();
  v_country text;
  v_task_title text;
  v_amount numeric(12,2);
  v_currency text;
  v_existing public.task_unlocks%rowtype;
  v_inserted_count integer := 0;
begin
  if v_admin is null or not exists (
    select 1 from public.admin_users a where a.user_id = v_admin
  ) then
    raise exception 'Only an administrator can confirm a task unlock.';
  end if;

  select p.country into v_country
  from public.profiles p
  where p.id = p_user_id
    and lower(coalesce(p.account_status, '')) = 'active';

  if nullif(trim(v_country), '') is null then
    raise exception 'The user account was not found, is not active, or has no country.';
  end if;

  select t.title into v_task_title
  from public.tasks t
  where t.id = p_task_id
    and t.status = 'active';

  if v_task_title is null then
    raise exception 'This task is not active.';
  end if;

  select f.unlock_amount, f.currency
  into v_amount, v_currency
  from public.country_task_unlock_fees f
  where f.task_id = p_task_id
    and lower(trim(f.country)) = lower(trim(v_country))
    and f.is_active = true;

  if v_amount is null or v_amount <= 0 or nullif(trim(v_currency), '') is null then
    raise exception 'No active unlock fee is configured for this task and user country.';
  end if;

  insert into public.task_unlocks (
    user_id, task_id, amount, currency, grant_source, granted_by
  )
  values (
    p_user_id, p_task_id, v_amount, v_currency, 'admin_confirmed', v_admin
  )
  on conflict (user_id, task_id) do nothing;

  get diagnostics v_inserted_count = row_count;

  select * into v_existing
  from public.task_unlocks
  where user_id = p_user_id and task_id = p_task_id;

  return jsonb_build_object(
    'success', true,
    'already_unlocked', v_inserted_count = 0,
    'task_id', p_task_id,
    'task_title', v_task_title,
    'amount', v_existing.amount,
    'currency', v_existing.currency,
    'unlocked_at', v_existing.unlocked_at
  );
end;
$$;

revoke all on function public.admin_grant_task_unlock(uuid, uuid) from public;
revoke all on function public.admin_grant_task_unlock(uuid, uuid) from anon;
grant execute on function public.admin_grant_task_unlock(uuid, uuid) to authenticated;

create or replace function public.enforce_chat_teaching_unlock()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.status <> 'approved' then
    return new;
  end if;

  if not exists (
    select 1
    from public.task_unlocks u
    where u.user_id = new.user_id
      and u.task_id = new.task_id
  ) then
    raise exception 'This task is locked. Complete its verified unlock before submitting for a reward.';
  end if;

  return new;
end;
$$;

drop trigger if exists require_chat_teaching_unlock on public.task_submissions;
drop trigger if exists require_task_unlock on public.task_submissions;

create trigger require_task_unlock
before insert or update of status on public.task_submissions
for each row
execute function public.enforce_chat_teaching_unlock();

-- The unlock record is permanent and unique per user/task.
-- Only an administrator may grant it until a verified payment webhook is connected.
