import 'dart:async';

import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/domain/repositories/ledger_repository.dart';

/// Есть ли у счёта проводки в журнале.
///
/// Нужна формам счёта (F6): после первой операции валюта и тип счёта
/// блокируются — иначе история «перекрашивается» в другую валюту, а
/// «Начальный баланс» нельзя провести на счёт с историей.
///
/// Результат:
///  • `false` — проводок нет, менять можно;
///  • `true` — проводки есть;
///  • `null` — проверить не удалось (нет связи и т.п.). Формы трактуют
///    это как «есть история» — блокировка безопаснее для учёта.
Future<bool?> accountHasOperations({
  required String branchId,
  required String accountId,
  Duration timeout = const Duration(seconds: 12),
}) async {
  try {
    final entries = await sl<LedgerRepository>()
        .watchLedgerEntries(branchId: branchId, accountId: accountId, limit: 1)
        .first
        .timeout(timeout);
    return entries.isNotEmpty;
  } catch (_) {
    return null;
  }
}

/// Подсказка под заблокированным полем валюты/типа.
String accountLockHint(bool? hasOperations) => hasOperations == null
    ? 'Не удалось проверить историю счёта — валюта и тип пока заблокированы. '
          'Откройте форму ещё раз.'
    : 'У счёта есть операции — валюту и тип изменить нельзя. '
          'Для другой валюты создайте новый счёт.';
