-- ============================================================
-- 099: Закрыть RPC для anon (P0-7)
-- ============================================================
-- ПРОБЛЕМА (logic.md L5)
--   В PostgreSQL новая функция по умолчанию получает EXECUTE для PUBLIC, а
--   Supabase дополнительно выдаёт anon/authenticated EXECUTE на всё в схеме
--   public (default privileges). Отдельные миграции (010, 013, 014, 022 …)
--   отзывали права точечно, но многие функции после 010 (034-092) создавались
--   без REVOKE. Итог: anon-ключ (лежит в каждом клиенте, web-бандле) может
--   вызвать /rest/v1/rpc/<любая функция>. Большинство денежных RPC внутри
--   проверяют auth.uid(), но отсутствие проверки в одной функции = анонимный
--   доступ (класс ошибок, уже найденных в аудите: PII-оракулы, C1).
--
-- РЕШЕНИЕ
--   1. Для КАЖДОЙ функции/процедуры схемы public (кроме членов расширений):
--      REVOKE EXECUTE … FROM PUBLIC, anon; GRANT EXECUTE … TO authenticated,
--      service_role. Поведение для вошедших пользователей не меняется
--      (у них и так был EXECUTE через PUBLIC/прямой грант).
--   2. Белый список anon: Dart (lib/) ДО входа не вызывает ни одного RPC
--      (grep `.rpc(` в auth_remote_ds / login / register / forgot —
--      пусто; вход, регистрация и сброс пароля идут через GoTrue
--      /auth/v1/*, а не PostgREST). Поэтому anon получает EXECUTE только
--      на НОВУЮ функцию public.is_system_initialized() — замену
--      auth_remote_ds.dart:81 (`from('users').select('id').limit(1)` под
--      anon всегда возвращает [] из-за RLS users_select TO authenticated →
--      экран входа всегда показывает «система не инициализирована»).
--      Переключение Dart на rpc('is_system_initialized') — задача
--      Dart-агента; до этого поведение приложения не меняется.
--   3. Default privileges: будущие функции не получают EXECUTE для
--      PUBLIC/anon автоматически, authenticated/service_role — получают:
--        ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
--        ALTER DEFAULT PRIVILEGES IN SCHEMA public
--          REVOKE EXECUTE ON FUNCTIONS FROM anon;
--        ALTER DEFAULT PRIVILEGES IN SCHEMA public, private
--          GRANT EXECUTE ON FUNCTIONS TO authenticated, service_role;
--      Применяется к роли, выполняющей миграцию (postgres), и — если
--      хватает прав — к supabase_admin (Studio/CLI иногда создают объекты
--      от него). Ошибка прав для supabase_admin не фатальна (WARNING).
--   ПОБОЧНЫЙ ЭФФЕКТ глобального REVOKE FROM PUBLIC (иначе его не сделать —
--   встроенный PUBLIC-EXECUTE снимается только глобальным default privilege):
--   функции, которые роль postgres создаст ПОСЛЕ этой миграции в ЛЮБОЙ
--   схеме (в т.ч. объекты расширения, включённого миграцией через
--   CREATE EXTENSION, или хелперы для RLS в private), не получат EXECUTE для
--   PUBLIC. Для public/private это компенсируют GRANT ниже; для других
--   схем (extensions, tests) нужен явный GRANT EXECUTE … TO authenticated.
--   Схема private НЕ трогается массово: её функции вызываются из RLS-
--   политик (EXECUTE проверяется при выполнении политики, в т.ч. для anon в
--   политиках без TO-клаузы — 012, 021, 023), PostgREST её не публикует,
--   USAGE на схему клиентским ролям не выдавался.
--
-- PRE-APPLY ЧЕКЛИСТ
--   1. Применять ПОСЛЕДНЕЙ из пакета 093-099 (чтобы цикл покрыл и функции
--      этих миграций).
--   2. Какие функции сейчас доступны anon (logic.md §9.1):
--        select p.oid::regprocedure
--          from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--         where n.nspname = 'public'
--           and has_function_privilege('anon', p.oid, 'EXECUTE');
--      После применения — только public.is_system_initialized().
--   3. Убедиться, что ни одна edge-функция не вызывает RPC с anon-ключом без
--      пользовательского JWT (supabase/functions/*: все RPC идут через
--      userClient с Authorization пользователя или через service_role).
--
-- КАК ОТКАТИТЬ
--   DO $$ DECLARE r record; BEGIN
--     FOR r IN SELECT p.oid::regprocedure AS sig FROM pg_proc p
--               JOIN pg_namespace n ON n.oid = p.pronamespace
--              WHERE n.nspname = 'public' LOOP
--       EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon', r.sig);
--     END LOOP; END $$;
--   ALTER DEFAULT PRIVILEGES GRANT EXECUTE ON FUNCTIONS TO PUBLIC;
--   ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon;
--   DROP FUNCTION IF EXISTS public.is_system_initialized();
--   НЕ рекомендуется.
-- Идемпотентно: цикл REVOKE/GRANT повторяем, CREATE OR REPLACE.
-- ============================================================

BEGIN;

-- ─── 1. Анонимная проверка «система инициализирована?» ──────
-- Возвращает только факт наличия хотя бы одного профиля — без PII.
CREATE OR REPLACE FUNCTION public.is_system_initialized()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (SELECT 1 FROM public.users);
$$;

COMMENT ON FUNCTION public.is_system_initialized() IS
  'Есть ли в системе хотя бы один пользователь. Единственный RPC, доступный anon (экран входа/первичной настройки).';

-- ─── 2. Массовый REVOKE для anon/PUBLIC в схеме public ─────
DO $$
DECLARE
  r     record;
  v_sig text;
  v_n   int := 0;
BEGIN
  FOR r IN
    SELECT p.oid, n.nspname, p.proname
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.prokind IN ('f', 'p')
       AND NOT EXISTS (
         SELECT 1 FROM pg_depend d
          WHERE d.classid = 'pg_proc'::regclass
            AND d.objid = p.oid
            AND d.deptype = 'e'
       )
  LOOP
    v_sig := format('%I.%I(%s)', r.nspname, r.proname,
                    pg_get_function_identity_arguments(r.oid));
    BEGIN
      EXECUTE format('REVOKE EXECUTE ON ROUTINE %s FROM PUBLIC, anon', v_sig);
      EXECUTE format('GRANT EXECUTE ON ROUTINE %s TO authenticated, service_role', v_sig);
      v_n := v_n + 1;
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE WARNING '099: нет прав на изменение привилегий %, пропущено', v_sig;
    END;
  END LOOP;
  RAISE NOTICE '099: EXECUTE для anon/PUBLIC отозван у % функций схемы public', v_n;
END
$$;

-- ─── 3. Белый список anon ───────────────────────────────────
GRANT EXECUTE ON FUNCTION public.is_system_initialized() TO anon, authenticated, service_role;

-- ─── 4. Default privileges для будущих функций ──────────────
-- Глобальный отзыв у PUBLIC (пер-схемный REVOKE от PUBLIC не работает:
-- пер-схемные default privileges только добавляют права к глобальным).
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
-- Отмена supabase-гранта anon на схему public.
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon;
-- Вошедшим и сервису — как раньше.
ALTER DEFAULT PRIVILEGES IN SCHEMA public  GRANT EXECUTE ON FUNCTIONS TO authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA private GRANT EXECUTE ON FUNCTIONS TO authenticated, service_role;

-- То же для supabase_admin, если текущая роль вправе (на hosted обычно нет).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'supabase_admin') THEN
    BEGIN
      EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC';
      EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon';
      EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO authenticated, service_role';
    EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
      RAISE WARNING '099: default privileges для supabase_admin не изменены (нет прав) — проверьте функции, созданные через Studio, вручную';
    END;
  END IF;
END
$$;

COMMIT;
