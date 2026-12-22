import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/extensions/number_x.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/utils/currency_utils.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/transfer.dart';

/// Итог по одной валюте: сумма и сколько счетов/филиалов её держат.
///
/// Разные валюты никогда не складываются между собой: без курсов сумма
/// «1 000 000 UZS + 100 USD» бессмысленна, а именно она раньше давала
/// нелепые цифры на дашборде.
class CurrencyTotal {
  const CurrencyTotal({
    required this.currency,
    required this.amount,
    required this.accounts,
    required this.branches,
  });

  final String currency;
  final double amount;
  final int accounts;
  final int branches;
}

/// Считает итоги по валютам из счетов и остатков. Валюты с нулевым
/// остатком тоже попадают в список, если у них есть активные счета:
/// так у нового филиала видно «0 USD · 1 счёт», а не пустоту.
List<CurrencyTotal> currencyTotals(
  Map<String, List<BranchAccount>> branchAccounts,
  Map<String, double> balances,
) {
  final amount = <String, double>{};
  final accounts = <String, int>{};
  final branches = <String, Set<String>>{};
  branchAccounts.forEach((branchId, list) {
    for (final a in list) {
      final cur = a.currency.toUpperCase();
      amount[cur] = (amount[cur] ?? 0) + (balances[a.id] ?? 0);
      accounts[cur] = (accounts[cur] ?? 0) + 1;
      (branches[cur] ??= <String>{}).add(branchId);
    }
  });
  final out = [
    for (final cur in amount.keys)
      CurrencyTotal(
        currency: cur,
        amount: amount[cur]!,
        accounts: accounts[cur] ?? 0,
        branches: branches[cur]?.length ?? 0,
      ),
  ];
  out.sort(_byDisplayOrder);
  return out;
}

int _byDisplayOrder(CurrencyTotal a, CurrencyTotal b) {
  // Сначала валюты с ненулевым остатком, затем привычный порядок.
  final az = a.amount == 0, bz = b.amount == 0;
  if (az != bz) return az ? 1 : -1;
  const order = CurrencyUtils.displayOrder;
  final ai = order.indexOf(a.currency), bi = order.indexOf(b.currency);
  if (ai >= 0 && bi >= 0) return ai.compareTo(bi);
  if (ai >= 0) return -1;
  if (bi >= 0) return 1;
  return a.currency.compareTo(b.currency);
}

/// Короткая запись большой суммы: 1.2 млн, 350 тыс.
String compactAmount(double v) {
  final abs = v.abs();
  if (abs >= 1e9) return '${_trim(v / 1e9, 2)} млрд';
  if (abs >= 1e6) return '${_trim(v / 1e6, 1)} млн';
  if (abs >= 1e5) return '${_trim(v / 1e3, 0)} тыс';
  return v.formatCurrencyNoDecimals();
}

String _trim(double v, int d) {
  final s = v.toStringAsFixed(d);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

Color _accent(int i) => const [
      AppColors.primary,
      AppColors.secondary,
      AppColors.warning,
      AppColors.purple,
      AppColors.info,
      AppColors.telegram,
    ][i % 6];

BoxDecoration _cardDecoration(BuildContext context) {
  final isDark = context.isDark;
  return BoxDecoration(
    color: isDark ? AppColors.darkCard : AppColors.lightCard,
    borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
    border: Border.all(
      color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
      width: 0.6,
    ),
  );
}

Color _secondaryText(BuildContext context) => context.isDark
    ? AppColors.darkTextSecondary
    : AppColors.lightTextSecondary;

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// HERO
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

/// Главная карточка: крупно основная валюта, ниже плитки остальных валют.
class TreasuryHeroCard extends StatelessWidget {
  const TreasuryHeroCard({
    super.key,
    required this.totals,
    this.onEmptyAction,
    this.compact = false,
  });

  final List<CurrencyTotal> totals;
  final VoidCallback? onEmptyAction;

  /// Мобильный вариант: меньше отступы и шрифт.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final secondary = _secondaryText(context);
    final main = totals.isNotEmpty ? totals.first : null;
    final rest = totals.length > 1 ? totals.sublist(1) : const <CurrencyTotal>[];
    final pad = compact ? 18.0 : 24.0;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(compact ? 20 : AppSpacing.radiusXl),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.primary.withValues(alpha: context.isDark ? 0.22 : 0.14),
            AppColors.secondary.withValues(alpha: context.isDark ? 0.14 : 0.08),
            scheme.surface,
          ],
          stops: const [0, 0.55, 1],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -80,
            right: -60,
            width: 240,
            height: 240,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [
                    AppColors.primary.withValues(alpha: 0.20),
                    Colors.transparent,
                  ]),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(AppIcons.account_balance_wallet,
                          size: 18, color: AppColors.primary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Остатки казначейства',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: secondary,
                        ),
                      ),
                    ),
                    const _LiveDot(),
                  ],
                ),
                SizedBox(height: compact ? 14 : 20),
                if (main == null)
                  _HeroEmpty(onAction: onEmptyAction)
                else ...[
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          main.amount.formatCurrencyNoDecimals(),
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: compact ? 32 : 40,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -1,
                            height: 1,
                            color: main.amount < 0 ? AppColors.error : null,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          main.currency,
                          style: TextStyle(
                            fontSize: compact ? 16 : 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${CurrencyUtils.name(main.currency)} · '
                    '${pluralRu(main.accounts, 'счёт', 'счёта', 'счетов')} в '
                    '${pluralRu(main.branches, 'филиале', 'филиалах', 'филиалах')}',
                    style: TextStyle(fontSize: 12, color: secondary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (rest.isNotEmpty) ...[
                    SizedBox(height: compact ? 14 : 20),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < rest.length; i++)
                          _CurrencyPill(total: rest[i], color: _accent(i + 1)),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroEmpty extends StatelessWidget {
  const _HeroEmpty({this.onAction});
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Счетов пока нет',
          style: GoogleFonts.inter(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Откройте счёт в филиале, и здесь появятся остатки по каждой валюте.',
          style: TextStyle(fontSize: 13, color: _secondaryText(context)),
        ),
        if (onAction != null) ...[
          const SizedBox(height: 14),
          FilledButton.tonalIcon(
            onPressed: onAction,
            icon: const Icon(AppIcons.add_business, size: 18),
            label: const Text('К филиалам'),
          ),
        ],
      ],
    );
  }
}

