-- ============================================================
-- 080: отчёты по филиалам и лимиты полей (миграция 108)
-- ============================================================
-- Фикстура: в commissions уже есть 10 USD филиала A, добавляем 10 USD
-- филиала B. Бухгалтер A не должен видеть B ни при NULL, ни при явном
-- запросе; creator и director видят оба.
-- ============================================================
BEGIN;
SELECT plan(10);

SELECT tests.seed_ethnocount();
INSERT INTO commissions (branch_id, amount, currency)
VALUES ('00000000-0000-4000-a000-00000000000b', 10, 'USD');

SELECT tests.authenticate_as('acc_a');
SELECT is(
  (SELECT string_agg(branch_code, ',') FROM public.commission_profit_by_branch()),
  'TA',
  'acc_a: commission_profit_by_branch(NULL) — только свой филиал');
SELECT is(
  (SELECT count(*) FROM public.commission_profit_by_branch(
     NULL, NULL, ARRAY['00000000-0000-4000-a000-00000000000b'::uuid])),
  0::bigint,
  'acc_a: запрос чужого филиала возвращает пусто');
SELECT is(
  (SELECT sum(total_commission) FROM public.commission_profit_totals()),
  10::double precision,
  'acc_a: commission_profit_totals без чужого филиала');

SELECT tests.authenticate_as('creator');
SELECT is(
  (SELECT string_agg(branch_code, ',' ORDER BY branch_code)
     FROM public.commission_profit_by_branch()),
  'TA,TB',
  'creator: видит все филиалы');

SELECT tests.authenticate_as('director');
SELECT is(
  (SELECT string_agg(branch_code, ',' ORDER BY branch_code)
     FROM public.commission_profit_by_branch()),
  'TA,TB',
  'director: видит все филиалы, как и раньше в приложении');

SELECT tests.clear_authentication();
RESET role;

SELECT throws_ok(
  $$INSERT INTO clients (client_code, name, phone, country, currency, branch_id, created_by)
    VALUES ('T080-1', repeat('a', 201), '', '', 'USD',
            '00000000-0000-4000-a000-00000000000a',
            (SELECT id FROM users WHERE role = 'creator' LIMIT 1))$$,
  '23514', NULL, 'имя клиента длиннее 200 символов отклоняется');
SELECT throws_ok(
  $$INSERT INTO clients (client_code, name, phone, country, currency, branch_id, created_by)
    VALUES ('T080-2', '   ', '', '', 'USD',
            '00000000-0000-4000-a000-00000000000a',
            (SELECT id FROM users WHERE role = 'creator' LIMIT 1))$$,
  '23514', NULL, 'пустое имя клиента отклоняется');
SELECT throws_ok(
  $$INSERT INTO clients (client_code, name, phone, country, currency, branch_id, created_by)
    VALUES ('T080-3', 'Клиент', 'abc123', '', 'USD',
            '00000000-0000-4000-a000-00000000000a',
            (SELECT id FROM users WHERE role = 'creator' LIMIT 1))$$,
  '23514', NULL, 'телефон с буквами отклоняется');
SELECT lives_ok(
  $$INSERT INTO clients (client_code, name, phone, country, currency, branch_id, created_by)
    VALUES ('T080-4', 'Клиент', '+998 (90) 123-45-67', 'UZ', 'USD',
            '00000000-0000-4000-a000-00000000000a',
            (SELECT id FROM users WHERE role = 'creator' LIMIT 1))$$,
  'нормальный клиент сохраняется');

-- Старая длинная строка не мешает менять другие поля.
ALTER TABLE clients DISABLE TRIGGER trg_field_limits;
UPDATE clients SET name = repeat('b', 300) WHERE client_code = 'T080-4';
ALTER TABLE clients ENABLE TRIGGER trg_field_limits;
SELECT lives_ok(
  $$UPDATE clients SET country = 'KZ' WHERE client_code = 'T080-4'$$,
  'обновление другого поля у старой длинной строки проходит');

SELECT * FROM finish();
ROLLBACK;
