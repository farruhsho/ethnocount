-- ============================================================
-- 040: anon не может вызывать RPC (P0-7, миграция 099)
-- ============================================================
BEGIN;
SELECT plan(12);

SELECT tests.seed_ethnocount();

-- ── Каталог прав ─────────────────────────────────────────────
SELECT is(
  (SELECT array_agg(p.proname::text ORDER BY p.proname)
     FROM pg_proc p
     JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind IN ('f', 'p')
      AND has_function_privilege('anon', p.oid, 'EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM pg_depend d
                       WHERE d.classid = 'pg_proc'::regclass
                         AND d.objid = p.oid AND d.deptype = 'e')),
  ARRAY['is_system_initialized'],
  'anon может вызвать только public.is_system_initialized()');

SELECT ok(
  NOT has_function_privilege('anon',
    'public.adjust_balance(uuid,uuid,double precision,text,text,text,text,text,text)', 'EXECUTE'),
  'anon: нет EXECUTE на adjust_balance');

SELECT ok(
  NOT has_function_privilege('anon', 'public.issue_transfer(uuid)', 'EXECUTE'),
  'anon: нет EXECUTE на issue_transfer');

SELECT ok(
  has_function_privilege('authenticated',
    'public.adjust_balance(uuid,uuid,double precision,text,text,text,text,text,text)', 'EXECUTE'),
  'authenticated сохраняет EXECUTE на adjust_balance');

SELECT ok(
  has_function_privilege('authenticated', 'public.confirm_transfer(uuid,text,jsonb)', 'EXECUTE'),
  'authenticated сохраняет EXECUTE на confirm_transfer');

SELECT ok(
  has_function_privilege('service_role', 'public.issue_transfer(uuid)', 'EXECUTE'),
  'service_role сохраняет EXECUTE на issue_transfer');

-- ── Default privileges для новых функций ─────────────────────
CREATE FUNCTION public.__test_new_rpc() RETURNS int LANGUAGE sql AS $$ SELECT 1 $$;

SELECT ok(
  NOT has_function_privilege('anon', 'public.__test_new_rpc()', 'EXECUTE'),
  'Новая функция в public по умолчанию недоступна anon');

SELECT ok(
  has_function_privilege('authenticated', 'public.__test_new_rpc()', 'EXECUTE'),
  'Новая функция в public по умолчанию доступна authenticated');

-- ── Поведение под anon-ключом ────────────────────────────────
SELECT tests.clear_authentication();

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'adjustment', '', NULL, 'anon') $$,
  '42501', NULL,
  'anon не может вызвать adjust_balance');

SELECT throws_ok(
  $$ SELECT public.issue_transfer('00000000-0000-4000-c000-000000000001') $$,
  '42501', NULL,
  'anon не может вызвать issue_transfer');

SELECT throws_ok(
  $$ SELECT public.confirm_transfer('00000000-0000-4000-c000-000000000002', NULL, NULL) $$,
  '42501', NULL,
  'anon не может вызвать confirm_transfer');

SELECT is(
  public.is_system_initialized(),
  true,
  'anon может проверить, инициализирована ли система');

SELECT * FROM finish();
ROLLBACK;
