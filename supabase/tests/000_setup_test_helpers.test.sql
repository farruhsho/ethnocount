-- ============================================================
-- 000: Хелперы для pgTAP-тестов EthnoLogistics
-- ============================================================
-- Запускается ПЕРВЫМ (pg_prove сортирует файлы по имени). Создаёт схему
-- tests с функциями аутентификации и фикстурой. Объекты схемы tests
-- создаются вне транзакции теста и остаются в ЛОКАЛЬНОЙ БД (`supabase
-- start`) — это тестовая инфраструктура, в миграции она не входит.
--
-- Функции create_supabase_user / get_supabase_user / get_supabase_uid /
-- authenticate_as / authenticate_as_service_role / clear_authentication /
-- rls_enabled — минимальная адаптация supabase-test-helpers от Basejump:
--   https://github.com/usebasejump/supabase-test-helpers
--   Copyright (c) 2023 Basejump (Tiniscule Inc.)
--   Распространяется по лицензии MIT:
--   Permission is hereby granted, free of charge, to any person obtaining a
--   copy of this software and associated documentation files (the
--   "Software"), to deal in the Software without restriction, including
--   without limitation the rights to use, copy, modify, merge, publish,
--   distribute, sublicense, and/or sell copies of the Software, and to
--   permit persons to whom the Software is furnished to do so, subject to
--   the following conditions: The above copyright notice and this
--   permission notice shall be included in all copies or substantial
--   portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT
--   WARRANTY OF ANY KIND, EXPRESS OR IMPLIED.
-- Изменения: gen_random_uuid() вместо uuid_generate_v4(); без колонки phone
-- (не зависит от версии схемы GoTrue); clear_authentication очищает claims
-- пустой строкой; добавлена фикстура tests.seed_ethnocount().
-- ============================================================

CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

CREATE SCHEMA IF NOT EXISTS tests;
GRANT USAGE ON SCHEMA tests TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA tests GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;

-- ─── Пользователи ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION tests.create_supabase_user(
  identifier text,
  email      text  DEFAULT NULL,
  metadata   jsonb DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = auth, pg_temp
AS $$
DECLARE
  v_user_id uuid := gen_random_uuid();
BEGIN
  INSERT INTO auth.users (id, email, raw_user_meta_data, raw_app_meta_data)
  VALUES (
    v_user_id,
    COALESCE(email, v_user_id::text || '@test.local'),
    jsonb_build_object('test_identifier', identifier) || COALESCE(metadata, '{}'::jsonb),
    '{}'::jsonb
  );
  RETURN v_user_id;
END;
$$;

CREATE OR REPLACE FUNCTION tests.get_supabase_user(identifier text)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = auth, pg_temp
AS $$
DECLARE
  v_user json;
BEGIN
  SELECT json_build_object(
           'id', id,
           'email', email,
           'raw_user_meta_data', raw_user_meta_data,
           'raw_app_meta_data', raw_app_meta_data)
    INTO v_user
    FROM auth.users
   WHERE raw_user_meta_data ->> 'test_identifier' = identifier
   LIMIT 1;
  IF v_user IS NULL OR v_user -> 'id' IS NULL THEN
    RAISE EXCEPTION 'User with identifier % not found', identifier;
  END IF;
  RETURN v_user;
END;
$$;

CREATE OR REPLACE FUNCTION tests.get_supabase_uid(identifier text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = auth, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  SELECT id INTO v_id
    FROM auth.users
   WHERE raw_user_meta_data ->> 'test_identifier' = identifier
   LIMIT 1;
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'User with identifier % not found', identifier;
  END IF;
  RETURN v_id;
END;
$$;

-- ─── Переключение роли / JWT ────────────────────────────────
CREATE OR REPLACE FUNCTION tests.authenticate_as(identifier text)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  v_user json;
BEGIN
  v_user := tests.get_supabase_user(identifier);
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claims', json_build_object(
    'sub',           v_user ->> 'id',
    'role',          'authenticated',
    'email',         v_user ->> 'email',
    'user_metadata', v_user -> 'raw_user_meta_data',
    'app_metadata',  v_user -> 'raw_app_meta_data'
  )::text, true);
END;
$$;

CREATE OR REPLACE FUNCTION tests.authenticate_as_service_role()
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  PERFORM set_config('role', 'service_role', true);
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
END;
$$;

-- Анонимный клиент (anon-ключ без JWT пользователя).
CREATE OR REPLACE FUNCTION tests.clear_authentication()
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  PERFORM set_config('role', 'anon', true);
  PERFORM set_config('request.jwt.claims', '', true);
END;
$$;

CREATE OR REPLACE FUNCTION tests.rls_enabled(testing_schema text)
RETURNS text
LANGUAGE sql
AS $$
  SELECT is(
    (SELECT count(*)
       FROM pg_class c
       JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = testing_schema
        AND c.relkind = 'r'
        AND c.relrowsecurity = false),
    0::bigint,
    'Во всех таблицах схемы ' || testing_schema || ' включён RLS'
  );
