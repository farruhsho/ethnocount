import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, FunctionException, PostgrestException;

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/errors/failures.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';

/// Вид ошибки — для выбора текста и подсказки «что делать».
enum HumanErrorKind {
  /// Нет связи / сервер недоступен из сети.
  network,

  /// Сервер не ответил вовремя — операция могла пройти.
  timeout,

  /// Сессия истекла / не авторизован.
  auth,

  /// Недостаточно прав.
  permission,

  /// Такая запись / операция уже есть.
  duplicate,

  /// Недостаточно средств.
  insufficientFunds,

  /// Данные не прошли проверку.
  validation,

  /// Сервер не обновлён / функция недоступна.
  serverOutdated,

  /// Сервер временно недоступен (5xx).
  serverUnavailable,

  /// Бизнес-ошибка сервера с понятным текстом.
  server,

  unknown,
}

/// Ошибка, переведённая на человеческий язык.
class HumanError {
  const HumanError({
    required this.message,
    required this.kind,
    this.details,
  });

  /// Текст для пользователя (без имён функций, миграций, исключений).
  final String message;
  final HumanErrorKind kind;

  /// Технические подробности для «Подробнее» (копируются в поддержку).
  final String? details;

  bool get isNetwork => kind == HumanErrorKind.network || kind == HumanErrorKind.timeout;

  /// Операция могла выполниться на сервере (ответ потерян).
  bool get mayHaveSucceeded => kind == HumanErrorKind.timeout;

  @override
  String toString() => message;
}

/// Короткий человеческий текст ошибки.
String humanizeError(Object? error) => describeError(error).message;

/// Разбор ошибки: человеческий текст + вид + технические подробности.
///
/// Понимает `PostgrestException` (коды PG и PostgREST), `AuthException`,
/// `FunctionException`, сетевые ошибки (`ClientException`, `SocketException`,
/// `TimeoutException`, web-«Failed to fetch»), `Failure` из `core/errors`
/// и строки. Технические тексты («RPC … не найдена», «миграция 049»,
/// `ClientException: Failed host lookup`) пользователю не показываются.
HumanError describeError(Object? error) {
  if (error == null) {
    return const HumanError(message: _generic, kind: HumanErrorKind.unknown);
  }
  if (error is HumanError) return error;
  final details = _details(error);

  if (error is TimeoutException) return _timeout(details);

  if (error is PostgrestException) {
    return _fromPostgrest(error.code, error.message, details);
  }

  if (error is AuthException) {
    final net = _networkFromText(error.message, details);
    if (net != null) return net;
    return _fromAuth(error, details);
  }

  if (error is FunctionException) {
    final status = error.status;
    final text = '${error.details ?? ''} ${error.reasonPhrase ?? ''}';
    if (status == 401) return _session(details);
    if (status == 403) return _permission(details);
    if (status == 404) return _outdated(details);
    if (status == 409) return _duplicate(details);
    if (status == 429) return _rateLimit(details);
    if (status >= 500) return _unavailable(details);
    return _fromText(text, details) ??
        HumanError(message: _generic, kind: HumanErrorKind.unknown, details: details);
  }

  if (error is Failure) return _fromFailure(error, details);

  if (error is http.ClientException) {
    return _networkFromText(error.message, details) ?? _network(details);
  }

  if (error is FormatException) {
    return HumanError(
      message: 'Сервер вернул данные в неожиданном формате. Обновите страницу и повторите.',
      kind: HumanErrorKind.unknown,
      details: details,
    );
  }

  final text = error is String ? error : error.toString();
  return _fromText(text, details) ??
      HumanError(message: _generic, kind: HumanErrorKind.unknown, details: details);
}

const String _generic =
    'Не удалось выполнить действие. Повторите попытку; если ошибка повторится — '
    'сообщите администратору (кнопка «Подробнее»).';

String _details(Object error) {
  if (error is PostgrestException) {
    final parts = <String>[
      if (error.code != null) 'code: ${error.code}',
      'message: ${error.message}',
      if (error.details != null && '${error.details}'.isNotEmpty) 'details: ${error.details}',
      if (error.hint != null && error.hint!.isNotEmpty) 'hint: ${error.hint}',
    ];
    return 'PostgrestException(${parts.join('; ')})';
  }
  if (error is Failure) {
    return '${error.runtimeType}(${error.code == null ? '' : 'code: ${error.code}; '}${error.message})';
  }
  return error.toString();
}

