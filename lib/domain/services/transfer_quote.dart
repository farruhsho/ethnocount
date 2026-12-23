import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/entities/transfer.dart';

/// Почему расчёт перевода нельзя провести (или он требует внимания).
enum TransferQuoteIssue {
  /// Сумма перевода ≤ 0.
  amountNotPositive,

  /// Валюты отправки и получения разные, а курса нет.
  rateMissing,

  /// Отрицательная комиссия.
  commissionNegative,

  /// Процентная комиссия вне диапазона 0–100.
  commissionPercentOutOfRange,

  /// Фиксированная комиссия в другой валюте, а курса пересчёта в валюту
  /// перевода нет (сервер `private.fx_rate` откажет).
  commissionFxMissing,

  /// Процентная комиссия «на отдельный счёт» в другой валюте: сервер
  /// начисляет `сумма × % / 100` в валюте счёта комиссии без пересчёта.
  commissionPercentForeignAccount,

  /// Комиссия (в валюте перевода) не меньше суммы перевода.
  commissionTooBig,

  /// Списание больше доступного остатка счёта.
  insufficientFunds,
}

/// Расчёт денежной стороны перевода — один источник правды для формы
/// создания, правки, сводки-подтверждения и проверок.
///
/// Повторяет серверную формулу (`create_transfer` 077 /
/// `replace_pending_transfer`, `private.normalize_commission` 007):
///
///  • процентная комиссия = сумма × % / 100 (в валюте перевода);
///  • фиксированная — в своей валюте; если она отличается от валюты
///    перевода, пересчитывается курсом справочника «валюта комиссии →
///    валюта перевода» ([commissionFxRate]);
///  • режим `fromAccount` — комиссия зачисляется на отдельный счёт
///    филиала (в валюте этого счёта) и в списание не входит;
///  • к списанию: `fromSender` — сумма + комиссия, иначе — сумма;
///  • получатель получит (в валюте перевода): `fromTransfer` — сумма −
///    комиссия, `toReceiver` — сумма + комиссия, иначе — сумма; в валюте
///    получения — то же, умноженное на курс.
///
/// Все суммы — [Decimal] без округления (как считает сервер), кроме
/// [receiverGetsConverted]: он округляется до точности валюты получения.
class TransferQuote {
  const TransferQuote._({
    required this.amount,
    required this.toCurrency,
    required this.rate,
    required this.commissionType,
    required this.commissionMode,
    required this.commission,
    required this.commissionInTransferCurrency,
    required this.totalDebit,
    required this.receiverGets,
    required this.receiverGetsConverted,
    required this.available,
    required this.issues,
  });

