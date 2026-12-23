-- ============================================================
-- 095: Жизненный цикл перевода — проверка филиала вызывающего (P0-6)
--      + confirm_transfer: converted при смене валюты от суммы
--        получателя и с обратной парой курса (ACC-P0-1)
-- ============================================================
-- ПРОБЛЕМА
--   (P0-6, logic.md C6/L2) confirm_transfer (072), issue_transfer (081),
--   issue_transfer_partial (069) проверяют только auth.uid() IS NOT NULL.
--   Любой бухгалтер (в т.ч. филиала-ОТПРАВИТЕЛЯ или вообще постороннего
--   филиала, деактивированный, «призрак») прямым RPC может «принять» перевод
--   за получателя или выдать его: записать net-0 выдачу по кассе чужого
--   филиала и закрыть перевод как delivered. dispatch_transfer_to_courier
--   (039) филиал проверяет, но не is_active, а легаси-роль 'admin'
--   проходит как «не accountant» без ограничений.
--   (ACC-P0-1, accounting.md P0-1) confirm_transfer при валюте счёта ≠
--   to_currency считает converted = amount × rate (или = amount), игнорируя
--   комиссию режимов fromTransfer/toReceiver: 1000 USD, fromTransfer 1% →
--   положено 990, а при приёме на USD-счёт converted = 1000 (переплата всей
--   комиссии); на KZT-счёт по 520 — 520 000 вместо 514 800. Курс ищется
--   только по прямой паре — при наличии лишь обратной приём невозможен.
--
-- РЕШЕНИЕ (сигнатуры прежние → публичные обёртки 010/014/022/072 не меняются)
--   • Во всех четырёх функциях первой строкой private.require_actor()
--     (профиль есть, is_active) — 093.
--   • confirm_transfer / issue_transfer / issue_transfer_partial —
--     private.require_branch_access(to_branch_id): creator/director — все,
--     остальные — только если филиал-ПОЛУЧАТЕЛЬ в assigned_branch_ids
--     (по смыслу: принимает и выдаёт получающий филиал; так же гейтит UI —
--     transfer_status_chip.dart:197-229).
--   • dispatch_transfer_to_courier — private.require_branch_access(
--     from_branch_id): курьеру отдаёт филиал-ОТПРАВИТЕЛЬ (как в 039 и UI).
--   • confirm_transfer при смене валюты:
--       база получателя = amount − commission (fromTransfer),
--                         amount + commission (toReceiver),
--                         amount (fromSender / fromAccount)
--       — ровно как в create_transfer (077:177-184); transfers.commission
--       для этих режимов хранится в валюте перевода (normalize_commission);
--       валюта счёта = валюта отправителя → rate = 1, converted = база;
--       иначе курс from→to из exchange_rates, при отсутствии — 1 / курс
--       обратной пары to→from (как private.fx_rate, 007); нет ни одной —
--       ошибка (без «прилипшего» курса, как в 072).
--   • confirm_transfer: одиночный счёт приёма обязан принадлежать
--     филиалу-получателю (для split это проверялось и раньше; для одиночного
--     счёта ошибка всплывала только при выдаче — 081/069).
--   • issue_transfer_partial: санити суммы (NaN/±Inf/кап 1e12) через
--     assert_money_amount вместо `p_amount <= 0` (NaN его проходил).
--   Остальная логика тел 072/081/069/039 — без изменений.
--
-- PRE-APPLY ЧЕКЛИСТ
--   1. Переводы, где «принял»/«выдал» не сотрудник филиала-получателя
--      (следы C6):
--        select t.id, t.transaction_code, t.status, u.email, u.role
--          from public.transfers t
--          join public.users u on u.id in (t.confirmed_by, t.issued_by)
--         where u.role = 'accountant'
--           and not (t.to_branch_id::text = any(u.assigned_branch_ids));
--   2. Проверить, что у бухгалтеров филиалов-получателей назначен филиал
--      (иначе они перестанут принимать/выдавать):
--        select id, email from public.users
--         where role = 'accountant' and is_active
--           and coalesce(array_length(assigned_branch_ids, 1), 0) = 0;
--   3. Применять ПОСЛЕ 093 (require_actor/require_branch_access).
--
-- КАК ОТКАТИТЬ
--   Переприменить тела: confirm_transfer — 072 (только приватная функция,
--   без DROP), issue_transfer — 081, issue_transfer_partial — 069,
--   dispatch_transfer_to_courier — 039. НЕ рекомендуется (вернёт C6/P0-1).
-- Идемпотентно: CREATE OR REPLACE тех же сигнатур, повторные GRANT.
-- ============================================================

