begin;
select plan(31);

-- fixtures (run as postgres/superuser)
insert into auth.users (id, instance_id, aud, role, email) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'a@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'b@test.local');
insert into public.exercises (id, slug, name, pattern, difficulty, status) values
  ('10000000-0000-0000-0000-000000000001', 'squat', 'Squat', 'squat', 'beginner', 'published'),
  ('10000000-0000-0000-0000-000000000002', 'secret-draft', 'Draft', 'squat', 'beginner', 'draft');
insert into public.entitlements (owner_id, tier, source) values ('00000000-0000-0000-0000-0000000000a1', 'free', 'default');

-- 1-2: RLS enabled and forced on every public table
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity), 0, 'RLS enabled on every public table');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r' and not c.relforcerowsecurity), 0, 'RLS forced on every public table');

-- 3: camera tracking cannot be validated for an unpublished exercise
select throws_ok($$update public.exercises set camera_tracking_status = 'validated' where slug = 'secret-draft'$$, '23514', null, 'validated camera tracking requires published exercise');

-- user A
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);

select lives_ok($$insert into public.workout_sessions (id, owner_id, title, started_at, client_operation_id)
  values ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', 'A day', now(), '30000000-0000-0000-0000-000000000001')$$, 'A creates own workout');
select throws_ok($$insert into public.workout_sessions (id, owner_id, title, started_at, client_operation_id)
  values ('20000000-0000-0000-0000-000000000009', '00000000-0000-0000-0000-0000000000b2', 'spoof', now(), '30000000-0000-0000-0000-000000000009')$$, '42501', null, 'A cannot insert a workout owned by B');

select is((select (public.confirm_set('40000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',0,5,60,'kg',8,'manual',now())).reps), 5, 'A confirms a set');
select is((select (public.confirm_set('40000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',0,5,60,'kg',8,'manual',now())).id)::text,
          '50000000-0000-0000-0000-000000000001', 'replaying the same operation returns the same row');
select is((select count(*)::int from public.workout_sets), 1, 'replay did not duplicate the set');
select throws_ok($$select public.confirm_set('40000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',0,6,60,'kg',8,'manual',now())$$, '22023', null, 'same key with different body is rejected');
select throws_ok($$select public.confirm_set('40000000-0000-0000-0000-000000000002','50000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',0,5,60,'kg',8,'manual',now())$$, '23505', null, 'duplicate set_index in a workout is rejected');
select throws_ok($$select public.confirm_set('40000000-0000-0000-0000-000000000003','50000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',1,5,-1,'kg',8,'manual',now())$$, '23514', null, 'negative weight rejected by constraint');

select lives_ok($$insert into public.rep_events (owner_id, set_id, seq, at_ms, provenance) values ('00000000-0000-0000-0000-0000000000a1','50000000-0000-0000-0000-000000000001',1,500,'camera')$$, 'A adds rep event');
select throws_ok($$update public.workout_sessions set owner_id = '00000000-0000-0000-0000-0000000000b2' where id = '20000000-0000-0000-0000-000000000001'$$, '42501', null, 'owner_id is immutable');

select is((select version from public.workout_sessions where id = '20000000-0000-0000-0000-000000000001'), 1, 'version starts at 1');
update public.workout_sessions set title = 'Renamed' where id = '20000000-0000-0000-0000-000000000001';
select is((select version from public.workout_sessions where id = '20000000-0000-0000-0000-000000000001'), 2, 'version increments on update');

-- catalog visibility
select is((select count(*)::int from public.exercises), 1, 'only published exercises visible');

-- server-only tables
select throws_ok($$insert into public.entitlements (owner_id, tier, source) values ('00000000-0000-0000-0000-0000000000a1','elite','admin_grant')$$, '42501', null, 'client cannot write entitlements');
select throws_ok($$select * from public.outbox_events$$, '42501', null, 'client cannot read outbox');
select throws_ok($$select * from public.audit_log$$, '42501', null, 'client cannot read audit log');
select throws_ok($$update public.consent_events set granted = false$$, '42501', null, 'consent history is append-only for clients');

-- user B
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}', true);
select is((select count(*)::int from public.workout_sessions), 0, 'B cannot see A workouts');
select is((select count(*)::int from public.workout_sets), 0, 'B cannot see A sets');
select is((select count(*)::int from public.rep_events), 0, 'B cannot see A rep events');
select is((select count(*)::int from public.entitlements), 0, 'B cannot see A entitlements');
select throws_ok($$select public.confirm_set('40000000-0000-0000-0000-000000000009','50000000-0000-0000-0000-000000000009','20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',3,5,60,'kg',8,'manual',now())$$, 'P0002', null, 'B cannot log sets into A workout');
select lives_ok($$update public.workout_sessions set title = 'hijack' where id = '20000000-0000-0000-0000-000000000001'$$, 'B update of A workout matches no rows');
select lives_ok($$delete from public.workout_sessions where id = '20000000-0000-0000-0000-000000000001'$$, 'B delete of A workout matches no rows');

-- outbox and audit (as superuser)
reset role;
select is((select title from public.workout_sessions where id = '20000000-0000-0000-0000-000000000001'), 'Renamed', 'A workout survived B update and delete attempts');
select is((select count(*)::int from public.outbox_events where event_type = 'set.confirmed'), 1, 'exactly one set.confirmed outbox event despite replay');
select lives_ok($$insert into public.audit_log (action) values ('test')$$, 'service can append audit');
select throws_ok($$update public.audit_log set action = 'x'$$, 'P0001', 'audit_log is append-only', 'audit log is immutable');

select * from finish();
rollback;
