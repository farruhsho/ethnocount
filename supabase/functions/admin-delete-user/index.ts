// Supabase Edge Function: admin-delete-user
//
// «Удаление» пользователя от имени вошедшего creator'а или director'а.
//   - Creator: любой пользователь, кроме действующего корневого creator'а
//     и последнего активного creator'а.
//   - Director: только бухгалтеры.
//
// Поведение (миграция 093, P0-5):
//   1. RPC admin_delete_user (обязательная, от имени вызывающего — RPC сама
//      проверяет права, пишет аудит и решает режим):
//        • у пользователя есть финансовая/аудиторская история →
//          профиль НЕ удаляется, ставится is_active=false,
//          ответ { mode: 'deactivated' };
//        • истории нет → профиль удаляется, ответ { mode: 'deleted' }.
//   2. mode 'deactivated' → auth-аккаунт БАНИТСЯ (ban_duration), чтобы
//      нельзя было обновить сессию. Удалить его всё равно нельзя: FK
//      created_by/performed_by → auth.users. Бан обратим: «Активировать»
//      в админке идёт через Edge Function `admin-set-user-active`, которая
//      вместе с is_active=true снимает бан (ban_duration 'none').
//   3. mode 'deleted' → auth-аккаунт удаляется. Если удаление не прошло
//      (неожиданный FK) — аккаунт банится, профиль уже удалён; «призрак» не
//      опасен: вставить себе профиль нельзя (093: users_insert +
//      trg_users_guard_insert), денежные RPC требуют профиль (require_actor).
//   4. Пользователь без профиля («призрак» от старой версии этой функции):
//      только creator может его забанить — ответ { mode: 'banned' }.
//
// Раньше: RPC вызывалась «best-effort» (ошибка игнорировалась), затем
// auth.admin.deleteUser падал на FK у пользователя с историей, а профиль
// уже был удалён → призрак с живым refresh-токеном (logic.md C3).
//
// Вызов из Flutter:
//   supabase.functions.invoke('admin-delete-user', body: { userId, reason? })
// Ответ 200: { success: true, mode: 'deleted' | 'deactivated' | 'banned', message }

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { corsHeaders } from '../_shared/cors.ts';

interface DeleteUserBody {
  userId?: string;
  reason?: string;
}

interface DeleteRpcResult {
  success?: boolean;
  mode?: 'deleted' | 'deactivated';
  hasHistory?: boolean;
}

