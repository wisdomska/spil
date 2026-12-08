-- Guests are kept for 90 days without activity, and leave an anonymous history row behind
-- (owner request 2026-12-08).
--
-- Before: a guest was deleted 30 days after their last sign-in once their rooms were gone. A
-- token refresh is not a sign-in, so a guest who opened SPIL every day for Today's Spill could
-- be deleted with their streak, badges and crews. Their stats and crew rows were also left
-- behind under an id that no longer existed.
--
-- Now: any activity counts (a session refresh, Today's Spill, a finished game, a crew), and a
-- guest goes only after 90 days without any. Before going, one anonymous row is written to
-- guest_history (dates and counts only: no id, nickname or anything that points to a person),
-- so the owner can still track adoption. Their stats and crew memberships go with them. Their
-- past Today's Spill answers stay, so earlier days' results do not change; nothing links them
-- to a person once the account is gone.
-- Rollback: supabase/rollbacks/20261208000100_guest_history.down.sql

create table public.guest_history (
  id bigint generated always as identity primary key,
  first_seen date not null,
  last_active date not null,
  removed_on date not null default current_date,
  -- Finished or hosted a game, or answered Today's Spill.
  played boolean not null,
  games int not null default 0 check (games >= 0),
  wins int not null default 0 check (wins >= 0),
  hosted int not null default 0 check (hosted >= 0),
  daily_days int not null default 0 check (daily_days >= 0),
  crews int not null default 0 check (crews >= 0)
);
create index guest_history_first_seen_idx on public.guest_history (first_seen);
alter table public.guest_history enable row level security;
revoke all on public.guest_history from anon, authenticated;
comment on table public.guest_history is
  'Anonymous adoption history of removed guests (no ids). Server only (no RLS policies on purpose).';

-- The last time a guest did anything. Sessions refresh while the app is open, so a returning
-- guest counts even without signing in again.
create or replace function public.guest_last_active(p_user uuid, p_created timestamptz, p_sign_in timestamptz)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select greatest(
    p_created,
    coalesce(p_sign_in, p_created),
    coalesce((select max(s.updated_at) from auth.sessions s where s.user_id = p_user), p_created),
    coalesce((select max(d.created_at) from public.daily_answers d where d.user_id = p_user), p_created),
    coalesce((select ps.updated_at from public.player_stats ps where ps.user_id = p_user), p_created),
    coalesce((select max(c.joined_at) from public.crew_members c where c.user_id = p_user), p_created)
  );
$$;
revoke execute on function public.guest_last_active(uuid, timestamptz, timestamptz) from public, anon, authenticated;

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

  -- Guests (never accounts) with no room left and no activity for 90 days: one anonymous
  -- history row each, then their stats, crew memberships and the guest itself go.
  with gone as (
    select u.id, u.created_at,
           public.guest_last_active(u.id, u.created_at, u.last_sign_in_at) as last_active
    from auth.users u
    where u.is_anonymous
      and not exists (select 1 from public.profiles p where p.user_id = u.id)
      and not exists (select 1 from public.players pl where pl.user_id = u.id)
      and public.guest_last_active(u.id, u.created_at, u.last_sign_in_at) < now() - interval '90 days'
  ),
  history as (
    insert into public.guest_history (first_seen, last_active, played, games, wins, hosted, daily_days, crews)
    select g.created_at::date,
           g.last_active::date,
           coalesce(ps.games, 0) + coalesce(ps.hosted, 0) > 0 or dd.n > 0,
           coalesce(ps.games, 0), coalesce(ps.wins, 0), coalesce(ps.hosted, 0), dd.n, cm.n
    from gone g
    left join public.player_stats ps on ps.user_id = g.id
    cross join lateral (select count(*)::int as n from public.daily_answers d where d.user_id = g.id) dd
    cross join lateral (select count(*)::int as n from public.crew_members c where c.user_id = g.id) cm
    returning 1
  ),
  stats_gone as (
    delete from public.player_stats where user_id in (select id from gone) returning 1
  ),
  crews_gone as (
    delete from public.crew_members where user_id in (select id from gone) returning 1
  ),
  users_gone as (
    delete from auth.users where id in (select id from gone) returning 1
  )
  select count(*) into v_users from users_gone;

  -- Old rate limit windows.
  delete from public.rate_limits
  where window_start < now() - interval '1 day';

  return jsonb_build_object('closed', v_closed, 'deleted', v_deleted, 'users_deleted', v_users);
end;
$$;
revoke execute on function public.expire_rooms() from public, anon, authenticated;
grant execute on function public.expire_rooms() to service_role;

-- Guests deleted under the old rule left their stats and crew rows behind. Record them in the
-- history (dates from what they left) and remove the leftovers.
insert into public.guest_history (first_seen, last_active, removed_on, played, games, wins, hosted, daily_days, crews)
select coalesce(least(first_day.d, crew.first_joined::date, ps.updated_at::date), ps.updated_at::date),
       greatest(last_day.d, crew.last_joined::date, ps.updated_at::date),
       current_date,
       ps.games + ps.hosted > 0 or coalesce(days.n, 0) > 0,
       ps.games, ps.wins, ps.hosted, coalesce(days.n, 0), coalesce(crew.n, 0)
from public.player_stats ps
left join lateral (select count(*)::int as n from public.daily_answers d where d.user_id = ps.user_id) days on true
left join lateral (select min(d.day) as d from public.daily_answers d where d.user_id = ps.user_id) first_day on true
left join lateral (select max(d.day) as d from public.daily_answers d where d.user_id = ps.user_id) last_day on true
left join lateral (
  select count(*)::int as n, min(c.joined_at) as first_joined, max(c.joined_at) as last_joined
  from public.crew_members c where c.user_id = ps.user_id
) crew on true
where not exists (select 1 from auth.users u where u.id = ps.user_id);

delete from public.player_stats ps where not exists (select 1 from auth.users u where u.id = ps.user_id);
delete from public.crew_members c where not exists (select 1 from auth.users u where u.id = c.user_id);

-- The admin's people tiles: guests who played now include those whose rooms have expired
-- (stats outlive rooms), and the all-time total adds the removed guests from the history.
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
           or exists (select 1 from public.daily_answers d where d.user_id = u.id)
           or exists (select 1 from public.player_stats ps where ps.user_id = u.id
                      and ps.games + ps.hosted > 0))
  ),
  past as (
    select count(*) as n from public.guest_history where played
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
    'pastGuests', (select n from past),
    'allTimePlayers', (select count(*) from public.profiles) + (select count(*) from guests) + (select n from past),
    'banned', (select count(*) from public.user_bans where expires_at is null or expires_at > now()),
    'playingNow', (select count(distinct pl.user_id) from public.players pl join public.rooms r on r.id = pl.room_id
                   where pl.status = 'active' and not pl.is_bot and r.status <> 'closed'
                     and pl.last_seen_at >= now() - interval '5 minutes')
  );
$$;
