-- Rollback of 20261208000100_guest_history.sql: guests go 30 days after their last sign-in
-- again, the admin tiles count as before, and the anonymous history is dropped (its rows are
-- lost; the guest stats and crew leftovers it cleaned up are not restored).
create or replace function public.expire_rooms()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_closed int;
  v_deleted int;
  v_users int;
begin
  -- Lobbies nobody started within 24 hours are closed.
  update public.rooms
  set status = 'closed'
  where status = 'lobby'
    and created_at < now() - interval '24 hours';
  get diagnostics v_closed = row_count;

  -- All room data is hard-deleted 7 days after creation (cascades).
  delete from public.rooms
  where expires_at < now();
  get diagnostics v_deleted = row_count;

  -- Anonymous users with no players left and no sign-in for 30 days.
  delete from auth.users u
  where u.is_anonymous
    and coalesce(u.last_sign_in_at, u.created_at) < now() - interval '30 days'
    and not exists (select 1 from public.players p where p.user_id = u.id);
  get diagnostics v_users = row_count;

  -- Old rate limit windows.
  delete from public.rate_limits
  where window_start < now() - interval '1 day';

  return jsonb_build_object('closed', v_closed, 'deleted', v_deleted, 'users_deleted', v_users);
end;
$$;

create or replace function public.admin_user_summary()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with guests as (
    select u.id, u.created_at from auth.users u
    where u.is_anonymous
      and not exists (select 1 from public.profiles p where p.user_id = u.id)
      and (exists (select 1 from public.players pl where pl.user_id = u.id and not pl.is_bot)
           or exists (select 1 from public.daily_answers d where d.user_id = u.id))
  )
  select jsonb_build_object(
    'accounts', (select count(*) from public.profiles),
    'newAccounts', (select count(*) from public.profiles where created_at >= now() - interval '7 days'),
    'activeAccounts', (
      select count(*) from public.profiles p join auth.users u on u.id = p.user_id
      where greatest(u.last_sign_in_at, (select max(s.updated_at) from auth.sessions s where s.user_id = p.user_id))
        >= now() - interval '7 days'
    ),
    'guests', (select count(*) from guests),
    'newGuests', (select count(*) from guests where created_at >= now() - interval '7 days'),
    'visitors', (select count(*) from auth.users where is_anonymous),
    'banned', (select count(*) from public.user_bans where expires_at is null or expires_at > now()),
    'playingNow', (select count(distinct pl.user_id) from public.players pl join public.rooms r on r.id = pl.room_id
                   where pl.status = 'active' and not pl.is_bot and r.status <> 'closed'
                     and pl.last_seen_at >= now() - interval '5 minutes')
  );
$$;

drop function if exists public.guest_last_active(uuid, timestamptz, timestamptz);
drop table if exists public.guest_history;
