-- ============================================================
-- 060: Профили пользователей и неизменяемость аудита
--      (P0-5 — миграция 093; аудит — миграция 098)
-- ============================================================
BEGIN;
SELECT plan(16);

SELECT tests.seed_ethnocount();

-- ── Призрак не может создать себе профиль ────────────────────
SELECT tests.authenticate_as('ghost');

SELECT throws_ok(
  $$ INSERT INTO public.users (id, email, role, is_active, assigned_branch_ids)
     VALUES (auth.uid(), 'ghost@test.local', 'creator', true, '{}') $$,
  '42501', NULL,
  'Призрак не может вставить себе профиль creator');

SELECT throws_ok(
  $$ INSERT INTO public.users (id, email, role, is_active)
     VALUES (auth.uid(), 'ghost@test.local', 'accountant', true) $$,
  '42501', NULL,
  'Призрак не может вставить себе даже профиль accountant');

SELECT throws_ok(
  $$ SELECT public.issue_transfer('00000000-0000-4000-c000-000000000001') $$,
  '42501', 'Профиль пользователя не найден — операция запрещена.',
  'require_actor: призрак получает понятную ошибку');

-- ── Бухгалтер не может создать чужой профиль ─────────────────
SELECT tests.authenticate_as('acc_a');
SELECT throws_ok(
  $$ INSERT INTO public.users (id, email, role, is_active)
     VALUES (gen_random_uuid(), 'x@test.local', 'director', true) $$,
  '42501', NULL,
  'Бухгалтер не может вставить профиль');

-- ── Регистрация: без автоповышения по email ──────────────────
RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);

SELECT tests.create_supabase_user('farruh', 'farruh@gmail.com',
  metadata => '{"signup_role":"creator"}');

SELECT is(
  (SELECT role FROM public.users WHERE id = tests.get_supabase_uid('farruh')),
  'accountant',
  'Регистрация farruh@gmail.com больше не даёт роль creator');

SELECT is(
  (SELECT is_active FROM public.users WHERE id = tests.get_supabase_uid('farruh')),
  false,
  'Самостоятельно зарегистрированный пользователь неактивен до активации');

-- ── require_actor (через публичные RPC: схема private клиентам недоступна) ──
SELECT tests.authenticate_as('acc_inactive');
SELECT throws_ok(
  $$ SELECT public.dispatch_transfer_to_courier(
       '00000000-0000-4000-c000-000000000005', NULL, NULL) $$,
  '42501', 'Учётная запись деактивирована — операция запрещена.',
  'require_actor: деактивированный пользователь отклонён');

SELECT tests.authenticate_as('acc_a');
SELECT throws_ok(
  $$ SELECT public.admin_delete_user(tests.get_supabase_uid('acc_fresh'), NULL) $$,
  '42501', 'Доступ запрещён: роль «accountant» не допускается для этой операции.',
  'require_actor: роль accountant не проходит фильтр creator/director');

-- ── admin_delete_user: история → деактивация ─────────────────
SELECT tests.authenticate_as('creator');

SELECT is(
  (SELECT public.admin_delete_user(tests.get_supabase_uid('acc_b'), 'увольнение') ->> 'mode'),
  'deactivated',
  'Пользователь с историей (создавал переводы) деактивируется, а не удаляется');

SELECT is(
  (SELECT public.admin_delete_user(tests.get_supabase_uid('acc_fresh'), 'ошибка заведения') ->> 'mode'),
  'deleted',
  'Пользователь без истории удаляется');

RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);

SELECT is(
  (SELECT is_active FROM public.users WHERE id = tests.get_supabase_uid('acc_b')),
  false,
  'Профиль пользователя с историей сохранён и деактивирован');

SELECT is(
  (SELECT count(*) FROM public.users WHERE id = tests.get_supabase_uid('acc_fresh')),
  0::bigint,
  'Профиль пользователя без истории удалён');

-- ── Аудит неизменяем даже для владельца таблицы ──────────────
INSERT INTO public.audit_logs (action, entity_type, entity_id, performed_by, details)
VALUES ('test.event', 'test', 'x', tests.get_supabase_uid('creator'), '{}');

SELECT throws_ok(
  $$ UPDATE public.audit_logs SET action = 'tampered' WHERE action = 'test.event' $$,
  '42501', NULL,
  'UPDATE audit_logs запрещён');

SELECT throws_ok(
  $$ DELETE FROM public.audit_logs WHERE action = 'test.event' $$,
  '42501', NULL,
  'DELETE audit_logs запрещён');

SELECT throws_ok(
  $$ TRUNCATE public.audit_logs $$,
  '42501', NULL,
  'TRUNCATE audit_logs запрещён');

-- Аварийный режим обслуживания (только явно, в транзакции).
SET LOCAL ethnocount.audit_maintenance = 'on';
SELECT lives_ok(
  $$ DELETE FROM public.audit_logs WHERE action = 'test.event' $$,
  'В режиме обслуживания DBA может удалить запись аудита');

SELECT * FROM finish();
ROLLBACK;
