-- ============================================================
-- 108: Изоляция отчётов по филиалам и лимиты полей
-- ============================================================
-- Номер 108, а не 100: на ноутбуке есть незакоммиченные миграции до 107,
-- чтобы номера не столкнулись.
--
-- ПРОБЛЕМЫ (аудит 2026-12-22)
--   1. Аналитические RPC (commission_profit_by_branch/_totals,
--      transfer_profit_summary, partner_profit_top_partners) — SECURITY
--      DEFINER и не проверяют вызывающего: фильтр по филиалу ставит только
--      Dart. Бухгалтер, вызвав RPC напрямую с NULL, видит оборот и прибыль
--      всех филиалов.
--   2. RPC по партнёрам (counterparty_tx_detail, recent_partner_receivers,
--      transfers_missing_rates_for_partner) отдают имена/телефоны
--      получателей из переводов чужих филиалов.
--   3. Таблицы aml_flags и deleted_transfers читаются всеми (USING true).
--   4. clients_insert/clients_update проверяют только роль, не филиал.
--   5. notif_insert WITH CHECK(true), counters_all FOR ALL USING(true),
--      прямые записи в purchases в обход create_purchase.
--   6. На сервере нет лимитов длины текстов и формата телефона, процент
--      комиссии не ограничен 100.
--
-- РЕШЕНИЕ
--   • creator и director видят аналитику всех филиалов, как и раньше
--     (Dart передаёт для них NULL). Остальные — только свои филиалы:
--     запрос по чужому филиалу возвращает пусто, NULL = «все мои».
--   • В партнёрских RPC операции чужих филиалов остаются (нужны для сверки
--     с партнёром), но имя/телефон/инфо получателя в них скрыты.
--   • Лимиты длины — триггерами, проверяющими только ИЗМЕНЁННЫЕ поля:
--     старые длинные строки не ломают смену статуса и прочие обновления.
--   • users_select не трогаем: Dart показывает имена авторов переводов из
--     других филиалов, сужение сломает экраны (вынесено отдельно).
-- ============================================================

BEGIN;

-- ─────────────────────────────────────────────────────────────
-- 0. Хелперы
-- ─────────────────────────────────────────────────────────────

-- Филиалы, доступные для отчётов. NULL = без ограничения (creator/director).
CREATE OR REPLACE FUNCTION private.report_branch_scope(p_requested uuid[])
RETURNS uuid[]
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_allowed uuid[];
BEGIN
  PERFORM private.require_actor();
  IF private.is_creator_or_director() THEN
    RETURN p_requested;
  END IF;
  SELECT COALESCE(array_agg(b::uuid), '{}')
    INTO v_allowed
    FROM unnest(COALESCE(private.user_branches(), '{}')) AS b
   WHERE b ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  IF p_requested IS NULL THEN
    RETURN v_allowed;
  END IF;
  RETURN ARRAY(SELECT x FROM unnest(p_requested) AS x WHERE x = ANY(v_allowed));
END;
$$;