HumanError _network(String? details) => HumanError(
      message: 'Нет связи с сервером. Проверьте интернет или подключитесь к другой '
          'сети (Wi-Fi / мобильная) и повторите.',
      kind: HumanErrorKind.network,
      details: details,
    );

HumanError _timeout(String? details) => HumanError(
      message: 'Сервер не ответил вовремя. Операция могла пройти — проверьте журнал, '
          'прежде чем повторять.',
      kind: HumanErrorKind.timeout,
      details: details,
    );

HumanError _tls(String? details) => HumanError(
      message: 'Не удалось установить защищённое соединение с сервером. Проверьте дату '
          'и время на устройстве и попробуйте другую сеть.',
      kind: HumanErrorKind.network,
      details: details,
    );

HumanError _session(String? details) => HumanError(
      message: 'Сессия истекла. Войдите в приложение заново.',
      kind: HumanErrorKind.auth,
      details: details,
    );

HumanError _permission(String? details) => HumanError(
      message: 'Недостаточно прав для этой операции. Обратитесь к директору или администратору.',
      kind: HumanErrorKind.permission,
      details: details,
    );

HumanError _duplicate(String? details) => HumanError(
      message: 'Такая запись уже есть — возможно, операция уже проведена. Проверьте журнал.',
      kind: HumanErrorKind.duplicate,
      details: details,
    );

HumanError _funds(String? details) => HumanError(
      message: 'Недостаточно средств на счёте.',
      kind: HumanErrorKind.insufficientFunds,
      details: details,
    );

HumanError _outdated(String? details) => HumanError(
      message: 'Эта функция сейчас недоступна: сервер ещё не обновлён. Сообщите администратору.',
      kind: HumanErrorKind.serverOutdated,
      details: details,
    );

HumanError _unavailable(String? details) => HumanError(
      message: 'Сервер временно недоступен. Повторите через минуту.',
      kind: HumanErrorKind.serverUnavailable,
      details: details,
    );

HumanError _rateLimit(String? details) => HumanError(
      message: 'Слишком много попыток. Подождите немного и повторите.',
      kind: HumanErrorKind.validation,
      details: details,
    );

HumanError _validation(String message, String? details) => HumanError(
      message: message,
      kind: HumanErrorKind.validation,
      details: details,
    );

final RegExp _cyrillic = RegExp('[А-Яа-яЁё]');
final RegExp _jargon = RegExp(
  r'миграц|примените|rpc|pgrst|sqlstate|postgrest|supabase|function|функци[яи] .*не найден|'
  r'relation|column|schema|constraint|violates|null value|exception|stack|'
  r'select |insert |update |delete |public\.|\b\d{3}_\w+\.sql|clientexception|socketexception|'
  r'xmlhttprequest|errno|uuid|jwt|0x[0-9a-f]+',
  caseSensitive: false,
);

/// Понятный текст из сообщения сервера, если он уже по-русски и без жаргона.
String? _cleanServerText(String message) {
  var m = message.trim();
  m = m.replaceFirst(RegExp(r'^(error|ошибка)\s*:\s*', caseSensitive: false), '');
  m = m.replaceFirst(RegExp(r'^exception\s*:\s*', caseSensitive: false), '');
  if (m.isEmpty || m.length > 300) return null;
  if (!_cyrillic.hasMatch(m) || _jargon.hasMatch(m)) return null;
  return m[0].toUpperCase() + m.substring(1);
}

HumanError? _networkFromText(String text, String? details) {
  final t = text.toLowerCase();
  if (t.contains('timeoutexception') || t.contains('timed out') || t.contains('timeout')) {
    return _timeout(details);
  }
  if (t.contains('handshake') ||
      t.contains('certificate') ||
      t.contains('tlsexception') ||
      t.contains('cert_')) {
    return _tls(details);
  }
  if (t.contains('failed host lookup') ||
      t.contains('socketexception') ||
      t.contains('connection refused') ||
      t.contains('connection reset') ||
      t.contains('connection closed') ||
      t.contains('connection terminated') ||
      t.contains('network is unreachable') ||
      t.contains('no address associated') ||
      t.contains('failed to fetch') ||
      t.contains('xmlhttprequest error') ||
      t.contains('clientexception') ||
      t.contains('networkerror') ||
      t.contains('no internet') ||
      t.contains('offline')) {
    return _network(details);
  }
  return null;
}

