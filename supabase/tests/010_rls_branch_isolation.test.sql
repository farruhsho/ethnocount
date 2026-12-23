-- ============================================================
-- 010: RLS — изоляция филиалов по ролям
-- ============================================================
-- Бухгалтер видит только переводы/журнал/балансы своего филиала;
-- деактивированный бухгалтер не видит ничего (093: user_branches учитывает
-- is_active); creator видит всё; на всех таблицах public включён RLS.
-- ============================================================
BEGIN;
SELECT plan(14);

SELECT tests.seed_ethnocount();

SELECT tests.rls_enabled('public');

-- ── acc_a (филиал A) ─────────────────────────────────────────
SELECT tests.authenticate_as('acc_a');

SELECT is(
  (SELECT count(*) FROM public.transfers
    WHERE id = '00000000-0000-4000-c000-000000000004'),
  0::bigint,
  'acc_a не видит перевод B→C (чужие филиалы)');

SELECT is(
  (SELECT count(*) FROM public.transfers
    WHERE id = '00000000-0000-4000-c000-000000000001'),
  1::bigint,
  'acc_a видит перевод A→B (свой филиал-отправитель)');

SELECT is(
  (SELECT count(*) FROM public.ledger_entries
    WHERE branch_id = '00000000-0000-4000-a000-00000000000b'),
  0::bigint,
  'acc_a не видит журнал филиала B');

SELECT ok(
  (SELECT count(*) FROM public.ledger_entries
    WHERE branch_id = '00000000-0000-4000-a000-00000000000a') > 0,
  'acc_a видит журнал своего филиала A');

SELECT is(
  (SELECT count(*) FROM public.account_balances
    WHERE branch_id = '00000000-0000-4000-a000-00000000000b'),
  0::bigint,
  'acc_a не видит балансы счетов филиала B');

SELECT is(
  (SELECT count(*) FROM public.commissions
    WHERE transfer_id = '00000000-0000-4000-c000-000000000006'),
  1::bigint,
  'acc_a видит комиссию по переводу своего филиала');

-- ── acc_b (филиал B) ─────────────────────────────────────────
SELECT tests.authenticate_as('acc_b');

SELECT is(
  (SELECT count(*) FROM public.transfers
    WHERE id = '00000000-0000-4000-c000-000000000004'),
  1::bigint,
  'acc_b видит перевод B→C');

SELECT is(
  (SELECT count(*) FROM public.ledger_entries
    WHERE branch_id = '00000000-0000-4000-a000-00000000000a'),
  0::bigint,
  'acc_b не видит журнал филиала A');

-- ── acc_inactive (филиал A, is_active = false) ───────────────
SELECT tests.authenticate_as('acc_inactive');

SELECT is(
  (SELECT count(*) FROM public.transfers),
  0::bigint,
  'Деактивированный бухгалтер не видит переводов своего филиала');

SELECT is(
  (SELECT count(*) FROM public.ledger_entries),
  0::bigint,
  'Деактивированный бухгалтер не видит журнал');

-- ── ghost (нет профиля) ──────────────────────────────────────
SELECT tests.authenticate_as('ghost');

SELECT is(
  (SELECT count(*) FROM public.transfers),
  0::bigint,
  'Призрак (без профиля) не видит переводов');

-- ── creator ──────────────────────────────────────────────────
SELECT tests.authenticate_as('creator');

SELECT is(
  (SELECT count(*) FROM public.transfers
    WHERE id::text LIKE '00000000-0000-4000-c000-%'),
  7::bigint,
  'creator видит все переводы фикстуры');

-- ── anon ─────────────────────────────────────────────────────
SELECT tests.clear_authentication();

-- У anon нет ни одной SELECT-политики на деньгах (политики TO authenticated).
SELECT is(
  (SELECT count(*) FROM public.ledger_entries)
    + (SELECT count(*) FROM public.transfers)
    + (SELECT count(*) FROM public.account_balances),
  0::bigint,
  'anon не видит журнал, переводы и балансы');

SELECT * FROM finish();
ROLLBACK;
