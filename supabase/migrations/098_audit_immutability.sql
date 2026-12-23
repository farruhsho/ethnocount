-- ============================================================
-- 098: Неизменяемость журнала аудита (audit_logs, system_audit_logs)
-- ============================================================
-- ПРОБЛЕМА
--   • Политика audit_insert (001:481) = FOR INSERT TO authenticated
--     WITH CHECK (true): любой вошедший пользователь может вставить в
--     audit_logs произвольную запись от имени ЛЮБОГО performed_by
--     (подделка следа: «это сделал директор»).
--   • Ничто не мешает UPDATE/DELETE строк аудита из SECURITY DEFINER-кода,
--     сервисных скриптов или service_role — след можно «подчистить» после
--     злоупотребления. Для финансовой системы журнал аудита должен быть
--     append-only.
--
-- РЕШЕНИЕ
--   • DROP POLICY audit_insert; REVOKE INSERT, UPDATE, DELETE, TRUNCATE на
--     audit_logs и system_audit_logs у anon/authenticated. Все легитимные
--     записи аудита делают SECURITY DEFINER-функции и триггеры (выполняются
--     от владельца таблицы, RLS/гранты не мешают). В Dart записи в аудит нет
--     (lib/: только SELECT в audit_remote_ds.dart:62).
--   • Триггеры BEFORE UPDATE OR DELETE (FOR EACH ROW) и BEFORE TRUNCATE
--     (FOR EACH STATEMENT) → private.audit_logs_immutable(): исключение
--     SQLSTATE 42501 для ЛЮБОЙ роли (включая владельца и service_role).
--     Аварийный обход для DBA — только явно в транзакции:
--       BEGIN;
--       SET LOCAL ethnocount.audit_maintenance = 'on';
--       ... DELETE/UPDATE ...;
--       COMMIT;
--     (параметр транзакционный, после COMMIT сбрасывается). Сам обход
--     фиксируется RAISE WARNING в логе Postgres.
--   • ledger_entries НЕ делается неизменяемым: удаление строк журнала
--     сейчас — легитимная часть бизнес-операций delete_transfer
--     (070:188), reverse_delivered_transfer (078:195) и
--     replace_pending_transfer (032). Переход на сторно (append-only
--     журнал) описан в отчёте к задаче и требует переписать эти три RPC
--     и balance-audit (068).
--
-- ВЛИЯНИЕ НА СКРИПТЫ
--   scripts/reset_transactional_data.sql делает
--   `DELETE FROM public.audit_logs WHERE entity_type IN (...)`; для этого
--   сразу после его BEGIN стоит
--   `SET LOCAL ethnocount.audit_maintenance = 'on';` — без него скрипт
--   после этой миграции упал бы с 42501 и откатил весь сброс.
--
-- PRE-APPLY ЧЕКЛИСТ
--   1. Подделки через audit_insert (performed_by ≠ инициатор), выборочно:
--        select a.* from public.audit_logs a
--         where a.created_at > now() - interval '90 days'
--           and a.action not like '%.%'
--         order by a.created_at desc limit 200;
--      (все серверные записи используют action вида 'entity.verb').
--   2. Убедиться, что нет FK с ON DELETE SET NULL/CASCADE, указывающих на
--      строки audit_logs / меняющих их при удалении пользователя
--      (performed_by → auth.users без действия — удаление пользователя с
--      историей и так невозможно, см. 093):
--        select conname, confdeltype from pg_constraint
--         where conrelid in ('public.audit_logs'::regclass,
--                            'public.system_audit_logs'::regclass)
--           and contype = 'f';
--
-- КАК ОТКАТИТЬ
--   DROP TRIGGER trg_audit_logs_immutable_row ON public.audit_logs;
--   DROP TRIGGER trg_audit_logs_immutable_truncate ON public.audit_logs;
--   (то же для system_audit_logs);
--   DROP FUNCTION private.audit_logs_immutable();
--   CREATE POLICY "audit_insert" ON public.audit_logs FOR INSERT
--     TO authenticated WITH CHECK (true);  -- НЕ рекомендуется
--   GRANT INSERT ON public.audit_logs TO authenticated;
-- Идемпотентно: CREATE OR REPLACE, DROP ... IF EXISTS.
-- ============================================================

BEGIN;

-- ─── 1. Функция-страж ───────────────────────────────────────
CREATE OR REPLACE FUNCTION private.audit_logs_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_setting('ethnocount.audit_maintenance', true) = 'on' THEN
    RAISE WARNING 'Журнал аудита %.%: % в режиме обслуживания (ethnocount.audit_maintenance=on), роль %',
      TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP, current_user;
    IF TG_LEVEL = 'ROW' THEN
      IF TG_OP = 'DELETE' THEN
        RETURN OLD;
      END IF;
      RETURN NEW;
    END IF;
    RETURN NULL;
  END IF;

  RAISE EXCEPTION USING
    ERRCODE = '42501',
    MESSAGE = 'Журнал аудита неизменяем: операция ' || TG_OP || ' над '
           || TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME || ' запрещена.';
END;
$$;

-- ─── 2. Триггеры на audit_logs и system_audit_logs ─────────
DROP TRIGGER IF EXISTS trg_audit_logs_immutable_row ON public.audit_logs;
CREATE TRIGGER trg_audit_logs_immutable_row
  BEFORE UPDATE OR DELETE ON public.audit_logs
  FOR EACH ROW EXECUTE FUNCTION private.audit_logs_immutable();

DROP TRIGGER IF EXISTS trg_audit_logs_immutable_truncate ON public.audit_logs;
CREATE TRIGGER trg_audit_logs_immutable_truncate
  BEFORE TRUNCATE ON public.audit_logs
  FOR EACH STATEMENT EXECUTE FUNCTION private.audit_logs_immutable();

DROP TRIGGER IF EXISTS trg_system_audit_logs_immutable_row ON public.system_audit_logs;
CREATE TRIGGER trg_system_audit_logs_immutable_row
  BEFORE UPDATE OR DELETE ON public.system_audit_logs
  FOR EACH ROW EXECUTE FUNCTION private.audit_logs_immutable();

DROP TRIGGER IF EXISTS trg_system_audit_logs_immutable_truncate ON public.system_audit_logs;
CREATE TRIGGER trg_system_audit_logs_immutable_truncate
  BEFORE TRUNCATE ON public.system_audit_logs
  FOR EACH STATEMENT EXECUTE FUNCTION private.audit_logs_immutable();

-- ─── 3. Клиентам — только чтение (по RLS audit_select / sys_audit_select) ──
DROP POLICY IF EXISTS "audit_insert" ON public.audit_logs;
DROP POLICY IF EXISTS "audit_update" ON public.audit_logs;
DROP POLICY IF EXISTS "audit_delete" ON public.audit_logs;
DROP POLICY IF EXISTS "sys_audit_insert" ON public.system_audit_logs;

REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.audit_logs        FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.system_audit_logs FROM anon, authenticated;

COMMIT;