HumanError _fromPostgrest(String? code, String message, String details) {
  final c = (code ?? '').toUpperCase();
  final m = message.toLowerCase();

  final net = _networkFromText(message, details);
  if (net != null && c.isEmpty) return net;

  if (m.contains('insufficient') || m.contains('недостаточно средств')) return _funds(details);
  if (c == 'PGRST301' || c == 'PGRST302' || c == '401' || m.contains('jwt expired')) {
    return _session(details);
  }
  if (c == '42501' || c == '403' || m.contains('row-level security') || m.contains('permission denied')) {
    return _permission(details);
  }
  if (c == '23505' || m.contains('duplicate key') || m.contains('idempotency')) {
    return _duplicate(details);
  }
  if (c == '23503') {
    return _validation('Связанная запись не найдена или уже используется. Обновите данные и повторите.', details);
  }
  if (c == '23514' || c == '23502' || c == '22P02' || c == '22023') {
    final clean = _cleanServerText(message);
    return _validation(clean ?? 'Сервер не принял данные: проверьте суммы и обязательные поля.', details);
  }
  if (c == '22003') return _validation('Слишком большое число.', details);
  if (c == '40001' || c == '40P01' || c == '55P03') {
    return HumanError(
      message: 'Операция пересеклась с другой. Повторите через пару секунд.',
      kind: HumanErrorKind.server,
      details: details,
    );
  }
  if (c == 'PGRST202' || c == 'PGRST200' || c == 'PGRST204' || c == '42883' || c == '42P01' || c == '42703' || c == '404') {
    return _outdated(details);
  }
  if (c == '57014') return _timeout(details);
  if (c.startsWith('5') && c.length == 3) return _unavailable(details);
  if (c == '429') return _rateLimit(details);

  final clean = _cleanServerText(message);
  if (clean != null) {
    return HumanError(message: clean, kind: HumanErrorKind.server, details: details);
  }
  return _fromText(message, details) ??
      HumanError(
        message: 'Сервер отклонил операцию. Проверьте данные и повторите; если ошибка '
            'повторится — сообщите администратору.',
        kind: HumanErrorKind.server,
        details: details,
      );
}

HumanError _fromAuth(AuthException e, String details) {
  final code = (e.code ?? '').toLowerCase();
  final m = e.message.toLowerCase();
  final status = e.statusCode;
  if (code == 'invalid_credentials' || m.contains('invalid login credentials')) {
    return _validation('Неверный email или пароль.', details);
  }
  if (code == 'email_not_confirmed' || m.contains('email not confirmed')) {
    return _validation('Email не подтверждён. Проверьте почту.', details);
  }
  if (code == 'user_already_exists' || code == 'email_exists' || m.contains('already registered')) {
    return _duplicate(details).copyWithMessage('Этот email уже зарегистрирован.');
  }
  if (code == 'weak_password' || m.contains('password should be')) {
    return _validation('Пароль слишком простой: используйте не меньше 8 символов, буквы и цифры.', details);
  }
  if (code == 'over_request_rate_limit' || code == 'over_email_send_rate_limit' || status == '429') {
    return _rateLimit(details);
  }
  if (code == 'user_banned') {
    return _permission(details).copyWithMessage('Учётная запись заблокирована. Обратитесь к администратору.');
  }
  if (code == 'session_not_found' || code == 'refresh_token_not_found' || status == '401') {
    return _session(details);
  }
  if (status != null && status.startsWith('5')) return _unavailable(details);
  final clean = _cleanServerText(e.message);
  return HumanError(
    message: clean ?? 'Не удалось войти. Проверьте данные и повторите.',
    kind: HumanErrorKind.auth,
    details: details,
  );
}

HumanError _fromFailure(Failure f, String details) {
  if (f is NetworkFailure || f is OfflineFailure) {
    return _networkFromText(f.message, details) ?? _network(details);
  }
  if (f is InsufficientFundsFailure) return _funds(details);
  if (f is PermissionFailure) return _permission(details);
  if (f is DuplicateTransferFailure) return _duplicate(details);
  if (f is TransferAlreadyConfirmedFailure) {
    return _duplicate(details).copyWithMessage('Перевод уже подтверждён — повторно провести нельзя.');
  }
  if (f is ServerFailure && f.code != null) {
    return _fromPostgrest(f.code, f.message, details);
  }
  final clean = _cleanServerText(f.message);
  if (clean != null) {
    final kind = f is ValidationFailure
        ? HumanErrorKind.validation
        : f is AuthFailure
            ? HumanErrorKind.auth
            : HumanErrorKind.server;
    return HumanError(message: clean, kind: kind, details: details);
  }
  return _fromText(f.message, details) ??
      HumanError(message: _generic, kind: HumanErrorKind.unknown, details: details);
}

