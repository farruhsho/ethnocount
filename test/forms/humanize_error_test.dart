import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException, PostgrestException;

import 'package:ethnocount/core/errors/failures.dart';
import 'package:ethnocount/presentation/common/forms/form_error.dart';

final _technical = RegExp(
  r'rpc|pgrst|миграц|exception|sqlstate|function|clientexception|socket',
  caseSensitive: false,
);

void main() {
  group('Сетевые ошибки — понятным языком (пользователи в РФ)', () {
    test('Failed host lookup', () {
      final e = describeError(http.ClientException(
        "Failed host lookup: 'xyz.supabase.co' (OS Error: No address associated with hostname, errno = 7)",
      ));
      expect(e.kind, HumanErrorKind.network);
      expect(e.message, startsWith('Нет связи с сервером'));
      expect(e.message, isNot(matches(_technical)));
      expect(e.details, contains('Failed host lookup'));
    });
    test('web: XMLHttpRequest error / Failed to fetch', () {
      expect(describeError('ClientException: XMLHttpRequest error.').kind, HumanErrorKind.network);
      expect(describeError('TypeError: Failed to fetch').kind, HumanErrorKind.network);
    });
    test('таймаут — операция могла пройти', () {
      final e = describeError(TimeoutException('rpc'));
      expect(e.kind, HumanErrorKind.timeout);
      expect(e.mayHaveSucceeded, isTrue);
      expect(e.message, contains('проверьте журнал'));
    });
    test('TLS', () {
      expect(describeError('HandshakeException: CERTIFICATE_VERIFY_FAILED').message,
          startsWith('Не удалось установить защищённое соединение'));
    });
    test('NetworkFailure из репозитория', () {
      expect(describeError(const NetworkFailure()).kind, HumanErrorKind.network);
    });
  });

  group('Ошибки сервера без жаргона', () {
    test('функция не найдена / миграция не применена', () {
      final e = describeError(const PostgrestException(
        message: 'Could not find the function public.issue_transfer_partial(p_amount) in the schema cache',
        code: 'PGRST202',
      ));
      expect(e.kind, HumanErrorKind.serverOutdated);
      expect(e.message, isNot(matches(_technical)));
      expect(humanizeError('Примените миграцию 049'), isNot(matches(_technical)));
    });
    test('RLS / нет прав', () {
      final e = describeError(const PostgrestException(
        message: 'new row violates row-level security policy for table "transfers"',
        code: '42501',
      ));
      expect(e.kind, HumanErrorKind.permission);
    });
    test('дубль / идемпотентность', () {
      expect(describeError(const PostgrestException(message: 'duplicate key value', code: '23505')).kind,
          HumanErrorKind.duplicate);
    });
    test('недостаточно средств', () {
      expect(describeError(const PostgrestException(message: 'insufficient funds', code: 'P0001')).kind,
          HumanErrorKind.insufficientFunds);
    });
    test('понятный русский текст из RAISE EXCEPTION показывается как есть', () {
      final e = describeError(const PostgrestException(
        message: 'Перевод уже выдан, отмена невозможна',
        code: 'P0001',
      ));
      expect(e.message, 'Перевод уже выдан, отмена невозможна');
      expect(e.kind, HumanErrorKind.server);
    });
    test('русский текст с жаргоном не показывается', () {
      final e = describeError(const PostgrestException(
        message: 'RPC record_counterparty_op не найдена, примените миграцию 079',
        code: 'P0001',
      ));
      expect(e.message, isNot(matches(_technical)));
    });
    test('502 от прокси', () {
      expect(describeError(const PostgrestException(message: 'Bad Gateway', code: '502')).kind,
          HumanErrorKind.serverUnavailable);
    });
    test('сессия истекла', () {
      expect(describeError(const PostgrestException(message: 'JWT expired', code: 'PGRST301')).kind,
          HumanErrorKind.auth);
    });
  });

  group('Авторизация', () {
    test('неверный пароль', () {
      expect(humanizeError(const AuthException('Invalid login credentials', statusCode: '400', code: 'invalid_credentials')),
          'Неверный email или пароль.');
    });
    test('сеть при входе', () {
      expect(describeError(const AuthException('ClientException with SocketException: Failed host lookup')).kind,
          HumanErrorKind.network);
    });
  });

  group('Прочее', () {
    test('неизвестное исключение — общий текст без деталей в сообщении', () {
      final e = describeError(StateError('Bad state: something'));
      expect(e.kind, HumanErrorKind.unknown);
      expect(e.message, isNot(contains('Bad state')));
      expect(e.details, contains('Bad state'));
    });
    test('Failure с русским текстом', () {
      expect(humanizeError(const ValidationFailure('Сумма должна быть больше нуля')),
          'Сумма должна быть больше нуля');
    });
    test('null', () => expect(describeError(null).kind, HumanErrorKind.unknown));
  });
}