class _CurrencyPill extends StatelessWidget {
  const _CurrencyPill({required this.total, required this.color});
  final CurrencyTotal total;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final negative = total.amount < 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: context.isDark ? 0.55 : 0.75),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 4,
            height: 26,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${compactAmount(total.amount)} ${total.currency}',
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: negative ? AppColors.error : null,
                ),
              ),
              Text(
                pluralRu(total.accounts, 'счёт', 'счёта', 'счетов'),
                style: TextStyle(fontSize: 10.5, color: _secondaryText(context)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LiveDot extends StatelessWidget {
  const _LiveDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(100),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
            ),
            child: SizedBox(width: 6, height: 6),
          ),
          SizedBox(width: 5),
          Text(
            'онлайн',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
        ],
      ),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// STATS
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

class DashboardStat {
  const DashboardStat({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    this.hint,
    this.highlight = false,
    this.onTap,
  });

  final String label;
  final String value;
  final String? hint;
  final IconData icon;
  final Color color;
  final bool highlight;
  final VoidCallback? onTap;
}

/// Небольшие плитки со счётчиками. [vertical] — столбиком (рядом с героем
/// на десктопе), иначе в ряд.
class DashboardStatsGroup extends StatelessWidget {
  const DashboardStatsGroup({
    super.key,
    required this.stats,
    this.vertical = false,
  });