// ~100 лет: GoTrue не поддерживает «навсегда», это стандартный приём.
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

    // 1. Проверка JWT вызывающего
    const userClient = createClient(SUPABASE_URL, ANON_KEY, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userData, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userData?.user) return json({ error: 'Unauthorized' }, 401);
    const callerId = userData.user.id;

    const admin = createClient(SUPABASE_URL, SERVICE_KEY, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    // 2. Роль вызывающего (дублирует проверку RPC — для понятных ответов)
    const { data: callerRow, error: callerErr } = await admin
      .from('users')
      .select('role, is_active')
      .eq('id', callerId)
      .maybeSingle();
    if (callerErr || !callerRow) {
      return json({ error: 'Профиль вызывающего не найден' }, 403);
    }
    const callerRole = callerRow.role as string;
    if (
      callerRow.is_active !== true ||
      (callerRole !== 'creator' && callerRole !== 'director')
    ) {
      return json({ error: 'Доступ запрещён — только Creator или Director' }, 403);
    }

    // 3. Тело запроса
    let body: DeleteUserBody;
    try {
      body = (await req.json()) as DeleteUserBody;
    } catch {
      return json({ error: 'Некорректное тело запроса' }, 400);
    }
    const targetId = String(body?.userId ?? '').trim();
    const reason = String(body?.reason ?? '').trim() || null;
    if (!targetId) return json({ error: 'userId is required' }, 400);
    if (!UUID_RE.test(targetId)) return json({ error: 'Некорректный userId' }, 400);
    if (targetId === callerId) {
      return json({ error: 'Нельзя удалить самого себя' }, 400);
    }

    // 4. Целевой профиль
    const { data: targetRow, error: targetErr } = await admin
      .from('users')
      .select('role, email, is_active')
      .eq('id', targetId)
      .maybeSingle();
    if (targetErr) {
      return json({ error: friendly(targetErr.message) }, 500);
    }

    // 4a. Профиля нет — возможно «призрак» (auth-аккаунт без профиля).
    if (!targetRow) {
      if (callerRole !== 'creator') {
        return json({ error: 'Пользователь не найден' }, 404);
      }
      const { data: authUser, error: authLookupErr } =
        await admin.auth.admin.getUserById(targetId);
      if (authLookupErr || !authUser?.user) {
        return json({ error: 'Пользователь не найден' }, 404);
      }
      const banErr = await ban(admin, targetId);
      if (banErr) {
        return json({ error: `Не удалось заблокировать аккаунт: ${friendly(banErr)}` }, 500);
      }
      await writeAudit(admin, callerId, targetId, 'user.banned', {
        mode: 'ghost_banned',
        email: authUser.user.email ?? null,
        reason,
      });
      return json({
        success: true,
        mode: 'banned',
        message: 'Аккаунт без профиля заблокирован',
      });
    }

    if (callerRole === 'director' && targetRow.role !== 'accountant') {
      return json({ error: 'Director может удалять только бухгалтеров' }, 403);
    }
    if (targetRow.role === 'creator') {
      const { count } = await admin
        .from('users')
        .select('id', { count: 'exact', head: true })
        .eq('role', 'creator')
        .eq('is_active', true)
        .neq('id', targetId);
      if ((count ?? 0) === 0) {
        return json({ error: 'Нельзя удалить последнего активного Creator-а' }, 400);
      }
    }

    // 5. RPC — обязательна: права, аудит, решение «удалить / деактивировать».
    const { data: rpcData, error: rpcErr } = await userClient.rpc(
      'admin_delete_user',
      { p_user_id: targetId, p_reason: reason },
    );
    if (rpcErr) {
      return json({ error: friendly(rpcErr.message) }, 400);
    }
    const result = (rpcData ?? {}) as DeleteRpcResult;

    // 6a. Есть история → профиль деактивирован, auth-аккаунт банится.
    if (result.mode === 'deactivated') {
      const banErr = await ban(admin, targetId);
      if (banErr) {
        // Профиль уже неактивен (денежные RPC и RLS его не пустят), но
        // refresh-токен жив — просим повторить, чтобы добить бан.
        return json({
          error:
            'Пользователь деактивирован, но заблокировать вход не удалось: ' +
            `${friendly(banErr)}. Повторите удаление.`,
        }, 500);
      }
      return json({
        success: true,
        mode: 'deactivated',
        message:
          'У пользователя есть история операций — он деактивирован и заблокирован, ' +
          'записи сохранены',
      });
    }

    // 6b. Истории нет → удаляем auth-аккаунт (профиль удалён RPC).
    const { error: authErr } = await admin.auth.admin.deleteUser(targetId);
    if (authErr) {
      const msg = authErr.message.toLowerCase();
      if (msg.includes('not found')) {
        return json({ success: true, mode: 'deleted', message: 'Пользователь удалён' });
      }
      const banErr = await ban(admin, targetId);
      if (banErr) {
        return json({
          error:
            `Профиль удалён, но auth-аккаунт не удалён (${friendly(authErr.message)}) ` +
            `и не заблокирован (${friendly(banErr)}). Обратитесь к администратору.`,
        }, 500);
      }
      await writeAudit(admin, callerId, targetId, 'user.banned', {
        mode: 'delete_failed_banned',
        authError: authErr.message,
        reason,
      });
      return json({
        success: true,
        mode: 'banned',
        message: 'Профиль удалён, аккаунт заблокирован (удалить auth-запись не удалось)',
      });
    }

    return json({ success: true, mode: 'deleted', message: 'Пользователь удалён' });
  } catch (e) {
    return json({ error: `Unexpected: ${(e as Error).message}` }, 500);
  }
});

// deno-lint-ignore no-explicit-any
type AdminClient = any;

async function ban(admin: AdminClient, userId: string): Promise<string | null> {
  const { error } = await admin.auth.admin.updateUserById(userId, {
    ban_duration: PERMANENT_BAN,
  });
  return error ? (error.message as string) : null;
}

async function writeAudit(
  admin: AdminClient,
  performedBy: string,
  targetId: string,
  action: string,
  details: Record<string, unknown>,
): Promise<void> {
  // service_role: запись в audit_logs разрешена (098 закрывает её только
  // для anon/authenticated). Ошибка аудита не должна отменять бан.
  const { error } = await admin.from('audit_logs').insert({
    action,
    entity_type: 'user',
    entity_id: targetId,
    performed_by: performedBy,
    details,
  });
  if (error) console.warn('audit insert failed:', error.message);
}

function friendly(raw: string): string {
  const s = (raw || '').toLowerCase();
  if (s.includes('not found')) return 'Пользователь уже удалён';
  if (s.includes('forbidden') || s.includes('unauthorized')) {
    return 'Недостаточно прав для удаления (проверьте service_role)';
  }
  return raw;
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}
