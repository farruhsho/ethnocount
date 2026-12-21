-- ============================================================
-- 093: require_actor() + защита public.users от «призраков» (P0-5)
-- ============================================================
-- ПРОБЛЕМА
--   (1) Повышение привилегий через «призрачную» сессию (logic.md C3).
--       Политика users_insert (079:406) = WITH CHECK (id = auth.uid()),
--       BEFORE INSERT-стража на роль нет. Призрак возникает штатно:
--       admin-delete-user сначала удаляет public.users (RPC 013), затем
--       auth.admin.deleteUser падает на FK created_by → auth.users (001,
--       без ON DELETE). Уволенный сотрудник с живым refresh-токеном делает
--       POST /rest/v1/users {id: self, role: 'creator'} и получает всё.
--   (2) Хардкод автоповышения farruh@gmail.com → creator при регистрации
--       (009, public.handle_new_user, ON CONFLICT DO UPDATE SET role).
--       Кто первым зарегистрирует этот (чужой) Gmail — станет корневым
--       creator. Плюс email-«защита» в admin_set_user_role /
--       admin_set_user_active / admin_delete_user (013) делает такой аккаунт
--       неудаляемым и недеактивируемым, даже если он всего лишь accountant.
--   (3) Денежные RPC не проверяют is_active (logic.md L10): деактивированный
--       пользователь с живым JWT продолжает проводить деньги; user_branches()
--       (011) не смотрит на is_active → RLS продолжает отдавать данные филиала.
--   (4) Удаление пользователя с финансовой историей невозможно в принципе
--       (FK created_by/performed_by → auth.users без ON DELETE), но RPC 013
--       успевает удалить профиль → призрак (см. п.1).
--
-- РЕШЕНИЕ
--   • private.require_actor(p_roles text[]) — единый «актор»: есть auth.uid(),
--     есть строка public.users, is_active = true, (опц.) роль из списка.
--     Ошибки — SQLSTATE 42501. Подключается к денежным RPC в 094–096.
--   • private.require_branch_access(branch, action) — creator/director: всё;
--     остальные: только филиалы из assigned_branch_ids (через branch_allowed).
--   • private.assert_money_amount(value, label, allow_zero) — единая санити
--     суммы: не NULL, не NaN (в PG NaN = NaN → TRUE, поэтому проверка
--     `x = x` в 077 NaN сам по себе не ловит — там его отсекает только кап), не ±Infinity, > 0 (или ≥ 0), ≤ 1e12.
--   • private.user_branches(): учитывает is_active — деактивированный
--     пользователь перестаёт видеть данные филиалов через RLS сразу, не
--     дожидаясь истечения JWT.
--   • users_insert: только creator; плюс BEFORE INSERT-триггер
--     users_guard_insert: при наличии auth.uid() вставлять профиль может
--     только активный creator. Системные вставки (триггер регистрации в
--     контексте GoTrue, service_role из edge-функций, миграции) идут без
--     auth.uid() и проходят.
--   • public.handle_new_user(): без email-хардкода. Bootstrap-creator —
--     только самый первый пользователь системы (advisory-lock против гонки),
--     все остальные самостоятельные регистрации → accountant, is_active=false
--     (активирует creator/director). admin-create-user после триггера сам
--     ставит is_active=true (см. supabase/functions/admin-create-user), так
--     что штатное создание сотрудников не ломается.
--   • admin_set_user_role / admin_set_user_active / admin_delete_user:
--     email-защита farruh@gmail.com сужена — действует, только если целевой
--     пользователь СЕЙЧАС creator (защита владельца сохраняется, но
--     самозванец-accountant с этим email больше не «бессмертен»).
--   • admin_delete_user: если у пользователя есть финансовая/аудиторская
--     история (любая строка, ссылающаяся на него FK без CASCADE/SET NULL) —
--     НЕ удаляем, а деактивируем (is_active=false) и возвращаем
--     {mode:'deactivated'}; edge-функция admin-delete-user в этом режиме
--     банит auth-аккаунт (ban_duration). Без истории — {mode:'deleted'},
--     профиль удаляется, edge удаляет auth-аккаунт.
--
-- PRE-APPLY ЧЕКЛИСТ (выполнить на живой БД, только чтение)
--   1. Призраки и неактивные с живыми сессиями (logic.md §9.7):
--        select u.id, u.email from auth.users u
--          left join public.users p on p.id = u.id where p.id is null;
--      Каждого призрака — забанить в Auth (ban) ДО применения.
--   2. select id, email, role, is_active from public.users
--        where lower(email) = 'farruh@gmail.com';
--      Убедиться, что это действительно владелец (если нет — понизить роль
--      ПОСЛЕ применения миграции: защита теперь действует только на creator,
--      значит сначала admin_set_user_role → accountant невозможен, если это
--      единственный creator; назначьте настоящего владельца creator'ом).
--   3. select count(*) from public.users where role = 'creator' and is_active;
--      Должно быть ≥ 1, иначе после миграции никто не активирует новых
--      самостоятельно зарегистрированных (они теперь is_active=false).
--   4. Задеплоить обновлённую edge-функцию admin-delete-user ВМЕСТЕ с этой
--      миграцией (старая версия совместима, но после «деактивации» вернёт
--      ошибку FK от auth.admin.deleteUser — профиль при этом останется
--      деактивированным, это безопасно).
--   5. Рекомендуется GOTRUE_DISABLE_SIGNUP=true (Auth → Providers → Email →
--      «Allow new users to sign up» = off) после bootstrap'а системы.
--
-- КАК ОТКАТИТЬ
--   • public.handle_new_user — переприменить тело из 009 (НЕ рекомендуется:
--     вернёт хардкод email).
--   • private.user_branches — тело из 011 (без is_active).
--   • users_insert — политика из 079:406 (id = auth.uid() OR is_creator());
--     DROP TRIGGER trg_users_guard_insert ON public.users;
--     DROP FUNCTION private.users_guard_insert();
--   • admin_set_user_role / admin_set_user_active / admin_delete_user —
--     тела из 013. DROP FUNCTION private.user_has_history(uuid).
--   • require_actor / require_branch_access / assert_money_amount удалять
--     только после отката 094–096 (они на них ссылаются).
-- Идемпотентно: CREATE OR REPLACE, DROP ... IF EXISTS.
-- ============================================================

BEGIN;

-- ─────────────────────────────────────────────────────────────
-- 1. user_branches(): деактивированный пользователь не видит филиалы
-- ─────────────────────────────────────────────────────────────
-- Тело 011 + условие is_active. Для неактивного/отсутствующего профиля
-- функция возвращает NULL → в политиках `= ANY(NULL)` → false, как и раньше
-- для пользователя без строки.
CREATE OR REPLACE FUNCTION private.user_branches()
RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(assigned_branch_ids, '{}')
  FROM public.users
  WHERE id = auth.uid()
    AND is_active = true;
$$;

-- ─────────────────────────────────────────────────────────────
-- 2. require_actor(): профиль есть, активен, роль допустима
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.require_actor(p_roles text[] DEFAULT NULL)
RETURNS public.users
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_actor public.users%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'Требуется вход в систему.';
  END IF;

  SELECT * INTO v_actor FROM public.users WHERE id = v_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'Профиль пользователя не найден — операция запрещена.';
  END IF;

  IF v_actor.is_active IS NOT TRUE THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'Учётная запись деактивирована — операция запрещена.';
  END IF;

  IF p_roles IS NOT NULL AND NOT (v_actor.role = ANY (p_roles)) THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'Доступ запрещён: роль «' || v_actor.role
             || '» не допускается для этой операции.';
  END IF;

  RETURN v_actor;
END;
$$;

-- ─────────────────────────────────────────────────────────────
-- 3. require_branch_access(): creator/director — все филиалы,
--    остальные — только назначенные (assigned_branch_ids)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.require_branch_access(
  p_branch_id uuid,
  p_action    text DEFAULT 'Операция'
) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF private.is_creator_or_director() THEN
    RETURN;
  END IF;
  IF p_branch_id IS NULL OR NOT COALESCE(private.branch_allowed(p_branch_id), false) THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'Доступ запрещён: ' || COALESCE(p_action, 'Операция')
             || ' — только для сотрудника соответствующего филиала или Creator/Director.';
  END IF;
END;
$$;

-- ─────────────────────────────────────────────────────────────
-- 4. assert_money_amount(): единая санити суммы
-- ─────────────────────────────────────────────────────────────
-- В PostgreSQL NaN = NaN → TRUE и NaN больше любого числа, поэтому NaN
-- ловим явным сравнением с 'NaN'::float8 (а не `x <> x`).
CREATE OR REPLACE FUNCTION private.assert_money_amount(
  p_value      double precision,
  p_label      text DEFAULT 'Сумма',
  p_allow_zero boolean DEFAULT false
) RETURNS void
LANGUAGE plpgsql IMMUTABLE
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_value IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = COALESCE(p_label, 'Сумма') || ' не указана.';
  END IF;
  IF p_value = 'NaN'::double precision THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = COALESCE(p_label, 'Сумма') || ' не является числом (NaN).';
  END IF;
  IF p_value = 'Infinity'::double precision OR p_value = '-Infinity'::double precision THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = COALESCE(p_label, 'Сумма') || ' не является конечным числом.';
  END IF;
  IF p_allow_zero THEN
    IF p_value < 0 THEN
      RAISE EXCEPTION USING ERRCODE = '22023',
        MESSAGE = COALESCE(p_label, 'Сумма') || ' не может быть отрицательной.';
    END IF;
  ELSIF p_value <= 0 THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = COALESCE(p_label, 'Сумма') || ' должна быть больше нуля.';
  END IF;
  IF p_value > 1e12 THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = COALESCE(p_label, 'Сумма') || ' слишком велика (' || p_value::text
             || '). Максимум: 1 000 000 000 000.';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION private.require_actor(text[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.require_branch_access(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.assert_money_amount(double precision, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.require_actor(text[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.require_branch_access(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.assert_money_amount(double precision, text, boolean) TO authenticated, service_role;

-- ─────────────────────────────────────────────────────────────
-- 5. public.users — INSERT только системой или creator'ом
-- ─────────────────────────────────────────────────────────────
--   before (079:406): WITH CHECK (id = auth.uid() OR private.is_creator())
--   after           : WITH CHECK (private.is_creator())
--   Self-insert не используется: профиль создаёт триггер регистрации
--   (SECURITY DEFINER, RLS не применяется) или service_role. В Dart прямых
--   INSERT в users нет (grep lib/: только select).
DROP POLICY IF EXISTS "users_insert" ON public.users;
CREATE POLICY "users_insert" ON public.users FOR INSERT TO authenticated
  WITH CHECK (private.is_creator());

-- Триггер — вторая линия обороны (работает и для вставок из SECURITY
-- DEFINER-кода, которые RLS не видят).
CREATE OR REPLACE FUNCTION private.users_guard_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  -- Системный контекст без JWT: триггер регистрации (GoTrue), service_role
  -- (edge-функции admin-*), миграции.
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;
  -- Активный creator может создать профиль.
  IF private.is_creator() THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION USING
    ERRCODE = '42501',
    MESSAGE = 'Профиль пользователя создаётся только системой (регистрация или '
           || 'админ-функция). Самостоятельное создание профиля запрещено.';
END;
$$;

DROP TRIGGER IF EXISTS trg_users_guard_insert ON public.users;
CREATE TRIGGER trg_users_guard_insert
  BEFORE INSERT ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION private.users_guard_insert();

-- ─────────────────────────────────────────────────────────────
-- 6. handle_new_user(): без email-хардкода, новые — неактивны
-- ─────────────────────────────────────────────────────────────
-- Тело 009 без ветки farruh@gmail.com и без ON CONFLICT DO UPDATE.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_display_name   text;
  v_requested_role text;
  v_final_role     text := 'accountant';
  v_active         boolean := false;
BEGIN
  v_display_name := COALESCE(
    NULLIF(trim(NEW.raw_user_meta_data->>'display_name'), ''),
    NULLIF(split_part(COALESCE(NEW.email, ''), '@', 1), ''),
    'User'
  );

  v_requested_role := COALESCE(NEW.raw_user_meta_data->>'signup_role', 'accountant');

  -- Bootstrap: только самый первый пользователь системы может стать
  -- creator. Advisory-lock сериализует параллельные регистрации, чтобы два
  -- «первых» пользователя не стали creator'ами одновременно.
  PERFORM pg_advisory_xact_lock(hashtext('ethnocount.bootstrap_creator'));
  IF v_requested_role = 'creator' AND NOT EXISTS (SELECT 1 FROM public.users) THEN
    v_final_role := 'creator';
    v_active := true;
  END IF;

  -- Все остальные: accountant без филиалов и НЕАКТИВЕН — до активации
  -- creator'ом/director'ом. admin-create-user сразу после триггера
  -- выставляет роль, филиалы, права и is_active=true (service_role).
  INSERT INTO public.users (
    id, display_name, email, role, assigned_branch_ids, is_active, created_at
  ) VALUES (
    NEW.id,
    v_display_name,
    COALESCE(NEW.email, ''),
    v_final_role,
    ARRAY[]::text[],
    v_active,
    now()
  )
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$$;

-- Привязка триггера (008/009) — пересоздаём только при отсутствии.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgname = 'on_auth_user_created'
       AND tgrelid = 'auth.users'::regclass
  ) THEN
    CREATE TRIGGER on_auth_user_created
      AFTER INSERT ON auth.users
      FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
  END IF;
END
$$;

-- ─────────────────────────────────────────────────────────────
-- 7. admin_set_user_role / admin_set_user_active: email-защита
--    действует только на действующего creator'а
-- ─────────────────────────────────────────────────────────────
-- Тела 013 1:1, изменено только условие email-защиты (+ v_old_role/v_role).
CREATE OR REPLACE FUNCTION private.admin_set_user_role(
  p_user_id uuid,
  p_role text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
  v_old_role text;
  v_creators_left int;
BEGIN
  IF NOT private.is_creator() THEN RAISE EXCEPTION 'Только Creator может менять роль'; END IF;
  IF p_role NOT IN ('creator', 'director', 'accountant') THEN
    RAISE EXCEPTION 'Неверная роль: %', p_role;
  END IF;

  SELECT email, role INTO v_email, v_old_role FROM public.users WHERE id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Пользователь не найден'; END IF;

  -- 093: защита владельца — только если он сейчас creator.
  IF lower(v_email) = 'farruh@gmail.com' AND v_old_role = 'creator' AND p_role <> 'creator' THEN
    RAISE EXCEPTION 'Роль корневого creator''а (farruh@gmail.com) не может быть понижена';
  END IF;

  IF v_old_role = 'creator' AND p_role <> 'creator' THEN
    SELECT count(*) INTO v_creators_left FROM public.users WHERE role = 'creator' AND is_active AND id <> p_user_id;
    IF v_creators_left = 0 THEN
      RAISE EXCEPTION 'Нельзя понизить последнего активного Creator''а';
    END IF;
  END IF;

  UPDATE public.users SET role = p_role WHERE id = p_user_id;

  INSERT INTO public.audit_logs (action, entity_type, entity_id, performed_by, details)
  VALUES ('user.role_changed', 'user', p_user_id::text, v_uid,
          jsonb_build_object('from', v_old_role, 'to', p_role));

  RETURN jsonb_build_object('success', true);
END
$$;

CREATE OR REPLACE FUNCTION private.admin_set_user_active(
  p_user_id uuid,
  p_active boolean,
  p_reason text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
  v_role text;
  v_creators_left int;
BEGIN
  PERFORM private.assert_can_manage_user(p_user_id);

  SELECT email, role INTO v_email, v_role FROM public.users WHERE id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Пользователь не найден'; END IF;

  -- 093: защита владельца — только если он сейчас creator.
  IF lower(v_email) = 'farruh@gmail.com' AND v_role = 'creator' AND NOT p_active THEN
    RAISE EXCEPTION 'Корневой creator (farruh@gmail.com) не может быть деактивирован';
  END IF;

  IF v_role = 'creator' AND NOT p_active THEN
    SELECT count(*) INTO v_creators_left FROM public.users WHERE role = 'creator' AND is_active AND id <> p_user_id;
    IF v_creators_left = 0 THEN
      RAISE EXCEPTION 'Нельзя деактивировать последнего активного Creator''а';
    END IF;
  END IF;

  UPDATE public.users SET is_active = p_active WHERE id = p_user_id;

  INSERT INTO public.audit_logs (action, entity_type, entity_id, performed_by, details)
  VALUES (CASE WHEN p_active THEN 'user.activated' ELSE 'user.deactivated' END,
          'user', p_user_id::text, v_uid,
          jsonb_build_object('reason', p_reason));

  RETURN jsonb_build_object('success', true);
END
$$;

-- ─────────────────────────────────────────────────────────────
-- 8. user_has_history() + admin_delete_user(): деактивация вместо
--    удаления при наличии истории
-- ─────────────────────────────────────────────────────────────
-- «История» = любая строка в любой таблице, ссылающаяся на пользователя
-- внешним ключом на auth.users/public.users, который НЕ каскадится и НЕ
-- обнуляется (такой FK всё равно не дал бы удалить auth-аккаунт).
-- Список таблиц вычисляется динамически по pg_constraint — новые таблицы
-- с created_by/performed_by подхватываются без правки функции.
CREATE OR REPLACE FUNCTION private.user_has_history(p_user_id uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  r       record;
  v_found boolean;
BEGIN
  IF p_user_id IS NULL THEN
    RETURN false;
  END IF;

  FOR r IN
    SELECT c.conrelid::regclass AS tbl,
           a.attname            AS col
      FROM pg_constraint c
      JOIN pg_attribute  a
        ON a.attrelid = c.conrelid
       AND a.attnum   = c.conkey[1]
     WHERE c.contype = 'f'
       AND c.confrelid IN ('auth.users'::regclass, 'public.users'::regclass)
       AND array_length(c.conkey, 1) = 1
       AND c.confdeltype NOT IN ('c', 'n', 'd')   -- CASCADE / SET NULL / SET DEFAULT не блокируют
       AND c.conrelid <> 'public.users'::regclass
  LOOP
    BEGIN
      EXECUTE format('SELECT EXISTS (SELECT 1 FROM %s WHERE %I = $1)', r.tbl, r.col)
        INTO v_found
        USING p_user_id;
    EXCEPTION WHEN insufficient_privilege THEN
      -- Нет доступа к таблице — консервативно считаем, что история есть.
      v_found := true;
    END;
    IF v_found THEN
      RETURN true;
    END IF;
  END LOOP;

  RETURN false;
END;
$$;

REVOKE ALL ON FUNCTION private.user_has_history(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.user_has_history(uuid) TO authenticated, service_role;

-- Тело 013 + require_actor + сужение email-защиты + ветка «деактивация».
-- Сигнатура прежняя → публичная обёртка 013 и её GRANT сохраняются.
CREATE OR REPLACE FUNCTION private.admin_delete_user(
  p_user_id uuid,
  p_reason text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
  v_role text;
  v_display_name text;
  v_was_active boolean;
  v_creators_left int;
BEGIN
  PERFORM private.require_actor(ARRAY['creator', 'director']);
  PERFORM private.assert_can_manage_user(p_user_id);

  IF p_user_id = v_uid THEN
    RAISE EXCEPTION 'Нельзя удалить самого себя';
  END IF;

  SELECT email, role, display_name, is_active
    INTO v_email, v_role, v_display_name, v_was_active
    FROM public.users WHERE id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Пользователь не найден'; END IF;

  -- 093: защита владельца — только если он сейчас creator.
  IF lower(v_email) = 'farruh@gmail.com' AND v_role = 'creator' THEN
    RAISE EXCEPTION 'Корневой creator (farruh@gmail.com) не может быть удалён';
  END IF;

  IF v_role = 'creator' THEN
    SELECT count(*) INTO v_creators_left
      FROM public.users
     WHERE role = 'creator' AND is_active AND id <> p_user_id;
    IF v_creators_left = 0 THEN
      RAISE EXCEPTION 'Нельзя удалить последнего активного Creator''а';
    END IF;
  END IF;

  -- ── 093: есть история → деактивация, профиль и auth-аккаунт остаются ──
  IF private.user_has_history(p_user_id) THEN
    UPDATE public.users SET is_active = false WHERE id = p_user_id;

    INSERT INTO public.audit_logs (action, entity_type, entity_id, performed_by, details)
    VALUES ('user.deactivated', 'user', p_user_id::text, v_uid,
            jsonb_build_object(
              'reason', p_reason,
              'mode', 'delete_requested_has_history',
              'email', v_email,
              'role', v_role,
              'displayName', v_display_name,
              'wasActive', v_was_active
            ));

    RETURN jsonb_build_object(
      'success', true,
      'mode', 'deactivated',
      'hasHistory', true
    );
  END IF;

  -- ── Истории нет → полное удаление профиля (auth удалит edge-функция) ──
  DELETE FROM public.users WHERE id = p_user_id;

  INSERT INTO public.audit_logs (action, entity_type, entity_id, performed_by, details)
  VALUES ('user.deleted', 'user', p_user_id::text, v_uid,
          jsonb_build_object(
            'email', v_email,
            'role', v_role,
            'displayName', v_display_name,
            'reason', p_reason
          ));

  RETURN jsonb_build_object(
    'success', true,
    'mode', 'deleted',
    'hasHistory', false
  );
END
$$;

REVOKE ALL ON FUNCTION public.admin_delete_user(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_delete_user(uuid, text) TO authenticated, service_role;

COMMIT;
