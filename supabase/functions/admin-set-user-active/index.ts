// Supabase Edge Function: admin-set-user-active
//
// Активация / деактивация сотрудника вместе с блокировкой входа.
//
// Зачем: `admin-delete-user` для пользователя с историей операций ставит
// is_active=false и БАНИТ auth-аккаунт (ban_duration), чтобы погасить
// refresh-токен. RPC admin_set_user_active меняет только public.users —
// без этой функции «Активировать» показывал сотрудника активным, а GoTrue
// по-прежнему отвечал «User is banned», и снять бан из приложения было
// нечем.
//
// Поведение:
//   1. RPC admin_set_user_active от имени вызывающего (права creator /
//      director→accountant, защита корневого и последнего creator'а, аудит
//      'user.activated' / 'user.deactivated' — всё в RPC, миграция 093).
//   2. Бан auth-аккаунта приводится в соответствие (service_role):
//        • active=true  → ban_duration 'none' (снять бан);
//        • active=false → бан на ~100 лет (как в admin-delete-user): живой
//          refresh-токен больше не выдаёт новых сессий.
//      Если auth-записи нет (удалена вручную) — это не ошибка: войти всё
//      равно нельзя, профиль обновлён.
//   3. Если профиль обновлён, а бан изменить не удалось — 500 с понятным
//      текстом «повторите»: повтор идемпотентен.
//
// Статус 404 функция не возвращает: клиент по 404 отличает «функция не
// развёрнута» (ответ шлюза Supabase) от ошибок самой функции.
//
// Вызов из Flutter:
//   supabase.functions.invoke('admin-set-user-active',
//     body: { userId, active, reason? })
// Ответ 200: { success: true, active, message }

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { corsHeaders } from '../_shared/cors.ts';

interface Body {
  userId?: string;
  active?: boolean;
  reason?: string;
}

// ~100 лет: GoTrue не поддерживает «навсегда» (то же, что в admin-delete-user).
const PERMANENT_BAN = '876000h';

const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return json({ error: 'Method not allowed' }, 405);
  }

  try {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) return json({ error: 'Missing Authorization header' }, 401);

    const SUPABASE_URL = Deno.env.get('SUPABASE_URL');
    const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY');
    if (!SUPABASE_URL || !SERVICE_KEY || !ANON_KEY) {
      return json({ error: 'Server misconfigured (missing env)' }, 500);
    }

    // 1. JWT вызывающего
    const userClient = createClient(SUPABASE_URL, ANON_KEY, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userData, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userData?.user) return json({ error: 'Unauthorized' }, 401);
    const callerId = userData.user.id;

    // 2. Тело запроса
    let body: Body;
    try {
      body = (await req.json()) as Body;
    } catch {
      return json({ error: 'Некорректное тело запроса' }, 400);
    }
    const targetId = String(body?.userId ?? '').trim();
    const active = body?.active;
    const reason = String(body?.reason ?? '').trim() || null;
    if (!targetId) return json({ error: 'userId is required' }, 400);
    if (!UUID_RE.test(targetId)) return json({ error: 'Некорректный userId' }, 400);
    if (typeof active !== 'boolean') {
      return json({ error: 'active должен быть true или false' }, 400);
    }
    if (targetId === callerId && !active) {
      return json({ error: 'Нельзя заблокировать самого себя' }, 400);
    }

    // 3. RPC — права, защита creator'ов, аудит. Без её успеха бан не трогаем.
    const { error: rpcErr } = await userClient.rpc('admin_set_user_active', {
      p_user_id: targetId,
      p_active: active,
      p_reason: reason,
    });
    if (rpcErr) {
      return json({ error: rpcErr.message }, 400);
    }

    // 4. Бан auth-аккаунта ↔ is_active.
    const admin = createClient(SUPABASE_URL, SERVICE_KEY, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const { error: banErr } = await admin.auth.admin.updateUserById(targetId, {
      ban_duration: active ? 'none' : PERMANENT_BAN,
    });
    if (banErr) {
      const msg = (banErr.message || '').toLowerCase();
      if (msg.includes('not found')) {
        return json({
          success: true,
          active,
          message: 'Профиль обновлён; учётной записи входа нет',
        });
      }
      return json({
        error: active
          ? 'Профиль активирован, но снять блокировку входа не удалось: ' +
            `${banErr.message}. Повторите активацию.`
          : 'Профиль деактивирован, но заблокировать вход не удалось: ' +
            `${banErr.message}. Повторите блокировку.`,
      }, 500);
    }

    return json({
      success: true,
      active,
      message: active ? 'Сотрудник активирован' : 'Сотрудник заблокирован',
    });
  } catch (e) {
    return json({ error: `Unexpected: ${(e as Error).message}` }, 500);
  }
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}
