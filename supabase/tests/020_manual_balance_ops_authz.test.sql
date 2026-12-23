-- ============================================================
-- 020: adjust_balance / import_bank_transactions — права и валидация
--      (P0-3 / ACC-P0-3, миграция 094)
-- ============================================================
BEGIN;
SELECT plan(28);

SELECT tests.seed_ethnocount();

-- ── Права ────────────────────────────────────────────────────
SELECT tests.authenticate_as('acc_a');
SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'adjustment', '', NULL, 'Эмиссия') $$,
  '42501', NULL,
  'Бухгалтер без права canBranchTopUp не может менять баланс');

SELECT tests.authenticate_as('acc_a_topup');
SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-b000-0000000000b1',
       100, 'USD', 'credit', 'adjustment', '', NULL, 'Чужой филиал') $$,
  '42501', NULL,
  'Бухгалтер с canBranchTopUp не может менять баланс чужого филиала');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'openingBalance', '', NULL, 'Начальный') $$,
  '42501', NULL,
  'Начальный баланс — только creator/director');

SELECT lives_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'adjustment', '', NULL, 'Пополнение без источника') $$,
  'Бухгалтер с canBranchTopUp пополняет счёт своего филиала');

SELECT tests.authenticate_as('acc_inactive');
SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'adjustment', '', NULL, 'Деактивирован') $$,
  '42501', NULL,
  'Деактивированный пользователь не может менять баланс');

SELECT tests.authenticate_as('ghost');
SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'adjustment', '', NULL, 'Призрак') $$,
  '42501', NULL,
  'Призрак (без профиля) не может менять баланс');

-- ── Валидация (от creator'а) ─────────────────────────────────
SELECT tests.authenticate_as('creator');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000b1',
       100, 'USD', 'credit', 'adjustment', '', NULL, 'Не тот филиал') $$,
  '22023', NULL,
  'Счёт должен принадлежать указанному филиалу');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'EUR', 'credit', 'adjustment', '', NULL, 'Не та валюта') $$,
  '22023', NULL,
  'Валюта операции должна совпадать с валютой счёта');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'transfer', '', NULL, 'Подделка перевода') $$,
  '22023', NULL,
  'reference_type вне белого списка запрещён');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'adjustment', '00000000-0000-4000-c000-000000000001', NULL, 'Ссылка') $$,
  '22023', NULL,
  'Ручная операция не может ссылаться на перевод');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       'NaN'::float8, 'USD', 'credit', 'adjustment', '', NULL, 'NaN') $$,
  '22023', NULL,
  'NaN отклоняется');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       'Infinity'::float8, 'USD', 'credit', 'adjustment', '', NULL, 'Inf') $$,
  '22023', NULL,
  'Infinity отклоняется');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       1e13, 'USD', 'credit', 'adjustment', '', NULL, 'Кап') $$,
  '22023', NULL,
  'Сумма больше 1e12 отклоняется');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       -5, 'USD', 'credit', 'adjustment', '', NULL, 'Минус') $$,
  '22023', NULL,
  'Отрицательная сумма отклоняется');

SELECT throws_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       100, 'USD', 'credit', 'adjustment', '', NULL, '   ') $$,
  '22023', NULL,
  'Причина (описание) обязательна');

SELECT throws_like(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-b000-0000000000b4',
       10, 'EUR', 'debit', 'adjustment', '', NULL, 'Списание без строки баланса') $$,
  'Insufficient funds%',
  'Дебет счёта без строки баланса не уводит его в минус');

SELECT lives_ok(
  $$ SELECT public.adjust_balance(
       '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-b000-0000000000b2',
       5000, 'KZT', 'credit', 'openingBalance', '', NULL, 'Начальный остаток KZT') $$,
  'Creator устанавливает начальный баланс');

-- ── Проверка результатов (от владельца) ──────────────────────
RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);

SELECT is(
  (SELECT balance::numeric FROM public.account_balances
    WHERE account_id = '00000000-0000-4000-b000-0000000000a1'),
  10100::numeric,
  'Пополнение бухгалтером отразилось в балансе A_USD');

SELECT is(
  (SELECT count(*) FROM public.audit_logs
    WHERE action = 'balance.manual_adjust'
      AND entity_id IN ('00000000-0000-4000-b000-0000000000a1',
                        '00000000-0000-4000-b000-0000000000b2')),
  2::bigint,
  'Каждая ручная операция записана в audit_logs');

SELECT is(
  (SELECT count(*) FROM public.ledger_entries
    WHERE account_id = '00000000-0000-4000-b000-0000000000b2'
      AND reference_type = 'openingBalance' AND amount = 5000),
  1::bigint,
  'Ручная операция записана в журнал');

-- ── import_bank_transactions ─────────────────────────────────
SELECT tests.authenticate_as('acc_a');
SELECT throws_ok(
  $$ SELECT public.import_bank_transactions(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       '[{"amount": 10, "currency": "USD", "type": "credit", "description": "x"}]'::jsonb) $$,
  '42501', NULL,
  'Импорт выписки без права canBankImport запрещён');

SELECT tests.authenticate_as('acc_a_topup');
SELECT throws_ok(
  $$ SELECT public.import_bank_transactions(
       '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-b000-0000000000b1',
       '[{"amount": 10, "currency": "USD", "type": "credit", "description": "x"}]'::jsonb) $$,
  '42501', NULL,
  'Импорт выписки в чужой филиал запрещён');

SELECT throws_ok(
  $$ SELECT public.import_bank_transactions(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       '[{"amount": 10, "currency": "EUR", "type": "credit", "description": "x"}]'::jsonb) $$,
  '22023', NULL,
  'Строка выписки в чужой валюте отклоняется');

SELECT throws_ok(
  $$ SELECT public.import_bank_transactions(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       '[]'::jsonb) $$,
  '22023', NULL,
  'Пустая выписка отклоняется');

SELECT is(
  (SELECT (public.import_bank_transactions(
       '00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
       '[{"amount": 10, "currency": "", "type": "credit", "description": "in"},
         {"amount": 4,  "type": "debit", "description": "fee"}]'::jsonb) ->> 'count')::int),
  2,
  'Импорт своей выписки (пустая валюта = валюта счёта) проходит');

-- Синонимы валют из выписок российских банков: RUR и цифровые ISO-коды.
SELECT tests.authenticate_as('creator');
SELECT is(
  (SELECT (public.import_bank_transactions(
       '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-b000-0000000000b3',
       '[{"amount": 100, "currency": "RUR", "type": "credit", "description": "rur"},
         {"amount": 50,  "currency": "810", "type": "credit", "description": "810"},
         {"amount": 5,   "currency": " rub ", "type": "debit", "description": "rub"}]'::jsonb) ->> 'count')::int),
  3,
  'RUR / 810 / « rub » на RUB-счёте принимаются как RUB');

SELECT throws_ok(
  $$ SELECT public.import_bank_transactions(
       '00000000-0000-4000-a000-00000000000b', '00000000-0000-4000-b000-0000000000b1',
       '[{"amount": 10, "currency": "810", "type": "credit", "description": "x"}]'::jsonb) $$,
  '22023', NULL,
  'Рубли (810) на USD-счёт не импортируются');

RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);

SELECT is(
  (SELECT count(*) FROM public.audit_logs
    WHERE action = 'balance.bank_import'
      AND entity_id = '00000000-0000-4000-b000-0000000000a1'),
  1::bigint,
  'Импорт выписки записан в audit_logs');

SELECT * FROM finish();
ROLLBACK;
