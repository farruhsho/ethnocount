import 'package:flutter/material.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/utils/currency_utils.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/transfers/widgets/dealer_rates_block.dart';

/// Ввод комиссии перевода: тип (% / фикс.), значение и валюта. Одинаковый
/// в форме создания и правки.
///
///  • значение — [MoneyInputFormatter] (запятая → точка, разряды, вставка
///    «1 234,5»), точность — по валюте комиссии, для процента — до 4 знаков;
///  • проверка у поля: процент 0–100, фикс. — не отрицательная, без лишних
///    копеек для валюты;
///  • [onCurrencyChanged] = `null` — валюта зафиксирована (режим «на
///    отдельный счёт»: валюта берётся из счёта комиссии).
class TransferCommissionInput extends StatelessWidget {
  const TransferCommissionInput({
    super.key,
    required this.type,
    required this.onTypeChanged,
    required this.controller,
    required this.currency,
    this.currencies = const <String>[],
    this.onCurrencyChanged,
    this.lockedHint = 'из счёта комиссии',
    this.onChanged,
    this.errorText,
    this.enabled = true,
  });

  final CommissionType type;
  final ValueChanged<CommissionType> onTypeChanged;
  final MoneyEditingController controller;

  /// Валюта фиксированной комиссии.
  final String currency;
  final List<String> currencies;
  final ValueChanged<String>? onCurrencyChanged;
  final String lockedHint;
  final ValueChanged<Decimal?>? onChanged;

  /// Ошибка расчёта (например, «нет курса для пересчёта»).
  final String? errorText;
  final bool enabled;

  static const int percentFractionDigits = 4;

  /// Проверка значения комиссии (без виджета).
  static String? validate(String? text, {required CommissionType type, required String currency}) {
    if (text == null || text.trim().isEmpty) return null; // пусто = 0
    if (type == CommissionType.percentage) {
      final r = MoneyParser.parse(text, maxFractionDigits: percentFractionDigits);
      if (r.value == null) return 'Введите процент, например 1.5';
      if (r.value! > Decimal.fromInt(100)) return 'Процент — от 0 до 100';
      return null;
    }
    return MoneyField.validateText(text, currency: currency, isRequired: false, allowZero: true);
  }

