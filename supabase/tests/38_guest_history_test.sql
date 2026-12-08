-- Guests are kept until 90 days without any activity, and leave an anonymous history row
-- (migration 20261208000100).
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

create schema tests;
grant usage on schema tests to anon, authenticated, service_role;
create function tests.as_service() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  execute 'set local role service_role';
end;
$$;
create function tests.as_postgres() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'set local role postgres';
end;
$$;

select is((select relrowsecurity from pg_class where oid = 'public.guest_history'::regclass), true, 'RLS is on');
select ok(not has_table_privilege('authenticated', 'public.guest_history', 'select'), 'players cannot read the history');
select ok(not has_table_privilege('anon', 'public.guest_history', 'select'), 'visitors cannot read the history');
select ok(
  not exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'guest_history'
                and column_name in ('user_id', 'nickname', 'email')),
  'the history holds no id or name'
);

insert into auth.users (id, aud, role, is_anonymous, created_at, last_sign_in_at) values
  -- Gone quiet 120 days ago, with games and a crew: removed, history written.
  ('c1000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', true, now() - interval '200 days', now() - interval '120 days'),
  -- Signed in 200 days ago, but answers Today's Spill: kept.
  ('c1000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', true, now() - interval '200 days', now() - interval '200 days'),
  -- Signed in 200 days ago, but its session refreshed yesterday: kept.
  ('c1000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', true, now() - interval '200 days', now() - interval '200 days'),
  -- Quiet for 60 days: kept (under 90).
  ('c1000000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', true, now() - interval '100 days', now() - interval '60 days');

insert into public.player_stats (user_id, games, wins, hosted, updated_at) values
  ('c1000000-0000-0000-0000-000000000001', 3, 1, 1, now() - interval '120 days');
insert into public.crews (id, name, invite_token, created_by) values
  ('c2000000-0000-0000-0000-000000000001', 'Test crew', 'test-crew-invite-token-1', 'c1000000-0000-0000-0000-000000000004');
insert into public.crew_members (crew_id, user_id, nickname, joined_at) values
  ('c2000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000001', 'Kojo', now() - interval '150 days');
insert into public.daily_answers (day, user_id, question_id, value, created_at)
select current_date - 1, 'c1000000-0000-0000-0000-000000000002', q.id, 'yes', now() - interval '1 day'
from public.questions q where q.pack_id = 'classic' limit 1;
insert into public.daily_answers (day, user_id, question_id, value, created_at)
select current_date - 130, 'c1000000-0000-0000-0000-000000000001', q.id, 'no', now() - interval '130 days'
from public.questions q where q.pack_id = 'classic' limit 1;
insert into auth.sessions (id, user_id, created_at, updated_at) values
  (gen_random_uuid(), 'c1000000-0000-0000-0000-000000000003', now() - interval '200 days', now() - interval '1 day');

select is(public.guest_last_active('c1000000-0000-0000-0000-000000000002', now() - interval '200 days', now() - interval '200 days')::date,
          current_date - 1, 'a Today''s Spill answer counts as activity');

select tests.as_service();
select lives_ok($$ select public.expire_rooms() $$, 'the daily job runs');
select tests.as_postgres();

select ok(not exists (select 1 from auth.users where id = 'c1000000-0000-0000-0000-000000000001'), 'a guest quiet for 90+ days is removed');
select ok(exists (select 1 from auth.users where id = 'c1000000-0000-0000-0000-000000000002'), 'a guest who plays Today''s Spill is kept');
select ok(exists (select 1 from auth.users where id = 'c1000000-0000-0000-0000-000000000003'), 'a guest whose session refreshed is kept');
select ok(exists (select 1 from auth.users where id = 'c1000000-0000-0000-0000-000000000004'), 'a guest quiet for 60 days is kept');
select ok(not exists (select 1 from public.player_stats where user_id = 'c1000000-0000-0000-0000-000000000001'), 'their stats go with them');
select ok(not exists (select 1 from public.crew_members where user_id = 'c1000000-0000-0000-0000-000000000001'), 'their crew membership goes with them');
select results_eq(
  $$ select played, games, wins, hosted, daily_days, crews, first_seen = current_date - 200
     from public.guest_history order by id desc limit 1 $$,
  $$ values (true, 3, 1, 1, 1, 1, true) $$,
  'an anonymous history row keeps their counts'
);
select ok(
  ((select public.admin_user_summary()) ->> 'allTimePlayers')::int >= 1,
  'the all-time player count includes removed guests'
);

select * from finish();
rollback;
