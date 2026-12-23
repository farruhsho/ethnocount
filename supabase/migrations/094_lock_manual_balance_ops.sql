-- ============================================================
-- 094: adjust_balance / import_bank_transactions — права, филиал,
--      счёт, валюта, белый список, капы, причина, аудит (P0-3 / ACC-P0-3)
-- ============================================================
-- ПРОБЛЕМА (logic.md C1/L1, accounting.md P0-3)
--   private.adjust_balance и private.import_bank_transactions (006:20-138)
--   проверяют только auth.uid() IS NOT NULL. Публичные обёртки (010:53-74)
--   выданы authenticated. Значит любой вошедший пользователь (в т.ч.
--   бухгалтер чужого филиала, деактивированный или «призрак») прямым
--   POST /rest/v1/rpc/adjust_balance может:
--     • зачислить любую сумму на любой счёт любого филиала (эмиссия);
--     • указать p_currency, не совпадающую с валютой счёта;
--     • записать в журнал reference_type='transfer' с чужим reference_id —
--       ledger-derived откат в delete_transfer (070) / reverse (078) затем
--       «вернёт» эту фальшивую сумму;
--     • списать со счёта, у которого ещё нет строки account_balances, —
--       баланс уходит в минус без проверки (ветка NOT FOUND в 006).
--   Права canBranchTopUp / canBankImport проверялись только в роутере
--   (lib/core/routing/app_router.dart:114,129). Аудита нет.
--
-- РЕШЕНИЕ (сигнатуры прежние → публичные обёртки 010 не меняются)
--   adjust_balance:
--     • private.require_actor(): профиль есть и активен;
--     • creator/director — любой филиал; иначе нужен
--       permissions.canBranchTopUp = true И филиал из assigned_branch_ids;
--       'openingBalance' — только creator/director (так же в UI: диалог
--       корректировки есть только в админ-панели /users);
--     • счёт существует, принадлежит p_branch_id, не в архиве;
--     • p_currency = валюта счёта;
--     • p_reference_type ∈ {'adjustment','openingBalance','branchTopUp'}
--       (значения из Dart: admin_panel_page.dart:3997, branch_topup_page.dart:713,
--       enums.dart LedgerReferenceType); p_reference_id обязан быть пустым —
--       ручная операция не может ссылаться на перевод;
--     • сумма: не NaN/±Inf, > 0, ≤ 1e12 (assert_money_amount, 093);
--     • обязательная причина: p_description непустое (≤ 500 символов);
--     • дебет не уводит баланс в минус (и когда строки баланса ещё нет);
--     • запись в audit_logs ('balance.manual_adjust') с балансом до/после.
--   import_bank_transactions:
--     • require_actor(); creator/director или canBankImport + свой филиал;
--     • счёт принадлежит филиалу, не в архиве;
--     • p_entries — непустой массив ≤ 5000 строк; каждая строка: тип
--       debit/credit, сумма по assert_money_amount, валюта пустая (= валюта
--       счёта) или равна валюте счёта (без учёта регистра). Перед сравнением
--       код нормализуется (private.normalize_statement_currency): RUR и
--       цифровые ISO-4217 коды из выписок банков (810/643 → RUB, 840 → USD,
--       978 → EUR, 860 → UZS …) приводятся к буквенному коду;
--       Dart-парсер выписок (bank_import_service.dart) без колонки валюты
--       шлёт '' — сервер берёт валюту счёта. Раньше он подставлял 'RUB', и
--       такие строки молча писались в журнал USD/UZS-счёта как «RUB»;
--     • reference_type фиксирован 'bankImport' (как в 006);
--     • строка баланса создаётся в валюте счёта (а не первой строки/«USD»);
--     • одна запись audit_logs ('balance.bank_import') на импорт.
--   Семантика «импорт может увести баланс в минус» сохранена как в 006:
--   выписка отражает факт движения по банковскому счёту.
--
-- PRE-APPLY ЧЕКЛИСТ
--   1. Следы прошлых злоупотреблений (logic.md §9.10):
--        select reference_type, count(*), sum(amount) from public.ledger_entries
--         where reference_type not in ('transfer','commission','transfer_issuance',
--               'partner_offset','clientDeposit','clientDebit','purchase',
--               'reversal','adjustment','openingBalance','bankImport','branchTopUp')
--         group by 1;
--   2. Бухгалтеры, которые пользуются «Пополнением без источника»
--      (/transfers/topup), должны иметь permissions.canBranchTopUp = true:
--        select id, email, permissions->'canBranchTopUp'
--          from public.users where role = 'accountant';
--      Иначе после миграции получат 42501 (раньше UI пускал их по canTransfers).
--   3. Бухгалтеры с импортом выписок — permissions.canBankImport = true.
--
-- КАК ОТКАТИТЬ
--   Переприменить тела private.adjust_balance и private.import_bank_transactions
--   из 006_atomic_rpcs.sql (строки 19-138), затем
--   DROP FUNCTION private.normalize_statement_currency(text).
--   НЕ рекомендуется: вернёт C1.
-- Идемпотентно: CREATE OR REPLACE той же сигнатуры, повторные GRANT/REVOKE.
-- ============================================================