HumanError? _fromText(String text, String? details) {
  final net = _networkFromText(text, details);
  if (net != null) return net;
  final t = text.toLowerCase();
  if (t.contains('insufficient') || t.contains('недостаточно средств')) return _funds(details);
  if (t.contains('jwt expired') || t.contains('invalid jwt') || t.contains('not authenticated')) {
    return _session(details);
  }
  if (t.contains('permission denied') || t.contains('row-level security') || t.contains('forbidden')) {
    return _permission(details);
  }
  if (t.contains('duplicate key') || t.contains('already exists')) return _duplicate(details);
  if (t.contains('could not find the function') ||
      t.contains('pgrst202') ||
      t.contains('миграц') ||
      t.contains('does not exist')) {
    return _outdated(details);
  }
  if (RegExp(r'\b(502|503|504)\b').hasMatch(t) || t.contains('bad gateway') || t.contains('service unavailable')) {
    return _unavailable(details);
  }
  final clean = _cleanServerText(text);
  if (clean != null) {
    return HumanError(message: clean, kind: HumanErrorKind.server, details: details);
  }
  return null;
}

extension on HumanError {
  HumanError copyWithMessage(String message) =>
      HumanError(message: message, kind: kind, details: details);
}

/// Плашка ошибки над панелью действий формы.
///
/// Показывает человеческий текст ([describeError]); «Подробнее» раскрывает
/// техническую строку с кнопкой «Скопировать» (для поддержки). Для сетевых
/// ошибок добавляет «Введённые данные не потеряны». [error] = `null` —
/// ничего не рисует.
class FormErrorBanner extends StatefulWidget {
  const FormErrorBanner({
    super.key,
    required this.error,
    this.onRetry,
    this.onDismiss,
    this.title,
  });

  /// Исключение, `Failure`, строка или [HumanError].
  final Object? error;
  final VoidCallback? onRetry;
  final VoidCallback? onDismiss;

  /// Заголовок над текстом (например, «Перевод не проведён»).
  final String? title;

  @override
  State<FormErrorBanner> createState() => _FormErrorBannerState();
}

class _FormErrorBannerState extends State<FormErrorBanner> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant FormErrorBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.error, widget.error)) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    if (error == null) return const SizedBox.shrink();
    final he = describeError(error);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = he.isNetwork ? FormKitStyle.warning(context) : cs.error;
    final details = he.details;
    final canExpand = details != null && details.isNotEmpty && details != he.message;

    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
        decoration: BoxDecoration(
          color: he.isNetwork ? FormKitStyle.warningContainer(context) : FormKitStyle.errorContainer(context),
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          border: Border.all(color: accent.withValues(alpha: 0.6)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    he.isNetwork ? AppIcons.cloud_off : AppIcons.error_outline,
                    size: AppSpacing.iconMd,
                    color: accent,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.title != null)
                        Text(widget.title!, style: theme.textTheme.titleSmall?.copyWith(color: cs.onSurface)),
                      Text(he.message, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurface)),
                      if (he.isNetwork && !he.mayHaveSucceeded)
                        Text(
                          'Введённые данные не потеряны — можно повторить.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: FormKitStyle.secondaryText(context),
                          ),
                        ),
                    ],
                  ),
                ),
                if (widget.onDismiss != null)
                  IconButton(
                    tooltip: 'Скрыть',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(AppIcons.close, size: AppSpacing.iconSm),
                    onPressed: widget.onDismiss,
                  ),
              ],
            ),
            if (canExpand || widget.onRetry != null)
              Wrap(
                spacing: AppSpacing.xs,
                children: [
                  if (widget.onRetry != null)
                    TextButton.icon(
                      onPressed: widget.onRetry,
                      icon: const Icon(AppIcons.refresh, size: AppSpacing.iconSm),
                      label: const Text('Повторить'),
                    ),
                  if (canExpand)
                    TextButton.icon(
                      onPressed: () => setState(() => _expanded = !_expanded),
                      icon: Icon(
                        _expanded ? AppIcons.expand_less : AppIcons.expand_more,
                        size: AppSpacing.iconSm,
                      ),
                      label: Text(_expanded ? 'Скрыть подробности' : 'Подробнее'),
                    ),
                ],
              ),
            if (_expanded && canExpand)
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.sm, bottom: AppSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: SelectableText(
                        details,
                        style: FormKitStyle.amount(
                          context,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          color: FormKitStyle.secondaryText(context),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Скопировать',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(AppIcons.copy, size: AppSpacing.iconSm),
                      onPressed: () => Clipboard.setData(ClipboardData(text: details)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