  @override
  Widget build(BuildContext context) {
    final isPercent = type == CommissionType.percentage;
    final scheme = Theme.of(context).colorScheme;
    final digits = isPercent ? percentFractionDigits : CurrencyCatalog.minorUnits(currency);
    final options = {...currencies, currency}.toList()..sort();

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.md),
      decoration: BoxDecoration(
        color: FormKitStyle.panel(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: FormKitStyle.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.percent, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Text('Комиссия', style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
              const Spacer(),
              SegmentedButton<CommissionType>(
                segments: const [
                  ButtonSegment(value: CommissionType.percentage, label: Text('%')),
                  ButtonSegment(value: CommissionType.fixed, label: Text('Фикс.')),
                ],
                selected: {type},
                showSelectedIcon: false,
                onSelectionChanged: enabled ? (v) => onTypeChanged(v.first) : null,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: TextFormField(
                  // Новый тип/валюта — новая точность ввода.
                  key: ValueKey('commission-$type-$currency'),
                  controller: controller,
                  enabled: enabled,
                  textAlign: TextAlign.end,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [MoneyInputFormatter(maxFractionDigits: digits)],
                  style: FormKitStyle.amount(context, fontSize: 15),
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (v) => validate(v, type: type, currency: currency),
                  onChanged: (_) => onChanged?.call(controller.decimal),
                  decoration: InputDecoration(
                    labelText: isPercent ? 'Процент' : 'Сумма комиссии',
                    hintText: isPercent ? '1.5' : '0',
                    suffixText: isPercent ? '%' : currency,
                    errorText: errorText,
                    errorMaxLines: 3,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              if (!isPercent) ...[
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  flex: 2,
                  child: onCurrencyChanged == null
                      ? InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'Валюта',
                            helperText: lockedHint,
                            helperMaxLines: 2,
                            border: const OutlineInputBorder(),
                            prefixIcon: const Icon(AppIcons.lock_outline, size: 16),
                            isDense: true,
                          ),
                          child: Text(currency, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                        )
                      : DropdownButtonFormField<String>(
                          key: ValueKey('commission-cur-$currency'),
                          initialValue: currency,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Валюта',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: [
                            for (final c in options)
                              DropdownMenuItem(value: c, child: Text(CurrencyUtils.display(c))),
                          ],
                          onChanged: enabled
                              ? (v) {
                                  if (v != null) onCurrencyChanged!(v);
                                }
                              : null,
                        ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Режим комиссии. Показываются два основных режима («Внутри перевода» и
/// «На отдельный счёт»); исторический режим перевода ([current], если он
/// другой) добавляется, чтобы правка не меняла его молча.
class CommissionModePicker extends StatelessWidget {
  const CommissionModePicker({
    super.key,
    required this.mode,
    required this.onChanged,
    this.enabled = true,
  });

  final CommissionMode mode;
  final ValueChanged<CommissionMode> onChanged;
  final bool enabled;

  static const standardModes = <CommissionMode>[
    CommissionMode.fromTransfer,
    CommissionMode.fromAccount,
  ];

  static IconData _icon(CommissionMode m) => switch (m) {
        CommissionMode.fromTransfer => AppIcons.percent,
        CommissionMode.fromAccount => AppIcons.account_balance_wallet,
        CommissionMode.fromSender => AppIcons.arrow_upward,
        CommissionMode.toReceiver => AppIcons.arrow_downward,
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final modes = [...standardModes, if (!standardModes.contains(mode)) mode];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Режим комиссии',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<CommissionMode>(
            segments: [
              for (final m in modes)
                ButtonSegment<CommissionMode>(
                  value: m,
                  icon: Icon(_icon(m), size: 16),
                  label: Text(m.displayName, style: const TextStyle(fontSize: 12)),
                ),
            ],
            selected: {mode},
            showSelectedIcon: false,
            onSelectionChanged: enabled ? (v) => onChanged(v.first) : null,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(mode.description, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
      ],
    );
  }
}

/// Дилерская модель (курсы приёма / расчёта с партнёром и прибыль с
/// курса): переключатель + общий [DealerRatesBlock]. Одинаковая в форме
/// создания и правки (раньше в форме были английские Base/Buy/Sell).
class DealerModeSection extends StatelessWidget {
  const DealerModeSection({
    super.key,
    required this.enabled,
    required this.onToggle,
    required this.baseCurrency,
    required this.sourceCurrency,
    required this.onBaseChanged,
    required this.buyController,
    required this.sellController,
    required this.onRatesChanged,
    this.spreadProfit = 0,
  });

  final bool enabled;
  final ValueChanged<bool> onToggle;
  final String baseCurrency;
  final String sourceCurrency;
  final ValueChanged<String> onBaseChanged;
  final TextEditingController buyController;
  final TextEditingController sellController;
  final VoidCallback onRatesChanged;

  /// Прибыль с курса в валюте перевода (для превью).
  final double spreadProfit;

  /// Прибыль с курса: сумма − (сумма / курс приёма) × курс расчёта.
  static double spreadOf({required double amount, required double buy, required double sell}) {
    if (amount <= 0 || buy <= 0 || sell <= 0) return 0;
    return amount - (amount / buy) * sell;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: enabled ? scheme.primary.withValues(alpha: 0.06) : FormKitStyle.panel(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(
          color: enabled ? scheme.primary.withValues(alpha: 0.25) : FormKitStyle.border(context),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            value: enabled,
            onChanged: onToggle,
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Дилерские курсы и прибыль с курса',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              enabled
                  ? 'Курс приёма и курс расчёта с партнёром — прибыль считается автоматически'
                  : 'Включите, если фиксируете курс приёма и курс расчёта с партнёром',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ),
          if (enabled) ...[
            const SizedBox(height: AppSpacing.xs),
            DealerRatesBlock(
              baseCurrency: baseCurrency,
              sourceCurrency: sourceCurrency,
              onBaseChanged: onBaseChanged,
              buyController: buyController,
              sellController: sellController,
              onBuyChanged: onRatesChanged,
              onSellChanged: onRatesChanged,
              spreadProfit: spreadProfit,
              spreadCurrency: sourceCurrency,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ),
    );
  }
}
