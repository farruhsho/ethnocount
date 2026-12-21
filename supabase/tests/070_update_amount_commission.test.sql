-- ============================================================
-- 070: update_transfer_amount корректирует счёт комиссии и строку
--      commissions в режиме fromAccount (ACC-P0-2, миграция 096)
-- ============================================================
-- Фикстура T-06: 1000 USD, fromAccount, 1% → комиссия 10 на A_COMM
-- (баланс A_COMM = 50: 40 начальный + 10 комиссия), строка commissions = 10.
-- ============================================================
BEGIN;
SELECT plan(11);

SELECT tests.seed_ethnocount();

SELECT tests.authenticate_as('acc_b');
SELECT throws_ok(
  $$ SELECT public.update_transfer_amount(
       '00000000-0000-4000-c000-000000000006', 'NaN'::float8, NULL, NULL) $$,
  '22023', NULL,
  'NaN в новой сумме отклоняется');

SELECT tests.authenticate_as('acc_fresh');   -- филиал C: не from и не to
SELECT throws_ok(
  $$ SELECT public.update_transfer_amount(
       '00000000-0000-4000-c000-000000000006', 2000, NULL, NULL) $$,
  '42501', NULL,
  'Бухгалтер постороннего филиала не может менять сумму');

SELECT tests.authenticate_as('acc_a');
SELECT lives_ok(
  $$ SELECT public.update_transfer_amount(
       '00000000-0000-4000-c000-000000000006', 2000, NULL, 'Клиент довнёс') $$,
  'Изменение суммы 1000 → 2000 проходит');

RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);

SELECT is(
  (SELECT commission::numeric FROM public.transfers
    WHERE id = '00000000-0000-4000-c000-000000000006'),
  20::numeric,
  'Комиссия перевода пересчитана: 1% от 2000 = 20');

SELECT is(
  (SELECT balance::numeric FROM public.account_balances
    WHERE account_id = '00000000-0000-4000-b000-0000000000a2'),
  60::numeric,
  'Баланс счёта комиссии скорректирован на +10 (50 → 60)');

SELECT is(
  (SELECT sum(CASE type WHEN 'credit' THEN amount ELSE -amount END)::numeric
     FROM public.ledger_entries
    WHERE account_id = '00000000-0000-4000-b000-0000000000a2'
      AND reference_type = 'commission'
      AND reference_id = '00000000-0000-4000-c000-000000000006'),
  20::numeric,
  'Нетто журнала комиссии по переводу = новой комиссии');

SELECT is(
  (SELECT amount::numeric FROM public.commissions
    WHERE transfer_id = '00000000-0000-4000-c000-000000000006'),
  20::numeric,
  'Строка commissions обновлена');

SELECT is(
  (SELECT balance::numeric FROM public.account_balances
    WHERE account_id = '00000000-0000-4000-b000-0000000000a1'),
  9000::numeric,
  'Счёт-источник списан на разницу (10000 − 1000)');

SELECT is(
  (SELECT converted_amount::numeric FROM public.transfers
    WHERE id = '00000000-0000-4000-c000-000000000006'),
  2000::numeric,
  'converted_amount пересчитан (fromAccount: получателю вся сумма)');

-- Уменьшение комиссии при пустом счёте комиссии не уводит его в минус.
UPDATE public.account_balances SET balance = 5
 WHERE account_id = '00000000-0000-4000-b000-0000000000a2';

SELECT tests.authenticate_as('creator');
SELECT throws_like(
  $$ SELECT public.update_transfer_amount(
       '00000000-0000-4000-c000-000000000006', 100, NULL, NULL) $$,
  'Недостаточно средств на счёте комиссии%',
  'Сторно комиссии не уводит счёт комиссии в минус');

RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);

SELECT is(
  (SELECT amount::numeric FROM public.transfers
    WHERE id = '00000000-0000-4000-c000-000000000006'),
  2000::numeric,
  'Неудачная корректировка не изменила перевод');

SELECT * FROM finish();
ROLLBACK;
