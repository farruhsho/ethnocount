import 'package:flutter/widgets.dart';

/// Максимальные длины текстовых полей. Совпадают с проверками на сервере
/// (миграция 108_branch_scope_and_field_limits.sql), чтобы пользователь
/// упирался в лимит в поле ввода, а не получал ошибку при сохранении.
abstract final class FieldLimits {
  /// ФИО отправителя/получателя, имя клиента, партнёра, курьера.
  static const int personName = 200;

  /// Название филиала или счёта.
  static const int entityName = 100;

  /// Город, страна, категория.
  static const int shortText = 100;

  /// Доп. инфо отправителя/получателя.
  static const int info = 500;

  /// Описание, заметки, комментарий.
  static const int note = 1000;

  /// Прячет счётчик символов под полем с maxLength: лимит работает молча.
  static Widget? noCounter(
    BuildContext context, {
    required int currentLength,
    required int? maxLength,
    required bool isFocused,
  }) => null;
}
