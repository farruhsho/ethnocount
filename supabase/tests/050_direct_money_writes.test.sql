-- ============================================================
-- 050: Деньги пишутся только через RPC (P0-4, миграция 097)
-- ============================================================
BEGIN;
SELECT plan(12);

SELECT tests.seed_ethnocount();

SELECT tests.authenticate_as('acc_a');

SELECT throws_ok(
  $$ INSERT INTO public.ledger_entries
       (branch_id, account_id, type, amount, currency, reference_type, reference_id, description, created_by)
     VALUES ('00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-b000-0000000000a1',
             'credit', 1000000, 'USD', 'transfer', '00000000-0000-4000-c000-000000000001',
             'подделка', auth.uid()) $$,
  '42501', NULL,
  'Прямой INSERT в ledger_entries запрещён');

SELECT throws_ok(
  $$ UPDATE public.ledger_entries SET amount = 1
      WHERE branch_id = '00000000-0000-4000-a000-00000000000a' $$,
  '42501', NULL,
  'Прямой UPDATE ledger_entries запрещён');

SELECT throws_ok(
  $$ DELETE FROM public.ledger_entries
      WHERE branch_id = '00000000-0000-4000-a000-00000000000a' $$,
  '42501', NULL,
  'Прямой DELETE ledger_entries запрещён');

SELECT throws_ok(
  $$ INSERT INTO public.transfers
       (from_branch_id, to_branch_id, from_account_id, amount, currency, created_by, idempotency_key)
     VALUES ('00000000-0000-4000-a000-00000000000a', '00000000-0000-4000-a000-00000000000b',
             '00000000-0000-4000-b000-0000000000a1', 1, 'USD', auth.uid(), 'direct-insert') $$,
  '42501', NULL,
  'Прямой INSERT перевода запрещён');

SELECT throws_ok(
  $$ UPDATE public.transfers SET amount = 1
      WHERE id = '00000000-0000-4000-c000-000000000001' $$,
  '42501', NULL,
  'Прямой UPDATE суммы перевода запрещён');

SELECT throws_ok(
  $$ UPDATE public.transfers SET to_currency = 'KZT', to_account_id = '00000000-0000-4000-b000-0000000000b2'
      WHERE id = '00000000-0000-4000-c000-000000000001' $$,
  '42501', NULL,
  'Прямая смена валюты/счёта получения запрещена');

SELECT throws_ok(
  $$ UPDATE public.transfers SET status = 'delivered'
      WHERE id = '00000000-0000-4000-c000-000000000001' $$,
  '42501', NULL,
  'Прямая смена статуса перевода запрещена');

SELECT throws_ok(
  $$ DELETE FROM public.transfers WHERE id = '00000000-0000-4000-c000-000000000001' $$,
  '42501', NULL,
  'Прямое удаление перевода запрещено');

SELECT lives_ok(
  $$ UPDATE public.transfers
        SET description = 'Новое описание', receiver_phone = '+77000000000'
      WHERE id = '00000000-0000-4000-c000-000000000001' $$,
  'Метаданные перевода (описание, контакты) по-прежнему правятся напрямую');

-- creator тоже не может писать кэш балансов напрямую.
SELECT tests.authenticate_as('creator');
SELECT throws_ok(
  $$ UPDATE public.account_balances SET balance = 1e9
      WHERE account_id = '00000000-0000-4000-b000-0000000000a1' $$,
  '42501', NULL,
  'Прямой UPDATE account_balances запрещён даже creator''у');

SELECT throws_ok(
  $$ INSERT INTO public.audit_logs (action, entity_type, entity_id, performed_by, details)
     VALUES ('fake', 'user', 'x', auth.uid(), '{}') $$,
  '42501', NULL,
  'Прямой INSERT в audit_logs запрещён (098)');

RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);

SELECT is(
  (SELECT description FROM public.transfers WHERE id = '00000000-0000-4000-c000-000000000001'),
  'Новое описание',
  'Изменение описания сохранилось');

SELECT * FROM finish();
ROLLBACK;