  /// Расчёт по введённым данным.
  ///
  /// [rate] — котировка пары [currency]/[toCurrency] (любой стороной), для
  /// одной валюты можно не передавать. [commissionValue] — для `fixed`
  /// сумма в [commissionCurrency], для `percentage` — процент.
  /// [commissionCurrency] в режиме `fromAccount` — валюта счёта комиссии.
  /// [commissionFxRate] — множитель «[commissionCurrency] → [currency]» из
  /// справочника (нужен, если валюты различаются). [available] — остаток
  /// счёта списания в [currency] (для проверки «Недостаточно средств»).
  factory TransferQuote.compute({
    required Decimal amount,
    required String currency,
    String? toCurrency,
    Rate? rate,
    CommissionType commissionType = CommissionType.fixed,
    Decimal? commissionValue,
    String? commissionCurrency,
    CommissionMode commissionMode = CommissionMode.fromTransfer,
    Decimal? commissionFxRate,
    Decimal? available,
  }) {
    final cur = _norm(currency);
    final toCur = _normOr(toCurrency, cur);
    final commCur = _normOr(commissionCurrency, cur);
    final issues = <TransferQuoteIssue>[];
    final hundred = Decimal.fromInt(100);

    final amt = Money(amount, cur);
    if (amount <= Decimal.zero) issues.add(TransferQuoteIssue.amountNotPositive);

    // ── Курс ──
    Rate? effectiveRate;
    if (toCur == cur) {
      effectiveRate = Rate.identity(cur);
    } else if (rate != null && _fits(rate, cur, toCur)) {
      effectiveRate = rate;
    } else {
      issues.add(TransferQuoteIssue.rateMissing);
    }

    // ── Комиссия ──
    final value = commissionValue ?? Decimal.zero;
    if (value < Decimal.zero) issues.add(TransferQuoteIssue.commissionNegative);
    if (commissionType == CommissionType.percentage && (value < Decimal.zero || value > hundred)) {
      issues.add(TransferQuoteIssue.commissionPercentOutOfRange);
    }
    final safeValue = value < Decimal.zero ? Decimal.zero : value;
    final percentOfAmount = _percentOf(amount, safeValue);

    final Money commission;
    Money? commissionInCur;
    if (commissionMode == CommissionMode.fromAccount) {
      // Сервер: normalize_commission(type, value, acc_cur, amount, acc_cur).
      if (commissionType == CommissionType.percentage) {
        commission = Money(percentOfAmount, commCur);
        if (commCur != cur && safeValue > Decimal.zero) {
          issues.add(TransferQuoteIssue.commissionPercentForeignAccount);
        }
      } else {
        commission = Money(safeValue, commCur);
      }
      if (commCur == cur) {
        commissionInCur = Money(commission.amount, cur);
      } else if (commissionFxRate != null && commissionFxRate > Decimal.zero) {
        commissionInCur = Money(commission.amount * commissionFxRate, cur);
      }
    } else {
      if (commissionType == CommissionType.percentage || commCur == cur) {
        commission = Money(
          commissionType == CommissionType.percentage ? percentOfAmount : safeValue,
          cur,
        );
        commissionInCur = commission;
      } else if (commissionFxRate != null && commissionFxRate > Decimal.zero) {
        commission = Money(safeValue * commissionFxRate, cur);
        commissionInCur = commission;
      } else {
        // Без курса пересчитать нельзя — дальше считаем без комиссии.
        commission = Money(safeValue, commCur);
        if (safeValue > Decimal.zero) issues.add(TransferQuoteIssue.commissionFxMissing);
      }
    }

    if (commissionInCur != null &&
        commissionInCur.isPositive &&
        amount > Decimal.zero &&
        commissionInCur.amount >= amount) {
      issues.add(TransferQuoteIssue.commissionTooBig);
    }

    // ── Списание и выплата (в валюте перевода) ──
    final inCur = commissionMode == CommissionMode.fromAccount
        ? Money.zero(cur)
        : (commissionInCur ?? Money.zero(cur));
    final Money totalDebit = commissionMode == CommissionMode.fromSender ? amt + inCur : amt;
    final Money receiverGets = switch (commissionMode) {
      CommissionMode.fromTransfer => amt - inCur,
      CommissionMode.toReceiver => amt + inCur,
      CommissionMode.fromSender || CommissionMode.fromAccount => amt,
    };

    Money? converted;
    if (effectiveRate != null) {
      converted = toCur == cur ? receiverGets : effectiveRate.convert(receiverGets);
    }

    if (available != null && totalDebit.amount > available) {
      issues.add(TransferQuoteIssue.insufficientFunds);
    }

    return TransferQuote._(
      amount: amt,
      toCurrency: toCur,
      rate: effectiveRate,
      commissionType: commissionType,
      commissionMode: commissionMode,
      commission: commission,
      commissionInTransferCurrency: commissionInCur,
      totalDebit: totalDebit,
      receiverGets: receiverGets,
      receiverGetsConverted: converted,
      available: available == null ? null : Money(available, cur),
      issues: List.unmodifiable(issues),
    );
  }

  /// Сохранённые значения перевода (для «было → стало» при правке).
  /// Берёт то, что посчитал сервер: `commission`, `converted_amount`.
  factory TransferQuote.ofTransfer(Transfer t) {
    final cur = _norm(t.currency);
    final toCur = _normOr(t.toCurrency, cur);
    Rate? rate;
    if (toCur == cur) {
      rate = Rate.identity(cur);
    } else if (t.exchangeRate.isFinite && t.exchangeRate > 0) {
      rate = Rate.fromMultiplierDouble(from: cur, to: toCur, multiplier: t.exchangeRate);
    }
    final amt = Money.fromDouble(t.amount, cur);
    final commissionRaw = Decimal.parse(t.commission.toString());
    // Сервер хранит комиссию в валюте перевода, кроме режима fromAccount
    // (там — в валюте счёта комиссии).
    final fromAccount = t.commissionMode == CommissionMode.fromAccount;
    final commCur = fromAccount ? _normOr(t.commissionCurrency, cur) : cur;
    final commission = Money(commissionRaw, commCur);
    final inCur = fromAccount ? (commCur == cur ? Money(commissionRaw, cur) : null) : commission;
    final debitAdd = fromAccount ? Money.zero(cur) : commission;
    final totalDebit = t.commissionMode == CommissionMode.fromSender ? amt + debitAdd : amt;
    final receiverGets = switch (t.commissionMode) {
      CommissionMode.fromTransfer => amt - debitAdd,
      CommissionMode.toReceiver => amt + debitAdd,
      CommissionMode.fromSender || CommissionMode.fromAccount => amt,
    };
    return TransferQuote._(
      amount: amt,
      toCurrency: toCur,
      rate: rate,
      commissionType: t.commissionType,
      commissionMode: t.commissionMode,
      commission: commission,
      commissionInTransferCurrency: inCur,
      totalDebit: totalDebit,
      receiverGets: receiverGets,
      receiverGetsConverted: Money.fromDouble(t.convertedAmount, toCur),
      available: null,
      issues: const <TransferQuoteIssue>[],
    );
  }