$$;

-- ─── Фикстура EthnoLogistics ────────────────────────────────
-- Вызывать ОТ ВЛАДЕЛЬЦА (postgres), без JWT, внутри транзакции теста:
--   BEGIN; SELECT tests.seed_ethnocount(); ... ROLLBACK;
--
-- Филиалы:  A …0a, B …0b, C …0c
-- Счета:    A_USD …a1 (10 000), A_COMM …a2 (50, счёт комиссии),
--           B_USD …b1 (5 000), B_KZT …b2 (0), B_RUB …b3 (0),
--           B_EUR …b4 (БЕЗ строки баланса), C_USD …c1 (1 000)
-- Пользователи (test_identifier): creator, director (без филиалов),
--   acc_a (A, без спец-прав), acc_a_topup (A, canBranchTopUp+canBankImport),
--   acc_b (B), acc_inactive (A, is_active=false), acc_fresh (без истории),
--   ghost (auth-аккаунт без профиля).
-- Переводы (…c000-0000000000NN):
--   01 A→B toDelivery 100 USD на B_USD                 — выдача
--   02 A→B created 1000 USD fromTransfer 1% (=10)      — приём на B_KZT
--   03 A→B created 100 USD fromSender 0                — приём на B_RUB (обратный курс)
--   04 B→C toDelivery 50 USD (created_by acc_b)        — чужой филиал
--   05 A→B toDelivery 70 USD                           — курьер
--   06 A→B toDelivery 1000 USD fromAccount 1% (=10, A_COMM) — изменение суммы
--   07 A→B created 1000 USD fromTransfer 1%, to_currency KZT — приём на B_USD
-- Курсы: USD→KZT 520; RUB→USD 0.0125 (обратная пара USD→RUB = 80).
CREATE OR REPLACE FUNCTION tests.seed_ethnocount()
RETURNS void
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
  c_branch_a constant uuid := '00000000-0000-4000-a000-00000000000a';
  c_branch_b constant uuid := '00000000-0000-4000-a000-00000000000b';
  c_branch_c constant uuid := '00000000-0000-4000-a000-00000000000c';
  c_a_usd    constant uuid := '00000000-0000-4000-b000-0000000000a1';
  c_a_comm   constant uuid := '00000000-0000-4000-b000-0000000000a2';
  c_b_usd    constant uuid := '00000000-0000-4000-b000-0000000000b1';
  c_b_kzt    constant uuid := '00000000-0000-4000-b000-0000000000b2';
  c_b_rub    constant uuid := '00000000-0000-4000-b000-0000000000b3';
  c_b_eur    constant uuid := '00000000-0000-4000-b000-0000000000b4';
  c_c_usd    constant uuid := '00000000-0000-4000-b000-0000000000c1';
  v_creator uuid;
  v_director uuid;
  v_acc_a uuid;
  v_acc_a_topup uuid;
  v_acc_b uuid;
  v_acc_inactive uuid;
  v_acc_fresh uuid;
  v_ghost uuid;
