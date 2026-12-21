-- ============================================================
-- 030: Жизненный цикл перевода — филиал вызывающего (P0-6) и
--      пересчёт converted при приёме в другой валюте (ACC-P0-1)
--      (миграция 095)
-- ============================================================
BEGIN;
SELECT plan(22);

SELECT tests.seed_ethnocount();

-- ── Выдача: только филиал-получатель ─────────────────────────
SELECT tests.authenticate_as('acc_a');   -- филиал-ОТПРАВИТЕЛЬ перевода T-01

SELECT throws_ok(
  $$ SELECT public.issue_transfer('00000000-0000-4000-c000-000000000001') $$,
  '42501', NULL,
  'Бухгалтер филиала-отправителя не может выдать перевод (issue_transfer)');

SELECT throws_ok(
  $$ SELECT public.issue_transfer_partial(
       '00000000-0000-4000-c000-000000000001', 10, 'часть', NULL::uuid) $$,
  '42501', NULL,
  'Бухгалтер филиала-отправителя не может выдать часть перевода');

SELECT throws_ok(
  $$ SELECT public.issue_transfer('00000000-0000-4000-c000-000000000004') $$,
  '42501', NULL,
  'Бухгалтер постороннего филиала не может выдать перевод B→C');

SELECT tests.authenticate_as('acc_inactive');
SELECT throws_ok(
  $$ SELECT public.issue_transfer('00000000-0000-4000-c000-000000000001') $$,
  '42501', NULL,
  'Деактивированный пользователь не может выдать перевод');

SELECT tests.authenticate_as('ghost');
SELECT throws_ok(
  $$ SELECT public.issue_transfer('00000000-0000-4000-c000-000000000001') $$,
  '42501', NULL,
  'Призрак не может выдать перевод');

SELECT tests.authenticate_as('acc_b');   -- филиал-ПОЛУЧАТЕЛЬ

SELECT throws_ok(
  $$ SELECT public.issue_transfer_partial(
       '00000000-0000-4000-c000-000000000001', 'NaN'::float8, NULL, NULL::uuid) $$,
  '22023', NULL,
  'Частичная выдача: NaN отклоняется');

SELECT lives_ok(
  $$ SELECT public.issue_transfer_partial(
       '00000000-0000-4000-c000-000000000001', 10, 'часть', NULL::uuid) $$,
  'Бухгалтер филиала-получателя выдаёт часть перевода');

SELECT lives_ok(
  $$ SELECT public.issue_transfer('00000000-0000-4000-c000-000000000001') $$,
  'Бухгалтер филиала-получателя выдаёт остаток перевода');

-- ── Приём: только филиал-получатель ──────────────────────────
SELECT tests.authenticate_as('acc_a');
SELECT throws_ok(
  $$ SELECT public.confirm_transfer(
       '00000000-0000-4000-c000-000000000002',
       '00000000-0000-4000-b000-0000000000b2', NULL::jsonb) $$,
  '42501', NULL,
  'Бухгалтер филиала-отправителя не может принять перевод');

SELECT tests.authenticate_as('acc_b');
SELECT lives_ok(
  $$ SELECT public.confirm_transfer(
       '00000000-0000-4000-c000-000000000002',
       '00000000-0000-4000-b000-0000000000b2', NULL::jsonb) $$,
  'Бухгалтер филиала-получателя принимает перевод на KZT-счёт');

SELECT lives_ok(
  $$ SELECT public.confirm_transfer(
       '00000000-0000-4000-c000-000000000007',
       '00000000-0000-4000-b000-0000000000b1', NULL::jsonb) $$,
  'Приём перевода (to_currency KZT) на USD-счёт');

SELECT tests.authenticate_as('creator');
SELECT throws_like(
  $$ SELECT public.confirm_transfer(
       '00000000-0000-4000-c000-000000000003',
       '00000000-0000-4000-b000-0000000000a1', NULL::jsonb) $$,
  'Счёт получателя должен принадлежать филиалу-получателю%',
  'Приём на счёт чужого филиала запрещён');

SELECT lives_ok(
  $$ SELECT public.confirm_transfer(
       '00000000-0000-4000-c000-000000000003',
       '00000000-0000-4000-b000-0000000000b3', NULL::jsonb) $$,
  'Creator принимает перевод на RUB-счёт (есть только обратный курс)');

-- ── Курьер: только филиал-отправитель ────────────────────────
SELECT tests.authenticate_as('acc_b');
SELECT throws_ok(
  $$ SELECT public.dispatch_transfer_to_courier(
       '00000000-0000-4000-c000-000000000005', 'Курьер', '+70000000000') $$,
  '42501', NULL,
  'Бухгалтер филиала-получателя не может отдать перевод курьеру');

SELECT tests.authenticate_as('acc_inactive');
SELECT throws_ok(
  $$ SELECT public.dispatch_transfer_to_courier(
       '00000000-0000-4000-c000-000000000005', 'Курьер', NULL) $$,
  '42501', NULL,
  'Деактивированный бухгалтер не может отдать перевод курьеру');

SELECT tests.authenticate_as('acc_a');
SELECT lives_ok(
  $$ SELECT public.dispatch_transfer_to_courier(
       '00000000-0000-4000-c000-000000000005', 'Курьер', NULL) $$,
  'Бухгалтер филиала-отправителя отдаёт перевод курьеру');

-- ── Проверка результатов ─────────────────────────────────────
RESET ROLE;
SELECT set_config('request.jwt.claims', '', true);

SELECT is(
  (SELECT status FROM public.transfers WHERE id = '00000000-0000-4000-c000-000000000001'),
  'delivered',
  'T-01 выдан полностью');

SELECT is(
  (SELECT sum(CASE type WHEN 'credit' THEN amount ELSE -amount END)::numeric
     FROM public.ledger_entries
    WHERE reference_id = '00000000-0000-4000-c000-000000000001'
      AND account_id = '00000000-0000-4000-b000-0000000000b1'),
  0::numeric,
  'Выдача T-01 net-0 по кассе получателя');

-- ACC-P0-1: 1000 USD, fromTransfer 1% → получателю 990 × 520 = 514 800 KZT
SELECT is(
  (SELECT converted_amount::numeric FROM public.transfers
    WHERE id = '00000000-0000-4000-c000-000000000002'),
  514800::numeric,
  'Приём на KZT-счёт: converted = (amount − commission) × курс');

-- ACC-P0-1: валюта счёта = валюта отправителя → converted = 990, а не 1000
SELECT is(
  (SELECT converted_amount::numeric FROM public.transfers
    WHERE id = '00000000-0000-4000-c000-000000000007'),
  990::numeric,
  'Приём на счёт в валюте отправителя: converted = amount − commission');

-- Обратная пара: RUB→USD 0.0125 ⇒ USD→RUB 80 ⇒ 100 × 80 = 8 000 RUB
SELECT ok(
  (SELECT abs(converted_amount::numeric - 8000) < 0.01
     FROM public.transfers WHERE id = '00000000-0000-4000-c000-000000000003'),
  'Приём по обратному курсу: converted ≈ 8000 RUB');

SELECT is(
  (SELECT status FROM public.transfers WHERE id = '00000000-0000-4000-c000-000000000005'),
  'withCourier',
  'T-05 у курьера');

SELECT * FROM finish();
ROLLBACK;
