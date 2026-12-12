-- NOVAEARN Chatting and Teaching unlock foundation
-- Run this as a NEW QUERY in the Supabase SQL Editor.

create table if not exists public.country_task_unlock_fees (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  country text not null,
  currency text not null,
  unlock_amount numeric(12,2) not null check (unlock_amount > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (task_id, country)
);

create table if not exists public.task_unlocks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  task_id uuid not null references public.tasks(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0),
  currency text not null,
  payment_reference text,
  grant_source text not null default 'admin_confirmed',
  granted_by uuid references auth.users(id),
  unlocked_at timestamptz not null default now(),
  unique (user_id, task_id)
);

alter table public.country_task_unlock_fees enable row level security;
alter table public.task_unlocks enable row level security;

drop policy if exists "Users can view unlock fees for their country" on public.country_task_unlock_fees;
create policy "Users can view unlock fees for their country"
on public.country_task_unlock_fees for select to authenticated
using (
  country = (select p.country from public.profiles p where p.id = auth.uid())
  and is_active = true
);

drop policy if exists "Admins can manage task unlock fees" on public.country_task_unlock_fees;
create policy "Admins can manage task unlock fees"
on public.country_task_unlock_fees for all to authenticated
using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()))
with check (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

drop policy if exists "Users can view their own task unlocks" on public.task_unlocks;
create policy "Users can view their own task unlocks"
on public.task_unlocks for select to authenticated
using (user_id = auth.uid());

drop policy if exists "Admins can view all task unlocks" on public.task_unlocks;
create policy "Admins can view all task unlocks"
on public.task_unlocks for select to authenticated
using (exists (select 1 from public.admin_users a where a.user_id = auth.uid()));

-- Kenya's agreed unlock fees. Other countries remain unavailable until their fees are configured.
insert into public.country_task_unlock_fees (task_id, country, currency, unlock_amount, is_active)
select
  t.id,
  'Kenya',
  'KES',
  case
    when lower(btrim(t.title)) like 'chat%' then 250
    else 300
  end,
  true
from public.tasks t
where (lower(btrim(t.title)) like 'chat%' or lower(btrim(t.title)) like 'teach%')
on conflict (task_id, country)
do update set
  currency = excluded.currency,
  unlock_amount = excluded.unlock_amount,
  is_active = excluded.is_active,
  updated_at = now();

create or replace function public.admin_grant_task_unlock(p_user_id uuid, p_task_id uuid)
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
  where p.id = p_user_id and p.account_status = 'active';

  if v_country is null then
    raise exception 'The user account was not found or is not active.';
  end if;

  select t.title into v_task_title
  from public.tasks t
  where t.id = p_task_id and t.status = 'active';

  if v_task_title is null or not (lower(btrim(v_task_title)) like 'chat%' or lower(btrim(v_task_title)) like 'teach%') then
    raise exception 'This is not an active Chatting or Teaching task.';
  end if;

  select f.unlock_amount, f.currency
  into v_amount, v_currency
  from public.country_task_unlock_fees f
  where f.task_id = p_task_id
    and f.country = v_country
    and f.is_active = true;

  if v_amount is null then
    raise exception 'No active unlock fee is configured for this user country.';
  end if;

  insert into public.task_unlocks (user_id, task_id, amount, currency, grant_source, granted_by)
  values (p_user_id, p_task_id, v_amount, v_currency, 'admin_confirmed', v_admin)
  on conflict (user_id, task_id) do nothing;
  get diagnostics v_inserted_count = row_count;

  select * into v_existing
  from public.task_unlocks
  where user_id = p_user_id and task_id = p_task_id;

  return jsonb_build_object(
    'success', true,
    'already_unlocked', v_inserted_count = 0,
    'task_id', p_task_id,
    'amount', v_existing.amount,
    'currency', v_existing.currency,
    'unlocked_at', v_existing.unlocked_at
  );
end;
$$;

grant execute on function public.admin_grant_task_unlock(uuid, uuid) to authenticated;

create or replace function public.enforce_chat_teaching_unlock()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_title text;
begin
  if new.status <> 'approved' then
    return new;
  end if;

  select lower(btrim(t.title)) into v_title
  from public.tasks t
  where t.id = new.task_id;

  if v_title like 'chat%' or v_title like 'teach%' then
    if not exists (
      select 1 from public.task_unlocks u
      where u.user_id = new.user_id
        and u.task_id = new.task_id
    ) then
      raise exception 'This task is locked. Complete its unlock payment before submitting for a reward.';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists require_chat_teaching_unlock on public.task_submissions;
create trigger require_chat_teaching_unlock
before insert or update of status on public.task_submissions
for each row execute function public.enforce_chat_teaching_unlock();

-- Do not create unlock records from the browser. Later, the verified M-Pesa webhook
-- can insert them using a server-side service-role function. Until then, an admin
-- may call admin_grant_task_unlock only after independently confirming payment.