BEGIN;

-- ─────────────────────────────────────────────────────────────
-- 1. adjust_balance
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.adjust_balance(
  p_branch_id uuid,
  p_account_id uuid,
  p_amount double precision,
  p_currency text,
  p_type text,                 -- 'debit' или 'credit'
  p_reference_type text,
  p_reference_id text DEFAULT '',
  p_transaction_code text DEFAULT NULL,
  p_description text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor          public.users%ROWTYPE;
  v_is_admin       boolean;
  v_acc_branch     uuid;
  v_acc_currency   text;
  v_acc_active     boolean;
  v_acc_archived   timestamptz;
  v_desc           text;
  v_delta          double precision;
  v_balance_before double precision;
  v_balance_after  double precision;
  v_entry_id       uuid;
BEGIN
  v_actor := private.require_actor();
  v_is_admin := private.is_creator_or_director();

  -- ── Тип операции и белый список reference_type ──
  IF p_type IS NULL OR p_type NOT IN ('debit', 'credit') THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Тип операции должен быть debit или credit.';
  END IF;
  IF p_reference_type IS NULL
     OR p_reference_type NOT IN ('adjustment', 'openingBalance', 'branchTopUp') THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Недопустимый тип ручной операции: ' || COALESCE(p_reference_type, 'NULL')
             || '. Разрешено: adjustment, openingBalance, branchTopUp.';
  END IF;
  IF COALESCE(p_reference_id, '') <> '' THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Ручная операция не может ссылаться на документ (p_reference_id должен быть пустым).';
  END IF;
  IF p_transaction_code IS NOT NULL AND length(p_transaction_code) > 64 THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Код операции слишком длинный (максимум 64 символа).';
  END IF;

  -- ── Сумма и причина ──
  PERFORM private.assert_money_amount(p_amount, 'Сумма операции');
  v_desc := NULLIF(btrim(COALESCE(p_description, '')), '');
  IF v_desc IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Укажите причину (описание) ручной операции.';
  END IF;
  IF length(v_desc) > 500 THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Описание слишком длинное (максимум 500 символов).';
  END IF;

  -- ── Права ──
  IF NOT v_is_admin THEN
    IF v_actor.role <> 'accountant'
       OR COALESCE((v_actor.permissions -> 'canBranchTopUp') = 'true'::jsonb, false) IS NOT TRUE THEN
      RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Доступ запрещён: ручное изменение баланса '
               || '(нужна роль Creator/Director или право «Пополнение филиала»).';
    END IF;
    IF p_reference_type = 'openingBalance' THEN
      RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Начальный баланс устанавливает только Creator/Director.';
    END IF;
    PERFORM private.require_branch_access(p_branch_id, 'Ручное изменение баланса');
  END IF;

  -- ── Счёт: существует, принадлежит филиалу, не в архиве, валюта ──
  SELECT branch_id, currency, is_active, archived_at
    INTO v_acc_branch, v_acc_currency, v_acc_active, v_acc_archived
    FROM branch_accounts
   WHERE id = p_account_id;
  IF v_acc_branch IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Счёт не найден.';
  END IF;
  IF p_branch_id IS NULL OR v_acc_branch <> p_branch_id THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Счёт не принадлежит указанному филиалу.';
  END IF;
  IF v_acc_archived IS NOT NULL OR v_acc_active IS FALSE THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Счёт в архиве — операции по нему запрещены.';
  END IF;
  IF p_currency IS DISTINCT FROM v_acc_currency THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Валюта операции (' || COALESCE(p_currency, 'NULL')
             || ') не совпадает с валютой счёта (' || v_acc_currency || ').';
  END IF;

  v_delta := CASE WHEN p_type = 'credit' THEN p_amount ELSE -p_amount END;

  -- ── Блокировка строки баланса (создаём нулевую, если её нет) ──
  INSERT INTO account_balances (account_id, branch_id, balance, currency, updated_at)
  VALUES (p_account_id, p_branch_id, 0, v_acc_currency, now())
  ON CONFLICT (account_id) DO NOTHING;

  SELECT balance INTO v_balance_before
    FROM account_balances WHERE account_id = p_account_id FOR UPDATE;
  v_balance_before := COALESCE(v_balance_before, 0);

  IF p_type = 'debit' AND v_balance_before + v_delta < 0 THEN
    RAISE EXCEPTION 'Insufficient funds. Available: %, required: %',
      round(v_balance_before::numeric, 2), round(p_amount::numeric, 2);
  END IF;

  UPDATE account_balances
     SET balance = balance + v_delta, updated_at = now()
   WHERE account_id = p_account_id
  RETURNING balance INTO v_balance_after;

  INSERT INTO ledger_entries (
    branch_id, account_id, type, amount, currency,
    reference_type, reference_id, transaction_code, description, created_by
  )
  VALUES (
    p_branch_id, p_account_id, p_type, p_amount, v_acc_currency,
    p_reference_type, '', p_transaction_code, v_desc, v_actor.id
  )
  RETURNING id INTO v_entry_id;

  INSERT INTO audit_logs (action, entity_type, entity_id, performed_by, details)
  VALUES ('balance.manual_adjust', 'account', p_account_id::text, v_actor.id,
          jsonb_build_object(
            'branchId',        p_branch_id,
            'accountId',       p_account_id,
            'ledgerEntryId',   v_entry_id,
            'type',            p_type,
            'amount',          p_amount,
            'currency',        v_acc_currency,
            'referenceType',   p_reference_type,
            'transactionCode', p_transaction_code,
            'description',     v_desc,
            'balanceBefore',   v_balance_before,
            'balanceAfter',    v_balance_after,
            'actorRole',       v_actor.role
          ));

  RETURN jsonb_build_object(
    'success', true,
    'ledgerEntryId', v_entry_id,
    'balance', v_balance_after
  );
END;
$$;

-- ─────────────────────────────────────────────────────────────
-- 2. import_bank_transactions
-- ─────────────────────────────────────────────────────────────
-- Код валюты из банковской выписки → буквенный ISO 4217.
-- NULL/пусто → NULL (вызывающий подставит валюту счёта). Российские банки
-- пишут рубль как 'RUR' (код до 1998 г.) или цифровым кодом '810'/'643';
-- другие банки — цифровым ISO-кодом. Те же правила в Dart:
-- BankImportService.normalizeCurrency (lib/domain/services/bank_import_service.dart).
CREATE OR REPLACE FUNCTION private.normalize_statement_currency(p_raw text)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_temp
AS $$
  SELECT CASE v
           WHEN 'RUR' THEN 'RUB' WHEN '810' THEN 'RUB' WHEN '643' THEN 'RUB'
           WHEN '840' THEN 'USD' WHEN '978' THEN 'EUR' WHEN '860' THEN 'UZS'
           WHEN '398' THEN 'KZT' WHEN '417' THEN 'KGS' WHEN '972' THEN 'TJS'
           WHEN '949' THEN 'TRY' WHEN '784' THEN 'AED' WHEN '156' THEN 'CNY'
           WHEN '826' THEN 'GBP'
           ELSE v
         END
    FROM (SELECT NULLIF(upper(btrim(p_raw)), '') AS v) s
$$;

-- Вызывается только из SECURITY DEFINER-функций (от имени владельца).
REVOKE ALL ON FUNCTION private.normalize_statement_currency(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.normalize_statement_currency(text) TO service_role;

-- p_entries: jsonb-массив {amount, currency, type, description}
-- (контракт ledger_remote_ds.dart:346-362 не меняется).
CREATE OR REPLACE FUNCTION private.import_bank_transactions(
  p_branch_id uuid,
  p_account_id uuid,
  p_entries jsonb
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor          public.users%ROWTYPE;
  v_acc_branch     uuid;
  v_acc_currency   text;
  v_acc_active     boolean;
  v_acc_archived   timestamptz;
  v_entry          jsonb;
  v_amount         double precision;
  v_currency       text;
  v_type           text;
  v_desc           text;
  v_delta          double precision;
  v_balance_before double precision;
  v_balance        double precision;
  v_total_credit   double precision := 0;
  v_total_debit    double precision := 0;
  v_count          int := 0;
  v_n              int;
BEGIN
  v_actor := private.require_actor();

  -- ── Права ──
  IF NOT private.is_creator_or_director() THEN
    IF v_actor.role <> 'accountant'
       OR COALESCE((v_actor.permissions -> 'canBankImport') = 'true'::jsonb, false) IS NOT TRUE THEN
      RAISE EXCEPTION USING ERRCODE = '42501',
        MESSAGE = 'Доступ запрещён: импорт банковской выписки '
               || '(нужна роль Creator/Director или право «Импорт банковских выписок»).';
    END IF;
    PERFORM private.require_branch_access(p_branch_id, 'Импорт банковской выписки');
  END IF;

  -- ── Пакет ──
  IF p_entries IS NULL OR jsonb_typeof(p_entries) <> 'array' THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Строки выписки должны быть переданы массивом.';
  END IF;
  v_n := jsonb_array_length(p_entries);
  IF v_n = 0 THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Выписка пуста.';
  END IF;
  IF v_n > 5000 THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Слишком много строк в одном импорте (' || v_n || '). Максимум: 5000.';
  END IF;

  -- ── Счёт ──
  SELECT branch_id, currency, is_active, archived_at
    INTO v_acc_branch, v_acc_currency, v_acc_active, v_acc_archived
    FROM branch_accounts
   WHERE id = p_account_id;
  IF v_acc_branch IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Счёт не найден.';
  END IF;
  IF p_branch_id IS NULL OR v_acc_branch <> p_branch_id THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Счёт не принадлежит указанному филиалу.';
  END IF;
  IF v_acc_archived IS NOT NULL OR v_acc_active IS FALSE THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Счёт в архиве — импорт запрещён.';
  END IF;

  -- ── Блокируем строку баланса один раз на весь пакет ──
  INSERT INTO account_balances (account_id, branch_id, balance, currency, updated_at)
  VALUES (p_account_id, p_branch_id, 0, v_acc_currency, now())
  ON CONFLICT (account_id) DO NOTHING;

  SELECT balance INTO v_balance_before
    FROM account_balances WHERE account_id = p_account_id FOR UPDATE;
  v_balance_before := COALESCE(v_balance_before, 0);
  v_balance := v_balance_before;

  FOR v_entry IN SELECT * FROM jsonb_array_elements(p_entries)
  LOOP
    v_count := v_count + 1;

    IF jsonb_typeof(v_entry) <> 'object' THEN
      RAISE EXCEPTION USING ERRCODE = '22023',
        MESSAGE = 'Строка ' || v_count || ': ожидается объект.';
    END IF;

    v_type := v_entry->>'type';
    IF v_type IS NULL OR v_type NOT IN ('debit', 'credit') THEN
      RAISE EXCEPTION USING ERRCODE = '22023',
        MESSAGE = 'Строка ' || v_count || ': тип должен быть debit или credit (получено: '
               || COALESCE(v_type, 'NULL') || ').';
    END IF;

    BEGIN
      v_amount := (v_entry->>'amount')::double precision;
    EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range THEN
      RAISE EXCEPTION USING ERRCODE = '22023',
        MESSAGE = 'Строка ' || v_count || ': сумма не является числом.';
    END;
    PERFORM private.assert_money_amount(v_amount, 'Строка ' || v_count || ': сумма');

    -- Пустая валюта строки = валюта счёта; регистр не важен ('usd' = 'USD');
    -- синонимы из выписок ('RUR', '810', '840' …) приводятся к ISO-коду.
    v_currency := COALESCE(private.normalize_statement_currency(v_entry->>'currency'),
                           private.normalize_statement_currency(v_acc_currency));
    IF v_currency IS DISTINCT FROM private.normalize_statement_currency(v_acc_currency) THEN
      RAISE EXCEPTION USING ERRCODE = '22023',
        MESSAGE = 'Строка ' || v_count || ': валюта ' || v_currency
               || ' не совпадает с валютой счёта ' || v_acc_currency || '.';
    END IF;

    v_desc := left(COALESCE(v_entry->>'description', ''), 1000);

    v_delta := CASE WHEN v_type = 'credit' THEN v_amount ELSE -v_amount END;
    v_balance := v_balance + v_delta;
    IF v_type = 'credit' THEN
      v_total_credit := v_total_credit + v_amount;
    ELSE
      v_total_debit := v_total_debit + v_amount;
    END IF;

    INSERT INTO ledger_entries (
      branch_id, account_id, type, amount, currency,
      reference_type, reference_id, description, created_by
    )
    VALUES (p_branch_id, p_account_id, v_type, v_amount, v_acc_currency,
            'bankImport', '', v_desc, v_actor.id);
  END LOOP;

  UPDATE account_balances
     SET balance = v_balance, updated_at = now()
   WHERE account_id = p_account_id;

  INSERT INTO audit_logs (action, entity_type, entity_id, performed_by, details)
  VALUES ('balance.bank_import', 'account', p_account_id::text, v_actor.id,
          jsonb_build_object(
            'branchId',      p_branch_id,
            'accountId',     p_account_id,
            'count',         v_count,
            'totalCredit',   v_total_credit,
            'totalDebit',    v_total_debit,
            'currency',      v_acc_currency,
            'balanceBefore', v_balance_before,
            'balanceAfter',  v_balance,
            'actorRole',     v_actor.role
          ));

  RETURN jsonb_build_object('success', true, 'count', v_count);
END;
$$;

-- ─────────────────────────────────────────────────────────────
-- 3. Привилегии (приватные — для DEFINER-обёрток; публичные — 010)
-- ─────────────────────────────────────────────────────────────
REVOKE ALL ON FUNCTION private.adjust_balance(uuid, uuid, double precision, text, text, text, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.import_bank_transactions(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.adjust_balance(uuid, uuid, double precision, text, text, text, text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.import_bank_transactions(uuid, uuid, jsonb) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.adjust_balance(uuid, uuid, double precision, text, text, text, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.import_bank_transactions(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.adjust_balance(uuid, uuid, double precision, text, text, text, text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.import_bank_transactions(uuid, uuid, jsonb) TO authenticated, service_role;

COMMIT;