-- Видит ли вызывающий перевод (по филиалу отправки или получения).
CREATE OR REPLACE FUNCTION private.transfer_visible(p_transfer_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT private.is_creator_or_director()
      OR EXISTS (
           SELECT 1 FROM transfers t
            WHERE t.id = p_transfer_id
              AND (private.branch_allowed(t.from_branch_id)
                   OR private.branch_allowed(t.to_branch_id)));
$$;

REVOKE ALL ON FUNCTION private.report_branch_scope(uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.transfer_visible(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.report_branch_scope(uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.transfer_visible(uuid) TO authenticated, service_role;

-- ─────────────────────────────────────────────────────────────
-- 1. Аналитика комиссий: тело переезжает в private, в public — обёртка
-- ─────────────────────────────────────────────────────────────
DO $$
BEGIN
  IF to_regprocedure('private.commission_profit_by_branch(timestamptz,timestamptz,uuid[])') IS NULL THEN
    ALTER FUNCTION public.commission_profit_by_branch(timestamptz, timestamptz, uuid[]) SET SCHEMA private;
  END IF;
  IF to_regprocedure('private.commission_profit_totals(timestamptz,timestamptz,uuid[])') IS NULL THEN
    ALTER FUNCTION public.commission_profit_totals(timestamptz, timestamptz, uuid[]) SET SCHEMA private;
  END IF;
END $$;

REVOKE ALL ON FUNCTION private.commission_profit_by_branch(timestamptz, timestamptz, uuid[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.commission_profit_totals(timestamptz, timestamptz, uuid[]) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.commission_profit_by_branch(
  p_start      timestamptz DEFAULT NULL,
  p_end        timestamptz DEFAULT NULL,
  p_branch_ids uuid[] DEFAULT NULL
) RETURNS TABLE (
  branch_id        uuid,
  branch_code      text,
  branch_name      text,
  currency         text,
  transfer_count   bigint,
  total_commission double precision
)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT * FROM private.commission_profit_by_branch(
    p_start, p_end, private.report_branch_scope(p_branch_ids));
$$;

CREATE OR REPLACE FUNCTION public.commission_profit_totals(
  p_start      timestamptz DEFAULT NULL,
  p_end        timestamptz DEFAULT NULL,
  p_branch_ids uuid[] DEFAULT NULL
) RETURNS TABLE (
  currency         text,
  transfer_count   bigint,
  total_commission double precision
)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT * FROM private.commission_profit_totals(
    p_start, p_end, private.report_branch_scope(p_branch_ids));
$$;

-- ─────────────────────────────────────────────────────────────
-- 2. transfer_profit_summary: для не-админа — по каждому своему филиалу
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.transfer_profit_summary(
  p_branch_id     uuid DEFAULT NULL,
  p_start         timestamptz DEFAULT NULL,
  p_end           timestamptz DEFAULT NULL,
  p_partner_only  boolean DEFAULT false
) RETURNS TABLE (
  branch_id uuid,
  currency text,
  transfer_count bigint,
  total_volume double precision,
  spread_profit double precision,
  commission_profit double precision,
  is_partner boolean
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
  v_scope uuid[] := private.report_branch_scope(
    CASE WHEN p_branch_id IS NULL THEN NULL ELSE ARRAY[p_branch_id] END);
  v_b uuid;
BEGIN
  IF private.is_creator_or_director() THEN
    RETURN QUERY SELECT * FROM private.transfer_profit_summary(
      p_branch_id, p_start, p_end, p_partner_only);
    RETURN;
  END IF;
  FOREACH v_b IN ARRAY v_scope LOOP
    RETURN QUERY SELECT * FROM private.transfer_profit_summary(
      v_b, p_start, p_end, p_partner_only);
  END LOOP;
END;
$$;

-- ─────────────────────────────────────────────────────────────
-- 3. partner_profit_top_partners: для не-админа — сумма по своим филиалам
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.partner_profit_top_partners(
  p_start timestamptz DEFAULT NULL,
  p_end   timestamptz DEFAULT NULL,
  p_limit int DEFAULT 5,
  p_branch_id uuid DEFAULT NULL
) RETURNS TABLE (
  counterparty_id uuid,
  name text,
  city text,
  transfer_count bigint,
  total_volume_usd_proxy double precision,
  total_spread_proxy double precision,
  total_commission_proxy double precision
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
  v_scope uuid[] := private.report_branch_scope(
    CASE WHEN p_branch_id IS NULL THEN NULL ELSE ARRAY[p_branch_id] END);
BEGIN
  IF private.is_creator_or_director() THEN
    RETURN QUERY SELECT * FROM private.partner_profit_top_partners(
      p_start, p_end, p_limit, p_branch_id);
    RETURN;
  END IF;
  IF cardinality(v_scope) = 0 THEN
    RETURN;
  END IF;
  IF cardinality(v_scope) = 1 THEN
    RETURN QUERY SELECT * FROM private.partner_profit_top_partners(
      p_start, p_end, p_limit, v_scope[1]);
    RETURN;
  END IF;
  RETURN QUERY
    SELECT x.counterparty_id,
           max(x.name),
           max(x.city),
           sum(x.transfer_count)::bigint,
           sum(x.total_volume_usd_proxy),
           sum(x.total_spread_proxy),
           sum(x.total_commission_proxy)
      FROM unnest(v_scope) AS b(id)
      CROSS JOIN LATERAL private.partner_profit_top_partners(
        p_start, p_end, 10000, b.id) AS x
     GROUP BY x.counterparty_id
     ORDER BY 5 DESC NULLS LAST
     LIMIT GREATEST(COALESCE(p_limit, 5), 0);
END;
$$;

-- ─────────────────────────────────────────────────────────────
-- 4. Партнёрские RPC: данные получателей только из своих переводов
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.counterparty_tx_detail(
  p_counterparty_id uuid,
  p_limit int DEFAULT 100
) RETURNS TABLE (
  id uuid, kind text, amount double precision, currency text,
  description text, created_at timestamptz, transfer_id uuid,
  transaction_code text, payout_method text,
  buy_rate double precision, sell_rate double precision,
  base_currency text, spread_profit double precision,
  transfer_amount double precision, transfer_currency text,
  via_counterparty boolean,
  closes_amount double precision, closes_currency text,
  expected_rate double precision,
  settlement_profit double precision, settlement_profit_currency text,
  receiver_name text, receiver_phone text, receiver_info text
)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT d.id, d.kind, d.amount, d.currency, d.description, d.created_at,
         d.transfer_id, d.transaction_code, d.payout_method,
         d.buy_rate, d.sell_rate, d.base_currency, d.spread_profit,
         d.transfer_amount, d.transfer_currency, d.via_counterparty,
         d.closes_amount, d.closes_currency, d.expected_rate,
         d.settlement_profit, d.settlement_profit_currency,
         CASE WHEN v.ok THEN d.receiver_name  END,
         CASE WHEN v.ok THEN d.receiver_phone END,
         CASE WHEN v.ok THEN d.receiver_info  END
    FROM private.counterparty_tx_detail(p_counterparty_id, p_limit) AS d
    CROSS JOIN LATERAL (
      SELECT d.transfer_id IS NULL OR private.transfer_visible(d.transfer_id) AS ok
    ) AS v;
$$;

CREATE OR REPLACE FUNCTION public.transfers_missing_rates_for_partner(
  p_counterparty_id uuid,
  p_limit int DEFAULT 200
) RETURNS TABLE (
  id uuid,
  transaction_code text,
  amount double precision,
  currency text,
  to_currency text,
  receiver_name text,
  created_at timestamptz,
  status text
)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT m.id, m.transaction_code, m.amount, m.currency, m.to_currency,
         CASE WHEN private.transfer_visible(m.id) THEN m.receiver_name END,
         m.created_at, m.status
    FROM private.transfers_missing_rates_for_partner(p_counterparty_id, p_limit) AS m;
$$;

-- Подсказки получателей: только из переводов своих филиалов.
CREATE OR REPLACE FUNCTION private.recent_partner_receivers(
  p_counterparty_id uuid,
  p_limit int DEFAULT 10
) RETURNS TABLE (
  phone text,
  name text,
  info text,
  last_amount double precision,
  last_currency text,
  last_at timestamptz,
  transfer_count bigint
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  WITH ranked AS (
    SELECT
      t.receiver_phone AS phone,
      t.receiver_name  AS name,
      t.receiver_info  AS info,
      t.amount         AS amount,
      t.currency       AS currency,
      t.created_at     AS created_at,
      ROW_NUMBER() OVER (
        PARTITION BY COALESCE(t.receiver_phone, t.receiver_name)
        ORDER BY t.created_at DESC
      ) AS rn,
      COUNT(*) OVER (PARTITION BY COALESCE(t.receiver_phone, t.receiver_name))
        AS transfer_count
    FROM transfers t
    WHERE t.via_counterparty_id = p_counterparty_id
      AND (t.receiver_phone IS NOT NULL OR t.receiver_name IS NOT NULL)
      AND (private.is_creator_or_director()
           OR private.branch_allowed(t.from_branch_id)
           OR private.branch_allowed(t.to_branch_id))
  )
  SELECT phone, name, info, amount AS last_amount,
         currency AS last_currency, created_at AS last_at,
         transfer_count
  FROM ranked
  WHERE rn = 1
  ORDER BY created_at DESC
  LIMIT p_limit;
$$;

-- Права на пересозданные public-обёртки (по правилу 099).
REVOKE ALL ON FUNCTION public.commission_profit_by_branch(timestamptz, timestamptz, uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.commission_profit_totals(timestamptz, timestamptz, uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.transfer_profit_summary(uuid, timestamptz, timestamptz, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.partner_profit_top_partners(timestamptz, timestamptz, int, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.counterparty_tx_detail(uuid, int) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.transfers_missing_rates_for_partner(uuid, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.commission_profit_by_branch(timestamptz, timestamptz, uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.commission_profit_totals(timestamptz, timestamptz, uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.transfer_profit_summary(uuid, timestamptz, timestamptz, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.partner_profit_top_partners(timestamptz, timestamptz, int, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.counterparty_tx_detail(uuid, int) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.transfers_missing_rates_for_partner(uuid, int) TO authenticated, service_role;

-- ─────────────────────────────────────────────────────────────
-- 5. Политики таблиц
-- ─────────────────────────────────────────────────────────────

-- aml_flags: та же область, что у aml_flags_list (073).
DROP POLICY IF EXISTS aml_flags_select ON public.aml_flags;
CREATE POLICY aml_flags_select ON public.aml_flags
  FOR SELECT TO authenticated
  USING (
    private.is_creator_or_director()
    OR created_by = auth.uid()
    OR (transfer_id IS NOT NULL AND private.transfer_visible(transfer_id))
  );

-- deleted_transfers: как у transfers — по филиалам.
DROP POLICY IF EXISTS deleted_transfers_select ON public.deleted_transfers;
CREATE POLICY deleted_transfers_select ON public.deleted_transfers
  FOR SELECT TO authenticated
  USING (
    private.is_creator_or_director()
    OR private.branch_allowed(from_branch_id)
    OR private.branch_allowed(to_branch_id)
  );

-- clients: запись только в своём филиале (Dart пишет через create_client,
-- прямые insert/update из приложения не используются).
DROP POLICY IF EXISTS "clients_insert" ON public.clients;
CREATE POLICY "clients_insert" ON public.clients FOR INSERT TO authenticated
  WITH CHECK (
    private.get_user_role() IN ('creator', 'director', 'accountant')
    AND (private.is_creator_or_director()
         OR (branch_id IS NOT NULL AND branch_id = ANY(private.user_branches())))
  );
DROP POLICY IF EXISTS "clients_update" ON public.clients;
CREATE POLICY "clients_update" ON public.clients FOR UPDATE TO authenticated
  USING (
    private.get_user_role() IN ('creator', 'director', 'accountant')
    AND (private.is_creator_or_director()
         OR (branch_id IS NOT NULL AND branch_id = ANY(private.user_branches())))
  )
  WITH CHECK (
    private.is_creator_or_director()
    OR (branch_id IS NOT NULL AND branch_id = ANY(private.user_branches()))
  );

-- notifications: пишут только SECURITY DEFINER-функции и service_role.
DROP POLICY IF EXISTS "notif_insert" ON public.notifications;

-- counters: номера выдаёт private.next_transaction_code (DEFINER).
DROP POLICY IF EXISTS "counters_all" ON public.counters;
DROP POLICY IF EXISTS "counters_select" ON public.counters;
CREATE POLICY "counters_select" ON public.counters
  FOR SELECT TO authenticated USING (true);

-- purchases: только через RPC (create_purchase и др.), как деньги в 097.
DROP POLICY IF EXISTS "purchases_insert" ON public.purchases;
DROP POLICY IF EXISTS "purchases_update" ON public.purchases;
DROP POLICY IF EXISTS "purchases_delete" ON public.purchases;

-- ─────────────────────────────────────────────────────────────
-- 6. Лимиты полей (проверяются только изменённые значения)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.check_text_field(
  p_new text, p_old text, p_max int, p_label text, p_required boolean DEFAULT false
) RETURNS void
LANGUAGE plpgsql IMMUTABLE
AS $$
BEGIN
  IF p_new IS NOT DISTINCT FROM p_old THEN
    RETURN;
  END IF;
  IF p_required AND btrim(COALESCE(p_new, '')) = '' THEN
    RAISE EXCEPTION USING ERRCODE = '23514',
      MESSAGE = format('Поле «%s» не может быть пустым.', p_label);
  END IF;
  IF p_new IS NOT NULL AND char_length(p_new) > p_max THEN
    RAISE EXCEPTION USING ERRCODE = '23514',
      MESSAGE = format('Поле «%s» длиннее %s символов.', p_label, p_max);
  END IF;
END;
$$;

-- Телефон: пусто или +, цифры, пробелы, скобки, дефисы; 5–20 цифр.
CREATE OR REPLACE FUNCTION private.check_phone_field(
  p_new text, p_old text, p_label text
) RETURNS void
LANGUAGE plpgsql IMMUTABLE
AS $$
DECLARE
  v_digits int;
BEGIN
  IF p_new IS NOT DISTINCT FROM p_old OR btrim(COALESCE(p_new, '')) = '' THEN
    RETURN;
  END IF;
  v_digits := char_length(regexp_replace(p_new, '\D', '', 'g'));
  IF char_length(p_new) > 32
     OR p_new !~ '^\s*\+?[0-9 ()\-]+\s*$'
     OR v_digits NOT BETWEEN 5 AND 20 THEN
    RAISE EXCEPTION USING ERRCODE = '23514',
      MESSAGE = format('Поле «%s»: неверный формат телефона.', p_label);
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION private.trg_transfers_field_limits()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
  o transfers%ROWTYPE;
BEGIN
  IF TG_OP = 'UPDATE' THEN o := OLD; END IF;
  PERFORM private.check_text_field(NEW.sender_name,   o.sender_name,   200,  'Отправитель');
  PERFORM private.check_text_field(NEW.receiver_name, o.receiver_name, 200,  'Получатель');
  PERFORM private.check_text_field(NEW.sender_info,   o.sender_info,   500,  'Инфо отправителя');
  PERFORM private.check_text_field(NEW.receiver_info, o.receiver_info, 500,  'Инфо получателя');
  PERFORM private.check_text_field(NEW.description,   o.description,   1000, 'Описание');
  PERFORM private.check_phone_field(NEW.sender_phone,   o.sender_phone,   'Телефон отправителя');
  PERFORM private.check_phone_field(NEW.receiver_phone, o.receiver_phone, 'Телефон получателя');
  IF NEW.commission_type = 'percentage'
     AND NEW.commission_value IS DISTINCT FROM o.commission_value
     AND NEW.commission_value > 100 THEN
    RAISE EXCEPTION USING ERRCODE = '23514',
      MESSAGE = 'Процент комиссии не может быть больше 100.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION private.trg_clients_field_limits()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
  o clients%ROWTYPE;
BEGIN
  IF TG_OP = 'UPDATE' THEN o := OLD; END IF;
  PERFORM private.check_text_field(NEW.name,    o.name,    200, 'Имя клиента', true);
  PERFORM private.check_text_field(NEW.country, o.country, 100, 'Страна');
  PERFORM private.check_phone_field(NEW.phone,  o.phone,   'Телефон клиента');
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION private.trg_named_entity_limits()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
  v_old text;
BEGIN
  IF TG_OP = 'UPDATE' THEN v_old := OLD.name; END IF;
  PERFORM private.check_text_field(NEW.name, v_old, 100, 'Название', true);
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION private.trg_purchases_field_limits()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
  o purchases%ROWTYPE;
BEGIN
  IF TG_OP = 'UPDATE' THEN o := OLD; END IF;
  PERFORM private.check_text_field(NEW.client_name, o.client_name, 200,  'Клиент');
  PERFORM private.check_text_field(NEW.description, o.description, 1000, 'Описание');
  PERFORM private.check_text_field(NEW.category,    o.category,    100,  'Категория');
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION private.trg_counterparties_field_limits()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
  o counterparties%ROWTYPE;
BEGIN
  IF TG_OP = 'UPDATE' THEN o := OLD; END IF;
  PERFORM private.check_text_field(NEW.name,  o.name,  200,  'Партнёр', true);
  PERFORM private.check_text_field(NEW.city,  o.city,  100,  'Город');
  PERFORM private.check_text_field(NEW.notes, o.notes, 1000, 'Заметки');
  PERFORM private.check_phone_field(NEW.phone, o.phone, 'Телефон партнёра');
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.check_text_field(text, text, int, text, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.check_phone_field(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.check_text_field(text, text, int, text, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.check_phone_field(text, text, text) TO authenticated, service_role;

DROP TRIGGER IF EXISTS trg_field_limits ON public.transfers;
CREATE TRIGGER trg_field_limits BEFORE INSERT OR UPDATE ON public.transfers
  FOR EACH ROW EXECUTE FUNCTION private.trg_transfers_field_limits();

DROP TRIGGER IF EXISTS trg_field_limits ON public.clients;
CREATE TRIGGER trg_field_limits BEFORE INSERT OR UPDATE ON public.clients
  FOR EACH ROW EXECUTE FUNCTION private.trg_clients_field_limits();

DROP TRIGGER IF EXISTS trg_field_limits ON public.branches;
CREATE TRIGGER trg_field_limits BEFORE INSERT OR UPDATE ON public.branches
  FOR EACH ROW EXECUTE FUNCTION private.trg_named_entity_limits();

DROP TRIGGER IF EXISTS trg_field_limits ON public.branch_accounts;
CREATE TRIGGER trg_field_limits BEFORE INSERT OR UPDATE ON public.branch_accounts
  FOR EACH ROW EXECUTE FUNCTION private.trg_named_entity_limits();

DROP TRIGGER IF EXISTS trg_field_limits ON public.purchases;
CREATE TRIGGER trg_field_limits BEFORE INSERT OR UPDATE ON public.purchases
  FOR EACH ROW EXECUTE FUNCTION private.trg_purchases_field_limits();

DROP TRIGGER IF EXISTS trg_field_limits ON public.counterparties;
CREATE TRIGGER trg_field_limits BEFORE INSERT OR UPDATE ON public.counterparties
  FOR EACH ROW EXECUTE FUNCTION private.trg_counterparties_field_limits();

COMMIT;
