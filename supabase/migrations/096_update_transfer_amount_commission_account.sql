-- ============================================================
-- 096: update_transfer_amount — корректировка счёта комиссии и строки
--      commissions (ACC-P0-2) + require_actor + санити суммы/курса
-- ============================================================
-- ПРОБЛЕМА (accounting.md P0-2)
--   update_transfer_amount (089) в режиме fromAccount + percentage
--   пересчитывает transfers.commission, но НЕ трогает счёт комиссии
--   (commission_account_id) и строку commissions (её вставляет
--   confirm_transfer). Пример: 1000 → 2000 при ставке 1%: на счёте комиссии
--   лежит 10, в переводе — 20. Затем delete_transfer (070:152-159) снимает
--   со счёта комиссии 20 и удаляет строку журнала на 10 → кэш ≠ журнал на
--   10, P&L завышен. Дополнительно 089 для fromAccount + fixed с валютой
--   комиссии ≠ валюте перевода пересчитывала фиксированную комиссию через
--   fx_rate в валюту ПЕРЕВОДА, хотя create_transfer (077:150-153) хранит её
--   в валюте СЧЁТА комиссии — сумма «плыла» без изменения ставки.
--   Также: нет проверки is_active (L10) и санити p_new_amount /
--   p_new_exchange_rate (NaN/Inf/1e61 проходили: в PG NaN <= 0 → false).
--
-- РЕШЕНИЕ (сигнатура прежняя → обёртки 010 и 3-арг шим 082 не меняются)
--   • require_actor() + assert_money_amount(p_new_amount),
--     assert_money_amount(p_new_exchange_rate) если курс передан.
--   • Для fromAccount комиссия считается как в create_transfer:
--     normalize_commission(type, value, commission_currency, new_amount,
--     commission_currency) — percentage: new_amount × ставка; fixed: без
--     изменений.
--   • Если комиссия изменилась и режим fromAccount — по счёту комиссии
--     проводится сторно старой (debit old, reference_type 'commission') и
--     новая (credit new, 'commission'); account_balances += (new − old) с
--     проверкой, что баланс счёта комиссии не уходит в минус. Нетто журнала
--     по счёту комиссии для перевода = новой комиссии → delete_transfer (070,
--     вычитает transfers.commission) и reverse_delivered_transfer (078,
--     откат по журналу) остаются согласованными.
--   • Строка commissions (если перевод уже принят) получает новую сумму —
--     для любого режима, т.к. она зеркалит transfers.commission.
--   • Branch-guard 089 сохранён (from ИЛИ to филиал; creator/director — все),
--     сообщение переформулировано («Доступ запрещён»), чтобы Dart не
--     классифицировал его как «Недостаточно средств»
--     (transfer_repo_impl.dart:120).
--
-- PRE-APPLY ЧЕКЛИСТ
--   1. Уже расползшиеся переводы (счёт комиссии ≠ transfers.commission):
--        select t.id, t.transaction_code, t.commission,
--               coalesce(sum(case le.type when 'credit' then le.amount
--                                         else -le.amount end), 0) as ledger_comm
--          from public.transfers t
--          left join public.ledger_entries le
--            on le.reference_id = t.id::text
--           and le.reference_type = 'commission'
--           and le.account_id = t.commission_account_id
--         where t.commission_mode = 'fromAccount'
--         group by t.id
--        having abs(t.commission - coalesce(sum(case le.type when 'credit'
--               then le.amount else -le.amount end), 0)) > 0.005;
--      Найденное исправить вручную (сторно-проводкой через adjust_balance
--      creator'ом) ДО применения.
--   2. Применять ПОСЛЕ 093.
--
-- КАК ОТКАТИТЬ
--   Переприменить тело private.update_transfer_amount из
--   089_update_transfer_amount_branch_guard.sql. НЕ рекомендуется.
-- Идемпотентно: CREATE OR REPLACE той же сигнатуры, повторный GRANT.
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION private.update_transfer_amount(
  p_transfer_id uuid,
  p_new_amount double precision,
  p_new_exchange_rate double precision DEFAULT NULL,
  p_amendment_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_t transfers%ROWTYPE;
  v_old_total double precision;
  v_old_commission double precision;
  v_new_commission double precision;
  v_comm_delta double precision := 0;
  v_comm_branch uuid;
  v_comm_currency text;
  v_comm_balance double precision;
  v_new_total double precision;
  v_eff_rate double precision;
  v_receiver double precision;
  v_balance double precision;
  v_delta double precision;
  v_code text;
  v_actor_name text;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'User must be authenticated'; END IF;
  -- ── 096: актор + санити ──
  PERFORM private.require_actor();
  PERFORM private.assert_money_amount(p_new_amount, 'Новая сумма перевода');
  IF p_new_exchange_rate IS NOT NULL THEN
    PERFORM private.assert_money_amount(p_new_exchange_rate, 'Курс');
  END IF;

  SELECT * INTO v_t FROM transfers WHERE id = p_transfer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transfer not found'; END IF;

  -- ── 089: branch-guard (creator/director — всегда; иначе свой from/to) ──
  IF NOT (private.is_creator_or_director()
          OR private.branch_allowed(v_t.from_branch_id)
          OR private.branch_allowed(v_t.to_branch_id)) THEN
    RAISE EXCEPTION USING ERRCODE = '42501',
      MESSAGE = 'Доступ запрещён: перевод относится к другому филиалу';
  END IF;

  IF v_t.status = 'delivered' THEN
    RAISE EXCEPTION 'Изменять сумму выданного перевода нельзя';
  END IF;
  IF v_t.status NOT IN ('created', 'toDelivery', 'withCourier') THEN
    RAISE EXCEPTION 'Изменение суммы недоступно для статуса %', v_t.status;
  END IF;
  IF COALESCE(v_t.issued_amount, 0) > 0 THEN
    RAISE EXCEPTION 'По переводу уже есть выдачи — изменение суммы недоступно';
  END IF;
  IF v_t.via_counterparty_id IS NOT NULL THEN
    RAISE EXCEPTION 'Перевод привязан к партнёру — сумму меняйте через отвязку (detach), правку и повторную привязку';
  END IF;

  v_old_total := CASE WHEN v_t.commission_mode = 'fromSender'
                      THEN v_t.amount + v_t.commission
                      ELSE v_t.amount END;
  v_old_commission := COALESCE(v_t.commission, 0);

  -- ── 096: комиссия fromAccount — в валюте счёта комиссии, как в 077 ──
  IF v_t.commission_mode = 'fromAccount' THEN
    v_new_commission := private.normalize_commission(
      v_t.commission_type, v_t.commission_value, v_t.commission_currency,
      p_new_amount, v_t.commission_currency
    );
  ELSE
    v_new_commission := private.normalize_commission(
      v_t.commission_type, v_t.commission_value, v_t.commission_currency,
      p_new_amount, v_t.currency
    );
  END IF;
  v_new_commission := COALESCE(v_new_commission, 0);
  PERFORM private.assert_money_amount(v_new_commission, 'Комиссия', true);
  v_comm_delta := v_new_commission - v_old_commission;

  v_new_total := CASE WHEN v_t.commission_mode = 'fromSender'
                      THEN p_new_amount + v_new_commission
                      ELSE p_new_amount END;

  v_eff_rate := COALESCE(p_new_exchange_rate, v_t.exchange_rate);
  v_receiver := CASE v_t.commission_mode
    WHEN 'fromTransfer' THEN p_new_amount - v_new_commission
    WHEN 'toReceiver'   THEN p_new_amount + v_new_commission
    ELSE p_new_amount
  END;

  v_delta := v_old_total - v_new_total;
  v_code := COALESCE(v_t.transaction_code, p_transfer_id::text);

  -- ── Счёт-источник (089 без изменений) ──
  SELECT balance INTO v_balance FROM account_balances WHERE account_id = v_t.from_account_id FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO account_balances (account_id, branch_id, balance, currency, updated_at)
    VALUES (v_t.from_account_id, v_t.from_branch_id, v_delta, v_t.currency, now());
  ELSE
    IF v_balance + v_delta < 0 THEN
      RAISE EXCEPTION 'Недостаточно средств на счёте отправителя';
    END IF;
    UPDATE account_balances
      SET balance = balance + v_delta, updated_at = now()
      WHERE account_id = v_t.from_account_id;
  END IF;

  INSERT INTO ledger_entries (branch_id, account_id, type, amount, currency,
                              reference_type, reference_id, transaction_code, description, created_by)
  VALUES (v_t.from_branch_id, v_t.from_account_id, 'credit', v_old_total, v_t.currency,
          'transfer', p_transfer_id::text, v_code, 'Сторно (изменён): ' || v_code, v_user_id);

  INSERT INTO ledger_entries (branch_id, account_id, type, amount, currency,
                              reference_type, reference_id, transaction_code, description, created_by)
  VALUES (v_t.from_branch_id, v_t.from_account_id, 'debit', v_new_total, v_t.currency,
          'transfer', p_transfer_id::text, v_code,
          'Перевод ' || v_code || ' (изменён, ожидает подтверждения)', v_user_id);

  -- ── 096 (ACC-P0-2): счёт комиссии в режиме fromAccount ──
  IF v_t.commission_mode = 'fromAccount' AND abs(v_comm_delta) > 1e-9 THEN
    IF v_t.commission_account_id IS NULL THEN
      RAISE EXCEPTION 'У перевода в режиме «комиссия на отдельный счёт» не указан счёт комиссии — изменение суммы невозможно';
    END IF;

    SELECT branch_id, currency INTO v_comm_branch, v_comm_currency
      FROM branch_accounts WHERE id = v_t.commission_account_id;
    IF v_comm_branch IS NULL THEN
      RAISE EXCEPTION 'Счёт комиссии не найден';
    END IF;

    INSERT INTO account_balances (account_id, branch_id, balance, currency, updated_at)
    VALUES (v_t.commission_account_id, v_comm_branch, 0, v_comm_currency, now())
    ON CONFLICT (account_id) DO NOTHING;

    SELECT balance INTO v_comm_balance
      FROM account_balances WHERE account_id = v_t.commission_account_id FOR UPDATE;
    v_comm_balance := COALESCE(v_comm_balance, 0);

    IF v_comm_balance + v_comm_delta < 0 THEN
      RAISE EXCEPTION 'Недостаточно средств на счёте комиссии для корректировки. Доступно: %, нужно списать: %',
        round(v_comm_balance::numeric, 2), round((-v_comm_delta)::numeric, 2);
    END IF;

    UPDATE account_balances
       SET balance = balance + v_comm_delta, updated_at = now()
     WHERE account_id = v_t.commission_account_id;

    -- Сторно старой комиссии + новая (обе 'commission', как в create_transfer).
    IF v_old_commission > 0 THEN
      INSERT INTO ledger_entries (branch_id, account_id, type, amount, currency,
                                  reference_type, reference_id, transaction_code, description, created_by)
      VALUES (v_comm_branch, v_t.commission_account_id, 'debit', v_old_commission, v_comm_currency,
              'commission', p_transfer_id::text, v_code,
              'Сторно комиссии (изменён): ' || v_code, v_user_id);
    END IF;
    IF v_new_commission > 0 THEN
      INSERT INTO ledger_entries (branch_id, account_id, type, amount, currency,
                                  reference_type, reference_id, transaction_code, description, created_by)
      VALUES (v_comm_branch, v_t.commission_account_id, 'credit', v_new_commission, v_comm_currency,
              'commission', p_transfer_id::text, v_code,
              'Доход: комиссия по переводу ' || v_code || ' (изменён)', v_user_id);
    END IF;
  END IF;

  -- ── 096 (ACC-P0-2): строка аналитики commissions (есть после confirm) ──
  IF abs(v_comm_delta) > 1e-9 THEN
    UPDATE commissions
       SET amount = v_new_commission
     WHERE transfer_id = p_transfer_id;
  END IF;

  UPDATE transfers SET
    amount = p_new_amount,
    commission = v_new_commission,
    exchange_rate = v_eff_rate,
    converted_amount = v_receiver * v_eff_rate,
    amendment_history = COALESCE(amendment_history, '[]'::jsonb) || jsonb_build_array(
      jsonb_build_object(
        'at', now(),
        'userId', v_user_id::text,
        'note', p_amendment_note,
        'changes', jsonb_build_object(
          'amount', jsonb_build_object('from', v_t.amount, 'to', p_new_amount),
          'commission', jsonb_build_object('from', v_t.commission, 'to', v_new_commission),
          'exchangeRate', jsonb_build_object('from', v_t.exchange_rate, 'to', v_eff_rate),
          'commissionAccountDelta',
            CASE WHEN v_t.commission_mode = 'fromAccount' THEN v_comm_delta ELSE NULL END
        )
      )
    )
  WHERE id = p_transfer_id;

  -- ─── Уведомления — второму бухгалтеру (другой филиал) и принимающему. ───
  SELECT display_name INTO v_actor_name FROM users WHERE id = v_user_id;

  INSERT INTO notifications (target_branch_id, type, title, body, data) VALUES
    (
      v_t.to_branch_id::text,
      'transfer_amended',
      'Перевод ' || v_code || ' изменён',
      COALESCE(v_actor_name, 'Бухгалтер')
        || ' изменил сумму перевода: '
        || to_char(v_t.amount::numeric, 'FM999G999G990D00') || ' → '
        || to_char(p_new_amount::numeric, 'FM999G999G990D00') || ' ' || v_t.currency
        || COALESCE('. Заметка: ' || NULLIF(trim(p_amendment_note), ''), ''),
      jsonb_build_object(
        'transferId', p_transfer_id::text,
        'transactionCode', v_code,
        'oldAmount', v_t.amount,
        'newAmount', p_new_amount,
        'currency', v_t.currency,
        'amendedBy', v_user_id::text,
        'note', p_amendment_note
      )
    ),
    (
      v_t.from_branch_id::text,
      'transfer_amended',
      'Перевод ' || v_code || ' изменён',
      'Сумма перевода обновлена: '
        || to_char(v_t.amount::numeric, 'FM999G999G990D00') || ' → '
        || to_char(p_new_amount::numeric, 'FM999G999G990D00') || ' ' || v_t.currency,
      jsonb_build_object(
        'transferId', p_transfer_id::text,
        'transactionCode', v_code,
        'oldAmount', v_t.amount,
        'newAmount', p_new_amount,
        'currency', v_t.currency,
        'amendedBy', v_user_id::text,
        'note', p_amendment_note
      )
    );

  RETURN jsonb_build_object('success', true);
END;
$$;

GRANT EXECUTE ON FUNCTION
  private.update_transfer_amount(uuid, double precision, double precision, text)
  TO authenticated;

COMMIT;