BEGIN
  -- Без JWT: триггеры-стражи пропускают системные вставки.
  PERFORM set_config('request.jwt.claims', '', true);

  -- ── Пользователи (триггер handle_new_user создаёт профили) ──
  v_creator      := tests.create_supabase_user('creator',      'creator@test.local',
                      metadata => '{"signup_role":"creator","display_name":"Creator"}');
  v_director     := tests.create_supabase_user('director',     'director@test.local');
  v_acc_a        := tests.create_supabase_user('acc_a',        'acc_a@test.local');
  v_acc_a_topup  := tests.create_supabase_user('acc_a_topup',  'acc_a_topup@test.local');
  v_acc_b        := tests.create_supabase_user('acc_b',        'acc_b@test.local');
  v_acc_inactive := tests.create_supabase_user('acc_inactive', 'acc_inactive@test.local');
  v_acc_fresh    := tests.create_supabase_user('acc_fresh',    'acc_fresh@test.local');
  v_ghost        := tests.create_supabase_user('ghost',        'ghost@test.local');

  -- ── Филиалы и счета ──
  INSERT INTO branches (id, name, code, base_currency) VALUES
    (c_branch_a, 'Тест A', 'TA', 'USD'),
    (c_branch_b, 'Тест B', 'TB', 'USD'),
    (c_branch_c, 'Тест C', 'TC', 'USD');

  INSERT INTO branch_accounts (id, branch_id, name, type, currency) VALUES
    (c_a_usd,  c_branch_a, 'A касса USD',    'cash', 'USD'),
    (c_a_comm, c_branch_a, 'A комиссии USD', 'cash', 'USD'),
    (c_b_usd,  c_branch_b, 'B касса USD',    'cash', 'USD'),
    (c_b_kzt,  c_branch_b, 'B касса KZT',    'cash', 'KZT'),
    (c_b_rub,  c_branch_b, 'B касса RUB',    'cash', 'RUB'),
    (c_b_eur,  c_branch_b, 'B касса EUR',    'cash', 'EUR'),
    (c_c_usd,  c_branch_c, 'C касса USD',    'cash', 'USD');

  INSERT INTO account_balances (account_id, branch_id, balance, currency) VALUES
    (c_a_usd,  c_branch_a, 10000, 'USD'),
    (c_a_comm, c_branch_a,    50, 'USD'),
    (c_b_usd,  c_branch_b,  5000, 'USD'),
    (c_b_kzt,  c_branch_b,     0, 'KZT'),
    (c_b_rub,  c_branch_b,     0, 'RUB'),
    (c_c_usd,  c_branch_c,  1000, 'USD');

  -- ── Роли / филиалы / права ──
  UPDATE users SET role = 'creator', is_active = true, assigned_branch_ids = '{}'
   WHERE id = v_creator;
  UPDATE users SET role = 'director', is_active = true, assigned_branch_ids = '{}'
   WHERE id = v_director;
  UPDATE users SET role = 'accountant', is_active = true,
                   assigned_branch_ids = ARRAY[c_branch_a::text]
   WHERE id = v_acc_a;
  UPDATE users SET role = 'accountant', is_active = true,
                   assigned_branch_ids = ARRAY[c_branch_a::text],
                   permissions = permissions
                     || '{"canBranchTopUp": true, "canBankImport": true}'::jsonb
   WHERE id = v_acc_a_topup;
  UPDATE users SET role = 'accountant', is_active = true,
                   assigned_branch_ids = ARRAY[c_branch_b::text]
   WHERE id = v_acc_b;
  UPDATE users SET role = 'accountant', is_active = false,
                   assigned_branch_ids = ARRAY[c_branch_a::text],
                   permissions = permissions
                     || '{"canBranchTopUp": true, "canBankImport": true}'::jsonb
   WHERE id = v_acc_inactive;
  UPDATE users SET role = 'accountant', is_active = true,
                   assigned_branch_ids = ARRAY[c_branch_c::text]
   WHERE id = v_acc_fresh;
  -- Призрак: auth-аккаунт есть, профиля нет (как после старого admin-delete-user).
  DELETE FROM users WHERE id = v_ghost;

  -- ── Журнал: начальные остатки ──
  INSERT INTO ledger_entries (branch_id, account_id, type, amount, currency,
                              reference_type, reference_id, description, created_by) VALUES
    (c_branch_a, c_a_usd,  'credit', 10000, 'USD', 'openingBalance', '', 'Начальный', v_creator),
    (c_branch_a, c_a_comm, 'credit',    40, 'USD', 'openingBalance', '', 'Начальный', v_creator),
    (c_branch_b, c_b_usd,  'credit',  5000, 'USD', 'openingBalance', '', 'Начальный', v_creator),
    (c_branch_c, c_c_usd,  'credit',  1000, 'USD', 'openingBalance', '', 'Начальный', v_creator);

  -- ── Курсы ──
  INSERT INTO exchange_rates (from_currency, to_currency, rate, set_by) VALUES
    ('USD', 'KZT', 520,    v_creator),
    ('RUB', 'USD', 0.0125, v_creator);

  -- ── Переводы ──
  INSERT INTO transfers (
    id, transaction_code, from_branch_id, to_branch_id, from_account_id, to_account_id,
    amount, currency, to_currency, exchange_rate, converted_amount,
    commission, commission_currency, commission_type, commission_value, commission_mode,
    commission_account_id, status, created_by, idempotency_key
  ) VALUES
    ('00000000-0000-4000-c000-000000000001', 'T-01', c_branch_a, c_branch_b, c_a_usd, c_b_usd::text,
       100, 'USD', 'USD', 1, 100, 0, 'USD', 'fixed', 0, 'fromSender',
       NULL, 'toDelivery', v_acc_a, 'test-01'),
    ('00000000-0000-4000-c000-000000000002', 'T-02', c_branch_a, c_branch_b, c_a_usd, '',
       1000, 'USD', 'USD', 1, 990, 10, 'USD', 'percentage', 1, 'fromTransfer',
       NULL, 'created', v_acc_a, 'test-02'),
    ('00000000-0000-4000-c000-000000000003', 'T-03', c_branch_a, c_branch_b, c_a_usd, '',
       100, 'USD', 'USD', 1, 100, 0, 'USD', 'fixed', 0, 'fromSender',
       NULL, 'created', v_acc_a, 'test-03'),
    ('00000000-0000-4000-c000-000000000004', 'T-04', c_branch_b, c_branch_c, c_b_usd, c_c_usd::text,
       50, 'USD', 'USD', 1, 50, 0, 'USD', 'fixed', 0, 'fromSender',
       NULL, 'toDelivery', v_acc_b, 'test-04'),
    ('00000000-0000-4000-c000-000000000005', 'T-05', c_branch_a, c_branch_b, c_a_usd, c_b_usd::text,
       70, 'USD', 'USD', 1, 70, 0, 'USD', 'fixed', 0, 'fromSender',
       NULL, 'toDelivery', v_acc_a, 'test-05'),
    ('00000000-0000-4000-c000-000000000006', 'T-06', c_branch_a, c_branch_b, c_a_usd, c_b_usd::text,
       1000, 'USD', 'USD', 1, 1000, 10, 'USD', 'percentage', 1, 'fromAccount',
       c_a_comm, 'toDelivery', v_acc_a, 'test-06'),
    ('00000000-0000-4000-c000-000000000007', 'T-07', c_branch_a, c_branch_b, c_a_usd, '',
       1000, 'USD', 'KZT', 520, 514800, 10, 'USD', 'percentage', 1, 'fromTransfer',
       NULL, 'created', v_acc_a, 'test-07');

  -- Журнал по переводам (как после create_transfer) + комиссия T-06.
  INSERT INTO ledger_entries (branch_id, account_id, type, amount, currency,
                              reference_type, reference_id, transaction_code, description, created_by) VALUES
    (c_branch_a, c_a_usd,  'debit',   100, 'USD', 'transfer',   '00000000-0000-4000-c000-000000000001', 'T-01', 'Перевод T-01', v_acc_a),
    (c_branch_a, c_a_usd,  'debit',  1000, 'USD', 'transfer',   '00000000-0000-4000-c000-000000000002', 'T-02', 'Перевод T-02', v_acc_a),
    (c_branch_a, c_a_usd,  'debit',   100, 'USD', 'transfer',   '00000000-0000-4000-c000-000000000003', 'T-03', 'Перевод T-03', v_acc_a),
    (c_branch_b, c_b_usd,  'debit',    50, 'USD', 'transfer',   '00000000-0000-4000-c000-000000000004', 'T-04', 'Перевод T-04', v_acc_b),
    (c_branch_a, c_a_usd,  'debit',    70, 'USD', 'transfer',   '00000000-0000-4000-c000-000000000005', 'T-05', 'Перевод T-05', v_acc_a),
    (c_branch_a, c_a_usd,  'debit',  1000, 'USD', 'transfer',   '00000000-0000-4000-c000-000000000006', 'T-06', 'Перевод T-06', v_acc_a),
    (c_branch_a, c_a_comm, 'credit',   10, 'USD', 'commission', '00000000-0000-4000-c000-000000000006', 'T-06', 'Доход: комиссия T-06', v_acc_a),
    (c_branch_a, c_a_usd,  'debit',  1000, 'USD', 'transfer',   '00000000-0000-4000-c000-000000000007', 'T-07', 'Перевод T-07', v_acc_a);

  -- Строка аналитики комиссии T-06 (как после confirm_transfer).
  INSERT INTO commissions (transfer_id, branch_id, amount, currency, type)
  VALUES ('00000000-0000-4000-c000-000000000006', c_branch_a, 10, 'USD', 'percentage');