BEGIN;

-- ─────────────────────────────────────────────────────────────
-- 1. confirm_transfer (тело 072 + require_actor + branch + ACC-P0-1)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.confirm_transfer(
  p_transfer_id uuid,
  p_to_account_id text DEFAULT NULL,
  p_to_account_splits jsonb DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_transfer transfers%ROWTYPE;
  v_effective_to text;
  v_to_currency text;
  v_acc_currency text;
  v_acc_branch uuid;
  v_code text;
  v_rate double precision;
  v_inverse double precision;
  v_receiver_base double precision;
  v_new_converted double precision;
  v_currency_changed boolean := false;
  v_is_split boolean := (p_to_account_splits IS NOT NULL
                         AND jsonb_typeof(p_to_account_splits) = 'array'
                         AND jsonb_array_length(p_to_account_splits) > 0);
  v_split_sum double precision := 0;
  v_split_count int := 0;
  v_split jsonb;
  v_split_acc uuid;
  v_split_amt double precision;
  v_split_curr text;
  v_split_branch uuid;
  v_first_acc text;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'User must be authenticated'; END IF;
  -- ── 095: актор (профиль есть, активен) ──
  PERFORM private.require_actor();

  SELECT * INTO v_transfer FROM transfers WHERE id = p_transfer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transfer not found'; END IF;

  -- ── 095: принимает только филиал-получатель (или creator/director) ──
  PERFORM private.require_branch_access(v_transfer.to_branch_id, 'Приём перевода');

  IF v_transfer.status <> 'created' THEN
    RAISE EXCEPTION 'Transfer not in created state (current: %)', v_transfer.status;
  END IF;

  v_to_currency := COALESCE(NULLIF(v_transfer.to_currency, ''), v_transfer.currency);
  v_rate := COALESCE(v_transfer.exchange_rate, 1);

  -- ── Выбор счёта(-ов) приёма ──
  IF v_is_split THEN
    SELECT (elem->>'account_id')
      INTO v_first_acc
      FROM jsonb_array_elements(p_to_account_splits) AS elem
      LIMIT 1;
    IF v_first_acc IS NULL OR v_first_acc = '' THEN
      RAISE EXCEPTION 'Split: первый счёт получателя не указан';
    END IF;
    v_effective_to := v_first_acc;
  ELSE
    v_effective_to := CASE
      WHEN v_transfer.to_account_id IS NOT NULL AND v_transfer.to_account_id <> ''
        THEN v_transfer.to_account_id
      ELSE COALESCE(p_to_account_id, '')
    END;
  END IF;

  IF v_effective_to = '' THEN
    RAISE EXCEPTION 'Счёт получателя не указан';
  END IF;

  SELECT currency, branch_id INTO v_acc_currency, v_acc_branch
    FROM branch_accounts WHERE id = v_effective_to::uuid;
  IF v_acc_currency IS NULL THEN
    RAISE EXCEPTION 'Счёт получателя не найден';
  END IF;
  -- 095: счёт приёма — только филиала-получателя (выдача 081/069 всё равно
  -- требует этого; раньше ошибка всплывала лишь на этапе выдачи).
  IF v_acc_branch IS DISTINCT FROM v_transfer.to_branch_id THEN
    RAISE EXCEPTION 'Счёт получателя должен принадлежать филиалу-получателю';
  END IF;

  -- ── #8 (072) + ACC-P0-1 (095): смена валюты при приёме ──
  IF v_acc_currency <> v_to_currency THEN
    v_currency_changed := true;

    -- База получателя — как в create_transfer (077): комиссия режимов
    -- fromTransfer/toReceiver входит в сумму к выплате.
    v_receiver_base := CASE v_transfer.commission_mode
      WHEN 'fromTransfer' THEN v_transfer.amount - COALESCE(v_transfer.commission, 0)
      WHEN 'toReceiver'   THEN v_transfer.amount + COALESCE(v_transfer.commission, 0)
      ELSE v_transfer.amount
    END;
    IF v_receiver_base IS NULL OR v_receiver_base <= 0 THEN
      RAISE EXCEPTION 'Сумма к выплате получателю (% %) должна быть больше нуля',
        v_receiver_base, v_transfer.currency;
    END IF;

    IF v_acc_currency = v_transfer.currency THEN
      -- Без конвертации: валюта счёта = валюта отправителя.
      v_rate := 1;
      v_new_converted := v_receiver_base;
    ELSE
      -- Свежий курс прямой пары (валюта отправителя → валюта счёта)…
      SELECT rate INTO v_rate
        FROM exchange_rates
       WHERE from_currency = v_transfer.currency
         AND to_currency   = v_acc_currency
       ORDER BY effective_at DESC, created_at DESC
       LIMIT 1;
      -- …иначе обратная пара (как private.fx_rate, 007).
      IF v_rate IS NULL OR v_rate <= 0 THEN
        SELECT rate INTO v_inverse
          FROM exchange_rates
         WHERE from_currency = v_acc_currency
           AND to_currency   = v_transfer.currency
         ORDER BY effective_at DESC, created_at DESC
         LIMIT 1;
        IF v_inverse IS NOT NULL AND v_inverse > 0 THEN
          v_rate := 1.0 / v_inverse;
        ELSE
          v_rate := NULL;
        END IF;
      END IF;
      IF v_rate IS NULL OR v_rate <= 0 THEN
        RAISE EXCEPTION 'Нет актуального курса для пары % → % (ни прямого, ни обратного) — приём невозможен без свежего курса',
          v_transfer.currency, v_acc_currency;
      END IF;
      v_new_converted := v_receiver_base * v_rate;
    END IF;
    v_to_currency := v_acc_currency;
  ELSE
    v_new_converted := v_transfer.converted_amount;
  END IF;

  -- ── #5: валидация split-аллокаций (072 без изменений) ──
  IF v_is_split THEN
    FOR v_split IN SELECT * FROM jsonb_array_elements(p_to_account_splits)
    LOOP
      v_split_acc := (v_split->>'account_id')::uuid;
      v_split_amt := (v_split->>'amount')::double precision;
      IF v_split_acc IS NULL THEN
        RAISE EXCEPTION 'Split: пустой account_id в аллокации';
      END IF;
      IF v_split_amt IS NULL OR v_split_amt <= 0 THEN
        RAISE EXCEPTION 'Split: некорректная сумма для счёта %', v_split_acc;
      END IF;

      SELECT currency, branch_id INTO v_split_curr, v_split_branch
        FROM branch_accounts WHERE id = v_split_acc;
      IF v_split_curr IS NULL THEN
        RAISE EXCEPTION 'Split: счёт % не найден', v_split_acc;
      END IF;
      IF v_split_branch <> v_transfer.to_branch_id THEN
        RAISE EXCEPTION 'Split: счёт % не принадлежит принимающему филиалу', v_split_acc;
      END IF;
      IF v_split_curr <> v_to_currency THEN
        RAISE EXCEPTION 'Split: валюта счёта % (%) ≠ валюта выплаты %',
          v_split_acc, v_split_curr, v_to_currency;
      END IF;

      v_split_sum := v_split_sum + v_split_amt;
      v_split_count := v_split_count + 1;
    END LOOP;

    IF abs(v_split_sum - v_new_converted) > 0.01 THEN
      RAISE EXCEPTION 'Split: сумма аллокаций % ≠ сумма выплаты % (разница вне допуска 0.01)',
        v_split_sum, v_new_converted;
    END IF;
  END IF;

  v_code := COALESCE(v_transfer.transaction_code, '');

  UPDATE transfers SET
    status        = 'toDelivery',
    confirmed_by  = v_user_id,
    confirmed_at  = now(),
    to_account_id = v_effective_to,
    to_currency   = v_to_currency,
    exchange_rate = v_rate,
    converted_amount = v_new_converted,
    transfer_parts = CASE
      WHEN v_is_split THEN p_to_account_splits
      ELSE transfer_parts
    END,
    amendment_history = CASE
      WHEN v_currency_changed OR v_is_split THEN
        COALESCE(amendment_history, '[]'::jsonb) ||
        jsonb_build_array(jsonb_build_object(
          'at',     now(),
          'userId', v_user_id::text,
          'kind',   CASE
                      WHEN v_currency_changed AND v_is_split THEN 'currency_aligned_and_split_on_confirm'
                      WHEN v_currency_changed THEN 'currency_aligned_on_confirm'
                      ELSE 'split_on_confirm'
                    END,
          'changes', jsonb_build_object(
            'fromToCurrency', COALESCE(NULLIF(v_transfer.to_currency, ''), v_transfer.currency),
            'toToCurrency',   v_to_currency,
            'rate',           v_rate,
            'receiverBase',   v_receiver_base,
            'oldConverted',   v_transfer.converted_amount,
            'newConverted',   v_new_converted,
            'accountId',      v_effective_to,
            'splits',         CASE WHEN v_is_split THEN p_to_account_splits ELSE NULL END
          )
        ))
      ELSE amendment_history
    END
  WHERE id = p_transfer_id;

  -- Sync pending sender ledger description — отражает приёмку, без денег.
  UPDATE ledger_entries
     SET description = 'Перевод ' || v_code || ' принят (в пути)'
   WHERE reference_type = 'transfer'
     AND reference_id = p_transfer_id::text
     AND branch_id = v_transfer.from_branch_id
     AND type = 'debit';

  IF v_transfer.commission > 0 THEN
    INSERT INTO commissions (transfer_id, branch_id, amount, currency, type, created_at)
    VALUES (p_transfer_id, v_transfer.from_branch_id, v_transfer.commission,
            COALESCE(NULLIF(v_transfer.commission_currency, ''), v_transfer.currency),
            COALESCE(v_transfer.commission_type, 'fixed'), now());
  END IF;

  INSERT INTO notifications (target_branch_id, type, title, body, data) VALUES
    (
      v_transfer.from_branch_id::text,
      'transfer_confirmed',
      'Перевод ' || v_code || ' принят',
      'Получатель подтвердил приём — деньги в транзите до выдачи клиенту.'
        || CASE WHEN v_currency_changed
                THEN ' Валюта получения изменена на ' || v_to_currency || '.'
                ELSE '' END
        || CASE WHEN v_is_split
                THEN ' Раздача на ' || v_split_count || ' счетов.'
                ELSE '' END,
      jsonb_build_object(
        'transferId', p_transfer_id::text,
        'transactionCode', v_code,
        'currencyChanged', v_currency_changed,
        'split', v_is_split
      )
    ),
    (
      v_transfer.to_branch_id::text,
      'transfer_confirmed',
      'Перевод ' || v_code || ' ожидает выдачи',
      'Ожидает выдачи получателю: '
        || to_char(v_new_converted::numeric, 'FM999G999G990D00')
        || ' ' || v_to_currency,
      jsonb_build_object(
        'transferId', p_transfer_id::text,
        'transactionCode', v_code
      )
    );

  RETURN jsonb_build_object(
    'success', true,
    'currencyChanged', v_currency_changed,
    'toCurrency', v_to_currency,
    'convertedAmount', v_new_converted,
    'split', v_is_split,
    'splitCount', v_split_count
  );
END;
$$;

GRANT EXECUTE ON FUNCTION private.confirm_transfer(uuid, text, jsonb) TO authenticated;

-- ─────────────────────────────────────────────────────────────
-- 2. issue_transfer (тело 081 + require_actor + branch)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.issue_transfer(p_transfer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_t transfers%ROWTYPE;
  v_code text;
  v_remaining double precision;
  v_to_acc uuid;
  v_acc_currency text;
  v_acc_branch uuid;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'User must be authenticated'; END IF;
  -- ── 095: актор (профиль есть, активен) ──
  PERFORM private.require_actor();

  SELECT * INTO v_t FROM transfers WHERE id = p_transfer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transfer not found'; END IF;

  -- ── 095: выдаёт только филиал-получатель (или creator/director) ──
  PERFORM private.require_branch_access(v_t.to_branch_id, 'Выдача перевода');

  -- ── 081: F1 guard ──
  IF v_t.via_counterparty_id IS NOT NULL THEN
    RAISE EXCEPTION 'Перевод привязан к партнёру — выплату делает партнёр. Сначала отвяжите от партнёра (detach).';
  END IF;

  IF v_t.status NOT IN ('toDelivery', 'withCourier') THEN
    RAISE EXCEPTION 'Выдача возможна только из «к выдаче» или «у курьера» (текущий: %)', v_t.status;
  END IF;

  v_code := COALESCE(v_t.transaction_code, p_transfer_id::text);
  v_remaining := v_t.converted_amount - COALESCE(v_t.issued_amount, 0);
  IF v_remaining < 0 THEN v_remaining := 0; END IF;

  IF v_t.to_account_id IS NOT NULL AND v_t.to_account_id <> '' AND v_remaining > 0 THEN
    v_to_acc := v_t.to_account_id::uuid;
    SELECT branch_id, currency INTO v_acc_branch, v_acc_currency
      FROM branch_accounts WHERE id = v_to_acc;

    IF v_acc_branch IS NULL THEN
      RAISE EXCEPTION 'Счёт выдачи не найден';
    END IF;
    IF v_acc_branch <> v_t.to_branch_id THEN
      RAISE EXCEPTION 'Счёт выдачи должен принадлежать филиалу получателя';
    END IF;
    IF v_acc_currency IS NOT NULL
       AND v_acc_currency <> COALESCE(v_t.to_currency, v_t.currency) THEN
      RAISE EXCEPTION 'Валюта счёта выдачи (%) не совпадает с валютой перевода (%)',
        v_acc_currency, COALESCE(v_t.to_currency, v_t.currency);
    END IF;

    -- net-0: credit (поступление) + debit (выдача) одной транзакцией.
    INSERT INTO ledger_entries
      (branch_id, account_id, type, amount, currency,
       reference_type, reference_id, transaction_code, description, created_by)
    VALUES (
      v_t.to_branch_id, v_to_acc, 'credit', v_remaining,
      COALESCE(v_acc_currency, v_t.to_currency, v_t.currency),
      'transfer', p_transfer_id::text, v_code,
      'Поступление по переводу ' || v_code, v_user_id
    ),
    (
      v_t.to_branch_id, v_to_acc, 'debit', v_remaining,
      COALESCE(v_acc_currency, v_t.to_currency, v_t.currency),
      'transfer_issuance', p_transfer_id::text, v_code,
      'Выдача по переводу ' || v_code, v_user_id
    );
  END IF;

  UPDATE transfers SET
    status        = 'delivered',
    issued_amount = converted_amount,
    issued_by     = v_user_id,
    issued_at     = now()
  WHERE id = p_transfer_id;

  INSERT INTO notifications (target_branch_id, type, title, body, data) VALUES
    (
      v_t.from_branch_id::text,
      'transfer_issued',
      'Перевод ' || v_code || ' выдан',
      'Деньги выданы получателю.',
      jsonb_build_object('transferId', p_transfer_id::text, 'transactionCode', v_code)
    ),
    (
      v_t.to_branch_id::text,
      'transfer_issued',
      'Перевод ' || v_code || ' закрыт',
      'Выдача завершена.',
      jsonb_build_object('transferId', p_transfer_id::text, 'transactionCode', v_code)
    );

  RETURN jsonb_build_object('success', true);
END;
$$;

GRANT EXECUTE ON FUNCTION private.issue_transfer(uuid) TO authenticated;

-- ─────────────────────────────────────────────────────────────
-- 3. issue_transfer_partial (тело 069 + require_actor + branch)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.issue_transfer_partial(
  p_transfer_id uuid,
  p_amount double precision,
  p_note text DEFAULT NULL::text,
  p_from_account_id uuid DEFAULT NULL::uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_user_id uuid := auth.uid();
  v_transfer transfers%ROWTYPE;
  v_remaining double precision;
  v_new_total double precision;
  v_code text;
  v_currency text;
  v_branch_name text;
  v_account_name text;
  v_acc_branch uuid;
  v_payout_account uuid;
  v_payout_currency text;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'User must be authenticated'; END IF;
  -- ── 095: актор (профиль есть, активен) ──
  PERFORM private.require_actor();
  -- ── 095: санити суммы (NaN/Inf/капы) ──
  PERFORM private.assert_money_amount(p_amount, 'Сумма выдачи');

  SELECT * INTO v_transfer FROM transfers WHERE id = p_transfer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transfer not found'; END IF;

  -- ── 095: выдаёт только филиал-получатель (или creator/director) ──
  PERFORM private.require_branch_access(v_transfer.to_branch_id, 'Выдача перевода');

  -- F1 guard (из 064): перевод через партнёра выдаёт партнёр из своей кассы.
  IF v_transfer.via_counterparty_id IS NOT NULL THEN
    RAISE EXCEPTION 'Перевод привязан к партнёру — выплату делает партнёр. Сначала отвяжите от партнёра (detach).';
  END IF;

  IF v_transfer.status NOT IN ('toDelivery', 'withCourier') THEN
    RAISE EXCEPTION 'Выдача возможна только из «к выдаче» или «у курьера» (текущий: %)', v_transfer.status;
  END IF;

  v_currency := COALESCE(v_transfer.to_currency, v_transfer.currency);
  v_remaining := v_transfer.converted_amount - COALESCE(v_transfer.issued_amount, 0);

  IF p_amount > v_remaining + 1e-6 THEN
    RAISE EXCEPTION 'Сумма выдачи (%) превышает остаток к выдаче (%)',
      round(p_amount::numeric, 2), round(v_remaining::numeric, 2);
  END IF;
  IF abs(p_amount - v_remaining) < 1e-6 THEN
    p_amount := v_remaining;
  END IF;

  IF p_from_account_id IS NOT NULL THEN
    v_payout_account := p_from_account_id;
  ELSIF v_transfer.to_account_id IS NOT NULL AND v_transfer.to_account_id <> '' THEN
    v_payout_account := v_transfer.to_account_id::uuid;
  ELSE
    RAISE EXCEPTION 'Не указан счёт выдачи и у перевода нет to_account_id';
  END IF;

  SELECT branch_id, name, currency
    INTO v_acc_branch, v_account_name, v_payout_currency
    FROM branch_accounts WHERE id = v_payout_account;
  IF v_acc_branch IS NULL THEN
    RAISE EXCEPTION 'Счёт выдачи не найден';
  END IF;
  IF v_acc_branch <> v_transfer.to_branch_id THEN
    RAISE EXCEPTION 'Счёт выдачи должен принадлежать филиалу получателя';
  END IF;
  IF v_payout_currency <> v_currency THEN
    RAISE EXCEPTION 'Валюта счёта выдачи (%) не совпадает с валютой перевода (%)',
      v_payout_currency, v_currency;
  END IF;

  v_new_total := COALESCE(v_transfer.issued_amount, 0) + p_amount;
  v_code := COALESCE(v_transfer.transaction_code, p_transfer_id::text);

  INSERT INTO transfer_issuances
    (transfer_id, amount, currency, issued_by, note, from_account_id)
  VALUES
    (p_transfer_id, p_amount, v_currency, v_user_id,
     NULLIF(trim(p_note), ''), v_payout_account);

  -- net-0 (как в issue_transfer): credit + debit одной операцией.
  INSERT INTO ledger_entries
    (branch_id, account_id, type, amount, currency,
     reference_type, reference_id, transaction_code, description, created_by)
  VALUES
    (v_acc_branch, v_payout_account, 'credit', p_amount, v_currency,
     'transfer', p_transfer_id::text, v_code,
     'Поступление по переводу ' || v_code, v_user_id),
    (v_acc_branch, v_payout_account, 'debit', p_amount, v_currency,
     'transfer_issuance', p_transfer_id::text, v_code,
     'Выдача по переводу ' || v_code
       || COALESCE(' (' || v_account_name || ')', ''),
     v_user_id);

  IF v_new_total >= v_transfer.converted_amount - 1e-6 THEN
    UPDATE transfers SET
      status        = 'delivered',
      issued_amount = v_transfer.converted_amount,
      issued_by     = v_user_id,
      issued_at     = now()
    WHERE id = p_transfer_id;

    SELECT name INTO v_branch_name FROM branches WHERE id = v_transfer.to_branch_id;

    INSERT INTO notifications (target_branch_id, type, title, body, data) VALUES
      (
        v_transfer.from_branch_id::text,
        'transfer_issued',
        'Перевод ' || v_code || ' выдан',
        'Перевод выдан полностью в ' || COALESCE(v_branch_name, '—'),
        jsonb_build_object(
          'transferId', p_transfer_id::text,
          'transactionCode', v_code
        )
      );

    RETURN jsonb_build_object('success', true, 'fullyIssued', true);
  ELSE
    UPDATE transfers SET issued_amount = v_new_total WHERE id = p_transfer_id;
    RETURN jsonb_build_object('success', true, 'fullyIssued', false);
  END IF;
END;
$fn$;

GRANT EXECUTE ON FUNCTION private.issue_transfer_partial(uuid, double precision, text, uuid) TO authenticated;

-- ─────────────────────────────────────────────────────────────
-- 4. dispatch_transfer_to_courier (тело 039 + require_actor; проверка
--    филиала-отправителя через require_branch_access вместо ручной
--    проверки роли — легаси-роль 'admin' больше не проходит без филиала)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.dispatch_transfer_to_courier(
  p_transfer_id   uuid,
  p_courier_name  text DEFAULT NULL,
  p_courier_phone text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_transfer transfers%ROWTYPE;
  v_code text;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'User must be authenticated'; END IF;
  -- ── 095: актор (профиль есть, активен) ──
  PERFORM private.require_actor();

  SELECT * INTO v_transfer FROM transfers WHERE id = p_transfer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transfer not found'; END IF;

  -- ── 095: курьеру отдаёт филиал-отправитель (или creator/director) ──
  PERFORM private.require_branch_access(v_transfer.from_branch_id, 'Передача перевода курьеру');

  IF v_transfer.status <> 'toDelivery' THEN
    RAISE EXCEPTION 'Курьеру можно отдать только перевод «к выдаче» (текущий: %)', v_transfer.status;
  END IF;

  v_code := COALESCE(v_transfer.transaction_code, p_transfer_id::text);

  UPDATE transfers SET
    status        = 'withCourier',
    dispatched_by = v_user_id,
    dispatched_at = now(),
    courier_name  = NULLIF(trim(coalesce(p_courier_name,'')), ''),
    courier_phone = NULLIF(trim(coalesce(p_courier_phone,'')), '')
  WHERE id = p_transfer_id;

  INSERT INTO notifications (target_branch_id, type, title, body, data) VALUES
    (
      v_transfer.to_branch_id::text,
      'transfer_dispatched',
      'Перевод ' || v_code || ' у курьера',
      'Деньги переданы курьеру'
        || COALESCE(' (' || NULLIF(trim(p_courier_name),'') || ')', ''),
      jsonb_build_object(
        'transferId', p_transfer_id::text,
        'transactionCode', v_code,
        'courierName', NULLIF(trim(coalesce(p_courier_name,'')), ''),
        'courierPhone', NULLIF(trim(coalesce(p_courier_phone,'')), '')
      )
    ),
    (
      v_transfer.from_branch_id::text,
      'transfer_dispatched',
      'Перевод ' || v_code || ' отправлен курьером',
      'Вы передали наличные курьеру для доставки в '
        || COALESCE((SELECT name FROM branches WHERE id = v_transfer.to_branch_id), '—'),
      jsonb_build_object(
        'transferId', p_transfer_id::text,
        'transactionCode', v_code
      )
    );

  RETURN jsonb_build_object('success', true);
END;
$$;

GRANT EXECUTE ON FUNCTION private.dispatch_transfer_to_courier(uuid, text, text) TO authenticated;

COMMIT;
