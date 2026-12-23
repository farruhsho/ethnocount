-- ============================================================
-- 097: Деньги пишутся только через RPC (P0-4)
-- ============================================================
-- ПРОБЛЕМА (logic.md C2)
--   • ledger_entries: политики ledger_insert / ledger_update (011:223-226)
--     разрешают authenticated прямой POST/PATCH /rest/v1/ledger_entries для
--     своего филиала. Журнал — источник истины для balance-audit (068),
--     для ledger-derived откатов delete_transfer (070) и
--     reverse_delivered_transfer (078). Фальшивая строка
--     {reference_type:'transfer', reference_id:<чужой перевод>, type:'debit',
--     amount:1e6} → при удалении/откате перевода RPC «вернёт» 1e6 на счёт.
--     PATCH суммы существующей строки ломает сверку молча.
--   • transfers: политика transfers_insert (011:205) разрешает прямой INSERT
--     перевода мимо create_transfer (без списания, со статусом любого шага
--     до прохождения триггера статусов только на UPDATE); transfers_update
--     (011:210) не ограничен колонками — PATCH amount / converted_amount /
--     commission / status / to_currency / to_account_id меняет деньги без
--     журнала (напр. to_currency KZT→USD + to_account_id на USD-кассу →
--     выдача 1 285 000 «USD» вместо 1 285 000 KZT).
--   • account_balances: политики account_balances_insert/update (011:189-192)
--     дают creator'у прямую правку кэша баланса без журнала — расхождение
--     кэша и журнала без следа в аудите.
--
-- РЕШЕНИЕ
--   • ledger_entries: DROP POLICY ledger_insert/ledger_update; REVOKE INSERT,
--     UPDATE, DELETE, TRUNCATE FROM anon, authenticated. Пишут только
--     SECURITY DEFINER-функции (владелец таблицы), их RLS и гранты не
--     касаются.
--   • account_balances: то же (DROP account_balances_insert/update, REVOKE).
--   • transfers: DROP POLICY transfers_insert; REVOKE INSERT, DELETE,
--     TRUNCATE и табличный UPDATE; GRANT UPDATE только на колонки без денег:
--     description, client_id, sender_name, sender_phone, sender_info,
--     receiver_name, receiver_phone, receiver_info. Политика transfers_update
--     (свой филиал) остаётся и продолжает ограничивать строки.
--
--   GREP прямых записей (выполнен перед написанием миграции):
--     lib/: ledger_entries, account_balances — только SELECT;
--           transfers — ЕДИНСТВЕННАЯ запись transfer_remote_ds.dart:459
--           `.from('transfers').update(updateData)`; updateData может
--           содержать description/client_id/sender_*/receiver_* (остаются
--           разрешены) и exchange_rate (строка 444, только когда amount ==
--           null), to_account_id (447), to_currency (448) — эти три колонки
--           ЗАКРЫВАЮТСЯ. Единственный вызывающий в UI —
--           edit_transfer_dialog.dart:214 — передаёт только description,
--           sender*/receiver* (и amount через RPC update_transfer_amount),
--           т.е. живой UI не ломается. Если exchange_rate/to_account_id/
--           to_currency когда-нибудь будут переданы, PostgREST вернёт 42501
--           (permission denied for table transfers) — менять их надо через
--           update_transfer_amount (курс) / replace_pending_transfer (валюта,
--           счёт). Рекомендация Dart-агенту: удалить эти три параметра из
--           TransferRemoteDataSource.updateTransfer.
--     supabase/functions/: записи в эти таблицы нет (admin-* пишут только
--           в public.users под service_role).
--
-- PRE-APPLY ЧЕКЛИСТ
--   1. Следы прямых записей (logic.md §9.4 / §9.5):
--        select * from public.ledger_entries le
--         where le.reference_type = 'transfer'
--           and not exists (select 1 from public.transfers t
--                            where t.id::text = le.reference_id);
--        select * from public.transfers t
--         where not exists (select 1 from public.ledger_entries le
--                            where le.reference_id = t.id::text
--                              and le.reference_type = 'transfer');
--   2. Сверка кэша балансов с журналом (balance-audit 068) — расхождения
--      зафиксировать ДО применения.
--   3. Убедиться, что Dart-клиент собран после 5d6d9ef1 (edit_transfer_dialog
--      не шлёт to_currency/to_account_id/exchange_rate).
--
-- КАК ОТКАТИТЬ
--   GRANT INSERT, UPDATE, DELETE ON public.ledger_entries, public.transfers,
--         public.account_balances TO authenticated;
--   и пересоздать политики ledger_insert / ledger_update / transfers_insert /
--   account_balances_insert / account_balances_update из 011:186-226.
--   НЕ рекомендуется: вернёт C2.
-- Идемпотентно: DROP POLICY IF EXISTS, REVOKE/GRANT повторяемы.
-- ============================================================

BEGIN;

-- ─── 1. ledger_entries — только чтение для клиентов ─────────
DROP POLICY IF EXISTS "ledger_insert" ON public.ledger_entries;
DROP POLICY IF EXISTS "ledger_update" ON public.ledger_entries;
DROP POLICY IF EXISTS "ledger_delete" ON public.ledger_entries;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.ledger_entries FROM anon, authenticated;

-- ─── 2. account_balances — только чтение для клиентов ───────
DROP POLICY IF EXISTS "account_balances_all"    ON public.account_balances;
DROP POLICY IF EXISTS "account_balances_insert" ON public.account_balances;
DROP POLICY IF EXISTS "account_balances_update" ON public.account_balances;
DROP POLICY IF EXISTS "account_balances_delete" ON public.account_balances;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.account_balances FROM anon, authenticated;

-- ─── 3. transfers — без INSERT/DELETE, UPDATE только метаданных ──
DROP POLICY IF EXISTS "transfers_insert" ON public.transfers;
DROP POLICY IF EXISTS "transfers_delete" ON public.transfers;

-- REVOKE табличного UPDATE снимает и все колоночные UPDATE-гранты —
-- ниже выдаём ровно нужный набор (повторный запуск даёт тот же результат).
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.transfers FROM anon, authenticated;
GRANT UPDATE (
  description,
  client_id,
  sender_name,
  sender_phone,
  sender_info,
  receiver_name,
  receiver_phone,
  receiver_info
) ON public.transfers TO authenticated;

-- service_role (edge-функции, админ-скрипты) сохраняет полный доступ.
GRANT SELECT, INSERT, UPDATE, DELETE ON public.ledger_entries   TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.account_balances TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.transfers        TO service_role;

COMMIT;