  /// Сумма перевода.
  final Money amount;

  /// Валюта получения.
  final String toCurrency;

  /// Курс пары (1:1 для одной валюты); `null`, если курс не задан.
  final Rate? rate;

  final CommissionType commissionType;
  final CommissionMode commissionMode;

  /// Комиссия как её начислит сервер: в валюте перевода, а в режиме
  /// `fromAccount` — в валюте счёта комиссии.
  final Money commission;

  /// Комиссия в валюте перевода; `null`, если пересчитать нельзя.
  final Money? commissionInTransferCurrency;

  /// Спишем со счёта отправителя (валюта перевода).
  final Money totalDebit;

  /// Получатель получит в валюте перевода.
  final Money receiverGets;

  /// Получатель получит в валюте получения (округлено до её точности);
  /// `null`, если курса нет.
  final Money? receiverGetsConverted;

  /// Остаток счёта списания (если передан).
  final Money? available;

  /// Блокирующие проблемы расчёта (пусто — можно проводить).
  final List<TransferQuoteIssue> issues;

  String get currency => amount.currency;
  bool get isCrossCurrency => toCurrency != currency;
  bool get isValid => issues.isEmpty;
  bool has(TransferQuoteIssue issue) => issues.contains(issue);

  /// Множитель «валюта перевода → валюта получения» для RPC
  /// (`p_exchange_rate`); `null`, если курса нет.
  Decimal? get multiplier => rate?.multiplier(currency, toCurrency);

  /// Комиссия, зачисляемая на отдельный счёт (только `fromAccount`).
  Money? get commissionCredit =>
      commissionMode == CommissionMode.fromAccount && commission.isPositive ? commission : null;

  /// Остаток счёта после списания (если известен остаток).
  Money? get balanceAfter => available == null ? null : available! - totalDebit;

  /// Текст проблемы для оператора (по-русски, без жаргона).
  String describe(TransferQuoteIssue issue) {
    switch (issue) {
      case TransferQuoteIssue.amountNotPositive:
        return 'Сумма должна быть больше нуля';
      case TransferQuoteIssue.rateMissing:
        final (base, quote) = Rate.orientation(currency, toCurrency);
        return 'Укажите курс: 1 $base = … $quote';
      case TransferQuoteIssue.commissionNegative:
        return 'Комиссия не может быть отрицательной';
      case TransferQuoteIssue.commissionPercentOutOfRange:
        return 'Процент — от 0 до 100';
      case TransferQuoteIssue.commissionFxMissing:
        return 'Нет курса ${commission.currency} → $currency в справочнике. '
            'Добавьте пару в «Курсы валют» или укажите комиссию в $currency';
      case TransferQuoteIssue.commissionPercentForeignAccount:
        return 'Процентная комиссия на счёт в ${commission.currency} не пересчитывается '
            'из $currency. Выберите счёт комиссии в $currency или фиксированную сумму';
      case TransferQuoteIssue.commissionTooBig:
        return 'Комиссия больше суммы перевода';
      case TransferQuoteIssue.insufficientFunds:
        final a = available;
        return a == null
            ? 'Недостаточно средств'
            : 'Недостаточно средств: доступно ${a.format(exact: true)}, '
                'нужно ${totalDebit.format(exact: true)}';
    }
  }

  /// Тексты всех проблем.
  List<String> get messages => [for (final i in issues) describe(i)];

  static Decimal _percentOf(Decimal amount, Decimal percent) {
    // amount × percent / 100 — деление на 100 всегда конечно.
    return (amount * percent).shift(-2);
  }

  static bool _fits(Rate rate, String from, String to) {
    try {
      rate.multiplier(from, to);
      return true;
    } on ArgumentError {
      return false;
    }
  }

  static String _norm(String code) => code.trim().toUpperCase();

  static String _normOr(String? code, String fallback) {
    final c = code?.trim().toUpperCase() ?? '';
    return c.isEmpty ? fallback : c;
  }
}
