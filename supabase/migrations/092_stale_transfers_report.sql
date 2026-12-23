-- ============================================================
-- 092: Отчёт «зависшие переводы старше N дней» (F7 aging)
-- ============================================================
-- ПРОБЛЕМА (F7, ре-аудит 07.2026): невостребованные переводы не имеют
-- aging/expiry/отчёта — перевод в created/toDelivery/withCourier может висеть
-- вечно, никакого способа увидеть «залежавшиеся» нет. Единственный выход —
-- delete_transfer вручную.
--
-- РЕШЕНИЕ (минимальное, read-only, без изменения схемы/статусов): RPC-отчёт
-- поверх существующих transfers.created_at + status. Branch-scoped: accountant
-- видит только свои филиалы, creator/director — все. Индекс idx_transfers_status
-- (status, created_at DESC) уже покрывает запрос.
-- p_days — порог (дефолт 7), продуктовый параметр. Идемпотентно.
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.stale_transfers_report(p_days int DEFAULT 7)
RETURNS TABLE (
  id uuid,
  transaction_code text,
  status text,
  from_branch_id uuid,
  to_branch_id uuid,
  amount double precision,
  currency text,
  created_at timestamptz,
  age_days int
)
LANGUAGE sql SECURITY DEFINER
SET search_path = public
AS $$
  SELECT t.id, t.transaction_code, t.status,
         t.from_branch_id, t.to_branch_id,
         t.amount, t.currency, t.created_at,
         EXTRACT(day FROM now() - t.created_at)::int AS age_days
  FROM public.transfers t
  WHERE t.status IN ('created', 'toDelivery', 'withCourier')   -- ещё не выдан
    AND t.created_at < now() - make_interval(days => GREATEST(COALESCE(p_days, 7), 0))
    AND (
      private.is_creator_or_director()
      OR t.from_branch_id::text = ANY(private.user_branches())
      OR t.to_branch_id::text   = ANY(private.user_branches())
    )
  ORDER BY t.created_at ASC;   -- самые старые сверху
$$;

REVOKE ALL ON FUNCTION public.stale_transfers_report(int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.stale_transfers_report(int) TO authenticated, service_role;

COMMIT;