  final List<DashboardStat> stats;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final tiles = [for (final s in stats) _StatTile(stat: s, dense: !vertical)];
    if (vertical) {
      return Column(
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.md),
            tiles[i],
          ],
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: tiles[i]),
          ],
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.stat, required this.dense});
  final DashboardStat stat;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final s = stat;
    final secondary = _secondaryText(context);
    final deco = _cardDecoration(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: s.onTap,
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
        child: Ink(
          decoration: s.highlight
              ? deco.copyWith(
                  color: s.color.withValues(alpha: context.isDark ? 0.14 : 0.08),
                  border: Border.all(color: s.color.withValues(alpha: 0.45)),
                )
              : deco,
          padding: EdgeInsets.all(dense ? 12 : 16),
          child: dense
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(s.icon, size: 16, color: s.color),
                    const SizedBox(height: 8),
                    Text(
                      s.value,
                      style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: s.highlight ? s.color : null,
                      ),
                    ),
                    Text(
                      s.label,
                      style: TextStyle(fontSize: 11, color: secondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                )
              : Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: s.color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(s.icon, size: 18, color: s.color),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.label,
                            style: TextStyle(fontSize: 12, color: secondary),
                          ),
                          if (s.hint != null)
                            Text(
                              s.hint!,
                              style: TextStyle(
                                fontSize: 11,
                                color: s.highlight ? s.color : secondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    Text(
                      s.value,
                      style: GoogleFonts.inter(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: s.highlight ? s.color : null,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// BRANCHES
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

/// Список филиалов: у каждого остатки по своим валютам и число ожидающих
/// переводов. Работает и для одного филиала (бухгалтер), и для двадцати.
class BranchBalancesCard extends StatefulWidget {
  const BranchBalancesCard({
    super.key,
    required this.branches,
    required this.branchAccounts,
    required this.balances,
    required this.pendingTransfers,
    this.onBranchTap,
    this.onSeeAll,
  });

  final List<Branch> branches;
  final Map<String, List<BranchAccount>> branchAccounts;
  final Map<String, double> balances;
  final List<Transfer> pendingTransfers;
  final ValueChanged<Branch>? onBranchTap;
  final VoidCallback? onSeeAll;

  @override
  State<BranchBalancesCard> createState() => _BranchBalancesCardState();
}

class _BranchBalancesCardState extends State<BranchBalancesCard> {
  static const _collapsed = 6;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final secondary = _secondaryText(context);
    final branches = [...widget.branches]..sort((a, b) {
        if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
        final o = a.sortOrder.compareTo(b.sortOrder);
        return o != 0 ? o : a.name.compareTo(b.name);
      });
    final pendingByBranch = <String, int>{};
    for (final t in widget.pendingTransfers) {
      pendingByBranch[t.toBranchId] = (pendingByBranch[t.toBranchId] ?? 0) + 1;
      if (t.fromBranchId != t.toBranchId) {
        pendingByBranch[t.fromBranchId] =
            (pendingByBranch[t.fromBranchId] ?? 0) + 1;
      }
    }
    final shown = _expanded || branches.length <= _collapsed
        ? branches
        : branches.take(_collapsed).toList();

    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: _cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                branches.length == 1 ? 'Мой филиал' : 'Филиалы',
                style: GoogleFonts.inter(
                    fontSize: 15, fontWeight: FontWeight.w700),
              ),
              if (branches.length > 1) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: secondary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    '${branches.length}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: secondary,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              if (widget.onSeeAll != null)
                TextButton(
                  onPressed: widget.onSeeAll,
                  child: const Text('Управление'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (branches.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
              child: Center(
                child: Column(
                  children: [
                    Icon(AppIcons.business,
                        size: 28, color: secondary.withValues(alpha: 0.6)),
                    const SizedBox(height: 8),
                    Text(
                      'Нет доступных филиалов',
                      style: TextStyle(fontSize: 13, color: secondary),
                    ),
                  ],
                ),
              ),
            )
          else
            for (var i = 0; i < shown.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  color: context.isDark
                      ? AppColors.darkDivider
                      : AppColors.lightDivider,
                ),
              _BranchRow(
                branch: shown[i],
                color: _accent(i),
                totals: currencyTotals(
                  {shown[i].id: widget.branchAccounts[shown[i].id] ?? const []},
                  widget.balances,
                ),
                pending: pendingByBranch[shown[i].id] ?? 0,
                onTap: widget.onBranchTap == null
                    ? null
                    : () => widget.onBranchTap!(shown[i]),
              ),
            ],
          if (branches.length > _collapsed)
            Align(
              alignment: Alignment.center,
              child: TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded
                    ? 'Свернуть'
                    : 'Показать ещё ${branches.length - _collapsed}'),
              ),
            ),
        ],
      ),
    );
  }
}

class _BranchRow extends StatelessWidget {
  const _BranchRow({
    required this.branch,
    required this.color,
    required this.totals,
    required this.pending,
    this.onTap,
  });

  final Branch branch;
  final Color color;
  final List<CurrencyTotal> totals;
  final int pending;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final secondary = _secondaryText(context);
    final nonZero = totals.where((t) => t.amount != 0).toList();
    final shown = nonZero.take(3).toList();
    final more = nonZero.length - shown.length;
    final code = branch.code.trim().isEmpty
        ? (branch.name.isEmpty ? '?' : branch.name.characters.first)
        : branch.code.trim();
    final accounts = totals.fold<int>(0, (s, t) => s + t.accounts);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      child: Opacity(
        opacity: branch.isActive ? 1 : 0.55,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  code.length > 3 ? code.substring(0, 3) : code,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            branch.name,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!branch.isActive) ...[
                          const SizedBox(width: 6),
                          Text('· отключён',
                              style: TextStyle(fontSize: 11, color: secondary)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      accounts == 0
                          ? 'Нет счетов'
                          : '${pluralRu(accounts, 'счёт', 'счёта', 'счетов')}'
                              '${branch.baseCurrency.isEmpty ? '' : ' · база ${branch.baseCurrency}'}',
                      style: TextStyle(fontSize: 11.5, color: secondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (shown.isEmpty)
                    Text(
                      accounts == 0 ? '—' : '0',
                      style: GoogleFonts.jetBrainsMono(
                          fontSize: 13, color: secondary),
                    )
                  else
                    for (final t in shown)
                      Text(
                        '${compactAmount(t.amount)} ${t.currency}',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: t.amount < 0 ? AppColors.error : null,
                        ),
                      ),
                  if (more > 0)
                    Text('+ ещё $more',
                        style: TextStyle(fontSize: 11, color: secondary)),
                ],
              ),
              if (pending > 0) ...[
                const SizedBox(width: 10),
                Tooltip(
                  message: 'Ожидают подтверждения',
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(AppIcons.pending_actions,
                            size: 11, color: AppColors.warning),
                        const SizedBox(width: 3),
                        Text(
                          '$pending',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppColors.warning,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Русское склонение по числу: 1 счёт, 2 счёта, 5 счетов.
String pluralRu(int n, String one, String few, String many) {
  final m10 = n % 10, m100 = n % 100;
  final w = (m10 == 1 && m100 != 11)
      ? one
      : (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14))
          ? few
          : many;
  return '$n $w';
}