END;
$$;

-- Явные права (099 отзывает EXECUTE у PUBLIC по умолчанию).
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA tests TO anon, authenticated, service_role;
REVOKE EXECUTE ON FUNCTION tests.seed_ethnocount() FROM anon, authenticated, service_role;

-- pgTAP: функции утверждений вызываются ПОСЛЕ переключения на роль
-- authenticated/anon. Если расширение создано ролью, у которой 099 отозвал
-- EXECUTE для PUBLIC по умолчанию, — выдаём явно (ошибку прав игнорируем:
-- значит, владелец другой и PUBLIC-права у функций сохранились).
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS sig
      FROM pg_proc p
      JOIN pg_depend d ON d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
      JOIN pg_extension e ON e.oid = d.refobjid AND e.extname = 'pgtap'
  LOOP
    BEGIN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated, service_role', r.sig);
    EXCEPTION WHEN insufficient_privilege THEN
      NULL;
    END;
  END LOOP;
END
$$;

BEGIN;
SELECT plan(3);
SELECT has_function('tests', 'seed_ethnocount', 'Фикстура tests.seed_ethnocount() установлена');
SELECT has_function('tests', 'authenticate_as', ARRAY['text'], 'Хелпер tests.authenticate_as(text) установлен');
SELECT lives_ok($$ SELECT tests.seed_ethnocount() $$, 'Фикстура разворачивается без ошибок');
SELECT * FROM finish();
ROLLBACK;
