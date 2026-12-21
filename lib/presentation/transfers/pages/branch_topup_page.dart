import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/errors/failures.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/utils/branch_access.dart';
import 'package:ethnocount/data/datasources/remote/ledger_remote_ds.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/domain/repositories/ledger_repository.dart';
import 'package:ethnocount/domain/usecases/transfer/create_transfer.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/exchange_rates/reference_rates.dart';

/// Пополнение филиала (F8 / FK-05). Два разных бухгалтерских действия —
/// на разных вкладках:
///  • «Перемещение между счетами» — переводы с других счетов/филиалов
///    в один целевой счёт (RPC `create_transfer`, как и раньше);
///  • «Ввод остатка» — зачисление без источника с обязательным основанием
///    (RPC `adjust_balance`, как и раньше).
/// Обе операции проводятся только после сводки-подтверждения.
class BranchTopUpPage extends StatefulWidget {
  const BranchTopUpPage({super.key});

  @override
  State<BranchTopUpPage> createState() => _BranchTopUpPageState();
}

class _BranchTopUpPageState extends State<BranchTopUpPage> {
  final _cache = _AccountsCache();
  StreamSubscription<List<Branch>>? _branchSub;
  List<Branch> _streamBranches = const [];
  Object? _branchError;

  @override
  void initState() {
    super.initState();
    _cache.addListener(_onCache);
    _branchSub = sl<BranchRepository>().watchBranches().listen(
      (b) {
        if (mounted) setState(() => _streamBranches = b);
      },
      onError: (Object e) {
        if (mounted) setState(() => _branchError = e);
      },
    );
  }

  void _onCache() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _branchSub?.cancel();
    _cache.removeListener(_onCache);
    _cache.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dash = context.watch<DashboardBloc>().state;
    _cache.fallback = dash.branchAccounts;
    final merged = _streamBranches.isNotEmpty ? _streamBranches : dash.branches;
    final branches = filterBranchesByAccess(merged, context.watch<AuthBloc>().state.user);
    final isMobile = MediaQuery.sizeOf(context).width < AppSpacing.breakpointMobile;

    Widget body;
    if (_branchError != null && branches.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: FormErrorBanner(error: _branchError, title: 'Не удалось загрузить филиалы'),
        ),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: TabBar(
                isScrollable: isMobile,
                tabAlignment: isMobile ? TabAlignment.start : TabAlignment.fill,
                labelColor: theme.colorScheme.primary,
                tabs: const [
                  Tab(icon: Icon(AppIcons.swap_horiz, size: 20), text: 'Перемещение между счетами'),
                  Tab(icon: Icon(AppIcons.account_balance_wallet, size: 20), text: 'Ввод остатка'),
                ],
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                _MoveFundsTab(branches: branches, cache: _cache),
                _OpeningBalanceTab(branches: branches, cache: _cache),
              ],
            ),
          ),
        ],
      );
    }

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Пополнение филиала'),
              Text(
                'Перемещение со своих счетов или ввод остатка',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
                ),
              ),
            ],
          ),
          leading: IconButton(
            icon: const Icon(AppIcons.arrow_back),
            tooltip: 'К переводам',
            onPressed: () => context.go('/transfers'),
          ),
        ),
        body: SafeArea(child: body),
      ),
    );
  }
}

// ─── Счета и остатки филиалов ─────────────────────────────────────────────

/// Счета (поток) и остатки (`account_balances`) филиалов, по запросу.
class _AccountsCache extends ChangeNotifier {
  final Map<String, List<BranchAccount>> _accounts = {};
  final Map<String, Map<String, double>> _balances = {};
  final Map<String, StreamSubscription<List<BranchAccount>>> _subs = {};
  final Map<String, Object> _errors = {};
  bool _disposed = false;

  /// Счета из `DashboardBloc` — на случай пустого потока (как раньше).
  Map<String, List<BranchAccount>> fallback = const {};

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void ensure(String branchId) {
    if (_subs.containsKey(branchId)) return;
    _subs[branchId] = sl<BranchRepository>().watchBranchAccounts(branchId).listen(
      (accs) {
        _accounts[branchId] = accs;
        _errors.remove(branchId);
        _notify();
      },
      onError: (Object e) {
        _errors[branchId] = e;
        _notify();
      },
    );
    refreshBalances(branchId);
  }

  /// Активные счета филиала; `null` — ещё загружаются.
  List<BranchAccount>? accountsOf(String branchId) {
    ensure(branchId);
    final own = _accounts[branchId];
    final list = (own == null || own.isEmpty) ? (fallback[branchId] ?? own) : own;
    return list?.where((a) => a.isActive).toList();
  }

  Object? errorOf(String branchId) => _errors[branchId];

  /// Остаток счёта; `null` — остатки филиала ещё не загружены.
  Decimal? balanceOf(BranchAccount a) {
    final map = _balances[a.branchId];
    if (map == null) return null;
    return Money.fromDouble(map[a.id] ?? 0, a.currency).amount;
  }

  Future<void> refreshBalances(String branchId) async {
    final r = await sl<LedgerRepository>().getBranchBalances(branchId);
    if (_disposed) return;
    r.fold((_) {}, (b) {
      _balances[branchId] = b;
      _notify();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs.values) {
      s.cancel();
    }
    super.dispose();
  }
}

SearchSelect<Branch> _branchSelect({
  required String label,
  required List<Branch> items,
  required Branch? value,
  required ValueChanged<Branch?> onChanged,
  bool enabled = true,
  String recentKey = 'topup.branch',
}) =>
    SearchSelect<Branch>(
      label: label,
      items: items,
      value: items.where((b) => b.id == value?.id).firstOrNull,
      itemLabel: (b) => b.name,
      itemSubtitle: (b) => '${b.code} · ${b.baseCurrency}',
      itemKey: (b) => b.id,
      recentKey: recentKey,
      requiredMessage: 'Выберите филиал',
      enabled: enabled && items.isNotEmpty,
      onChanged: onChanged,
    );

SearchSelect<BranchAccount> _accountSelect({
  required String label,
  required List<BranchAccount> items,
  required BranchAccount? value,
  required _AccountsCache cache,
  required ValueChanged<BranchAccount?> onChanged,
  bool enabled = true,
  String recentKey = 'topup.account',
}) =>
    SearchSelect<BranchAccount>(
      label: label,
      items: items,
      value: items.where((a) => a.id == value?.id).firstOrNull,
      itemLabel: (a) => '${a.name} · ${a.currency}',
      itemSubtitle: (a) {
        final b = cache.balanceOf(a);
        final type = a.type.displayName;
        return b == null ? type : '$type · остаток ${MoneyFormat.format(b, a.currency)}';
      },
      itemKey: (a) => a.id,
      recentKey: recentKey,
      requiredMessage: 'Выберите счёт',
      emptyText: 'У филиала нет активных счетов',
      enabled: enabled && items.isNotEmpty,
      onChanged: onChanged,
    );

class _Note extends StatelessWidget {
  const _Note({required this.text, this.icon = AppIcons.info_outline});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: FormKitStyle.panel(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: FormKitStyle.border(context)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppSpacing.iconMd, color: FormKitStyle.secondaryText(context)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(height: 1.4))),
        ],
      ),
    );
  }
}

// ─── Перемещение между счетами ────────────────────────────────────────────

enum _RowStatus { idle, done, failed }

class _MoveRow {
  _MoveRow();

  final Key key = UniqueKey();
  final MoneyEditingController amount = MoneyEditingController();
  final TextEditingController rateCtrl = TextEditingController();
  Branch? branch;
  BranchAccount? account;
  Rate? rate;
  ReferenceRate? ref;
  int refSeq = 0;

  /// Ключ идемпотентности строки. Сохраняется между повторами, пока
  /// содержимое строки не изменилось: повтор после обрыва связи не создаст
  /// второй перевод (сервер вернёт уже созданный, `duplicate: true`).
  String idempotencyKey = const Uuid().v4();
  String? submittedFingerprint;

  _RowStatus status = _RowStatus.idle;
  Object? error;
  String? transferCode;

  String? get currency => account?.currency.toUpperCase();

  String fingerprint(String? targetAccountId) =>
      '${branch?.id}|${account?.id}|${amount.decimal}|${rate?.label}|$targetAccountId';

  void dispose() {
    amount.dispose();
    rateCtrl.dispose();
  }
}

class _MoveFundsTab extends StatefulWidget {
  const _MoveFundsTab({required this.branches, required this.cache});

  final List<Branch> branches;
  final _AccountsCache cache;

  @override
  State<_MoveFundsTab> createState() => _MoveFundsTabState();
}

class _MoveFundsTabState extends State<_MoveFundsTab> with AutomaticKeepAliveClientMixin {
  final _formKey = GlobalKey<FormState>();
  final _rates = ReferenceRates();
  final List<_MoveRow> _rows = [_MoveRow()];

  Branch? _toBranch;
  BranchAccount? _toAccount;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  _AccountsCache get _cache => widget.cache;
  String? get _toCurrency => _toAccount?.currency.toUpperCase();
  bool get _anyDone => _rows.any((r) => r.status == _RowStatus.done);
  List<_MoveRow> get _pending => _rows.where((r) => r.status != _RowStatus.done).toList();
  int get _failedCount => _rows.where((r) => r.status == _RowStatus.failed).length;

  bool get _isDirty =>
      _toAccount != null || _rows.any((r) => r.amount.text.trim().isNotEmpty || r.account != null);

  bool _needsRate(_MoveRow r) => r.currency != null && _toCurrency != null && r.currency != _toCurrency;

  /// Курс строки из справочника; поле заполняется, если оно пустое.
  Future<void> _loadRef(_MoveRow row) async {
    final from = row.currency;
    final to = _toCurrency;
    final seq = ++row.refSeq;
    if (from == null || to == null || from == to) {
      if (row.ref != null) setState(() => row.ref = null);
      return;
    }
    final ref = await _rates.lookup(from, to);
    if (!mounted || seq != row.refSeq) return;
    // RateField очищает поле при смене пары в post-frame — ждём конца кадра.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || seq != row.refSeq) return;
    setState(() => row.ref = ref);
    if (ref != null && row.rateCtrl.text.trim().isEmpty) {
      try {
        final (base, quote) = Rate.orientation(from, to);
        row.rateCtrl.text = Rate.quoted(from: from, to: to, value: ref.rate.valueIn(base, quote)).inputText;
      } on ArgumentError {
        // Справочник другой пары — поле остаётся пустым.
      }
    }
  }

  void _onTargetBranch(Branch? b) {
    if (b?.id == _toBranch?.id) return;
    setState(() {
      _toBranch = b;
      _toAccount = null;
      for (final r in _rows) {
        if (r.branch?.id == b?.id) {
          r.branch = null;
          r.account = null;
        }
      }
    });
  }

  void _onTargetAccount(BranchAccount? a) {
    setState(() => _toAccount = a);
    for (final r in _rows) {
      _loadRef(r);
    }
  }

  void _addRow() => setState(() => _rows.add(_MoveRow()));

  void _removeRow(_MoveRow r) {
    if (_rows.length == 1) return;
    setState(() => _rows.remove(r));
    r.dispose();
  }

  void _reset() {
    setState(() {
      for (final r in _rows) {
        r.dispose();
      }
      _rows
        ..clear()
        ..add(_MoveRow());
      _toAccount = null;
    });
  }

  /// Сколько ещё можно списать со счёта строки (с учётом других строк
  /// на том же счёте).
  Decimal? _availableFor(_MoveRow row) {
    final acc = row.account;
    if (acc == null) return null;
    final balance = _cache.balanceOf(acc);
    if (balance == null) return null;
    var other = Decimal.zero;
    for (final r in _pending) {
      if (identical(r, row) || r.account?.id != acc.id) continue;
      final v = r.amount.decimal;
      if (v != null && v > Decimal.zero) other += v;
    }
    final left = balance - other;
    return left < Decimal.zero ? Decimal.zero : left;
  }

  /// Сколько получит целевой счёт со строки (≈, как сервер: amount × курс).
  Decimal? _credited(_MoveRow r) {
    final amount = r.amount.decimal;
    final to = _toCurrency;
    final from = r.currency;
    if (amount == null || to == null || from == null) return null;
    if (from == to) return amount;
    final rate = r.rate;
    if (rate == null) return null;
    try {
      return (amount * rate.multiplier(from, to)).round(scale: 2);
    } on ArgumentError {
      return null;
    }
  }

  MoneyOpSummary _summary(List<_MoveRow> rows) {
    final to = _toCurrency!;
    var total = Decimal.zero;
    final lines = <MoneySummaryLine>[];
    final perAccount = <String, Decimal>{};
    final accounts = <String, BranchAccount>{};
    for (final r in rows) {
      final credited = _credited(r) ?? Decimal.zero;
      total += credited;
      final from = r.currency!;
      lines.add(MoneySummaryLine.money(
        '${r.branch?.name ?? ''} · ${r.account!.name}',
        Money(r.amount.decimal!, from),
        hint: from == to
            ? null
            : '${r.rate?.label ?? ''} → ${MoneyFormat.format(credited, to)}',
      ));
      perAccount[r.account!.id] = (perAccount[r.account!.id] ?? Decimal.zero) + r.amount.decimal!;
      accounts[r.account!.id] = r.account!;
    }
    final toBefore = _cache.balanceOf(_toAccount!);
    return MoneyOpSummary(
      lines: [
        MoneySummaryLine.text('Куда', '${_toBranch?.name ?? ''} · ${_toAccount!.name}'),
        ...lines,
        MoneySummaryLine.money('Зачислим всего', Money(total, to), emphasis: true),
      ],
      balances: [
        if (toBefore != null)
          BalanceChange(
            label: 'Счёт «${_toAccount!.name}»',
            before: Money(toBefore, to),
            after: Money(toBefore + total, to),
          ),
        for (final e in perAccount.entries)
          if (_cache.balanceOf(accounts[e.key]!) case final before?)
            BalanceChange(
              label: 'Счёт «${accounts[e.key]!.name}»',
              before: Money(before, accounts[e.key]!.currency),
              after: Money(before - e.value, accounts[e.key]!.currency),
            ),
      ],
      footnote: rows.length > 1
          ? 'Будет создано ${rows.length} перевода(ов) без комиссии. '
              'Если часть не пройдёт, удачные останутся — повторите только неудачные.'
          : 'Будет создан перевод без комиссии.',
    );
  }

  Future<void> _submit() async {
    if (!validateAppForm(_formKey)) return;
    final toBranch = _toBranch;
    final toAccount = _toAccount;
    if (toBranch == null || toAccount == null) return;
    final rows = _pending.where((r) => r.account != null && r.branch != null && r.amount.decimal != null).toList();
    if (rows.isEmpty) return;

    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final createTransfer = sl<CreateTransferUseCase>();
    var succeeded = 0;

    final done = await confirmMoneyOp(
      context,
      title: rows.length > 1 ? 'Создать ${rows.length} перевода(ов)?' : 'Создать перевод?',
      summary: _summary(rows),
      confirmLabel: 'Провести',
      onConfirm: () async {
        Object? firstError;
        for (final r in rows) {
          if (r.status == _RowStatus.done) continue;
          final fp = r.fingerprint(toAccount.id);
          if (r.submittedFingerprint != null && r.submittedFingerprint != fp) {
            r.idempotencyKey = const Uuid().v4();
          }
          r.submittedFingerprint = fp;
          final from = r.currency!;
          final to = toAccount.currency.toUpperCase();
          final needsRate = from != to;
          final rate = needsRate ? r.rate!.multiplier(from, to).toDouble() : 1.0;
          final result = await createTransfer(
            fromBranchId: r.branch!.id,
            toBranchId: toBranch.id,
            fromAccountId: r.account!.id,
            toAccountId: toAccount.id,
            toCurrency: needsRate ? to : null,
            amount: r.amount.decimal!.toDouble(),
            currency: r.account!.currency,
            exchangeRate: rate,
            commissionType: 'fixed',
            commissionValue: 0,
            commissionCurrency: r.account!.currency,
            idempotencyKey: r.idempotencyKey,
          );
          if (!mounted) return;
          result.fold(
            (f) {
              firstError ??= f;
              setState(() {
                r.status = _RowStatus.failed;
                r.error = f;
              });
            },
            (t) {
              succeeded++;
              setState(() {
                r.status = _RowStatus.done;
                r.error = null;
                r.transferCode = t.transactionCode;
              });
            },
          );
        }
        // Ни один перевод не прошёл — ошибка остаётся в окне подтверждения.
        if (succeeded == 0 && firstError != null) throw firstError!;
      },
    );
    if (!mounted) return;
    for (final r in rows) {
      if (r.account != null) _cache.refreshBalances(r.account!.branchId);
    }
    _cache.refreshBalances(toBranch.id);
    if (!done) return;

    if (_pending.isEmpty) {
      messenger.showSnackBar(SnackBar(
        content: Text(succeeded == 1 ? 'Перевод создан' : 'Создано переводов: $succeeded'),
        behavior: SnackBarBehavior.floating,
      ));
      router.go('/transfers');
    } else {
      messenger.showSnackBar(SnackBar(
        content: Text('Создано $succeeded из ${rows.length}. Неудачные строки отмечены — '
            'исправьте и нажмите «Повторить неудачные».'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final branches = widget.branches;
    final toAccounts = _toBranch == null ? const <BranchAccount>[] : (_cache.accountsOf(_toBranch!.id) ?? const []);
    final toBalance = _toAccount == null ? null : _cache.balanceOf(_toAccount!);
    final sourceBranches = branches.where((b) => b.id != _toBranch?.id).toList();
    final failed = _failedCount;
    final pending = _pending;

    var total = Decimal.zero;
    var totalKnown = true;
    for (final r in pending) {
      final c = _credited(r);
      if (c == null) {
        if (r.amount.decimal != null) totalKnown = false;
      } else {
        total += c;
      }
    }

    String? disabledReason;
    if (branches.length < 2) {
      disabledReason = 'Нужен ещё один филиал-источник — для зачисления без источника откройте «Ввод остатка»';
    } else if (pending.isEmpty) {
      disabledReason = 'Все переводы созданы';
    }

    return AppFormLayout(
      isDirty: _isDirty && !_anyDone,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl),
      actionBar: FormActionBar(
        primaryLabel: failed > 0 ? 'Повторить неудачные ($failed)' : 'Провести',
        primaryIcon: failed > 0 ? AppIcons.refresh : AppIcons.swap_horiz,
        onPrimary: disabledReason == null ? _submit : null,
        disabledReason: disabledReason,
        secondaryLabel: _anyDone ? 'Новое перемещение' : 'К переводам',
        onSecondary: _anyDone ? _reset : () => context.go('/transfers'),
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Note(
              text: 'Перевод своих денег между счетами и филиалами: со счёта-источника '
                  'спишется, на целевой счёт зачислится. Общий остаток компании не меняется.',
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('Куда', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: AppSpacing.sm),
            _branchSelect(
              label: 'Целевой филиал *',
              items: branches,
              value: _toBranch,
              enabled: !_anyDone,
              recentKey: 'topup.target_branch',
              onChanged: _onTargetBranch,
            ),
            const SizedBox(height: AppSpacing.md),
            _accountSelect(
              label: 'Счёт пополнения *',
              items: toAccounts,
              value: _toAccount,
              cache: _cache,
              enabled: !_anyDone && _toBranch != null,
              recentKey: 'topup.target_account',
              onChanged: _onTargetAccount,
            ),
            if (_toAccount != null && toBalance != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Сейчас на счёте: ${MoneyFormat.format(toBalance, _toAccount!.currency)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: FormKitStyle.secondaryText(context)),
                ),
              ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                Expanded(
                  child: Text('Откуда',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                ),
                TextButton.icon(
                  onPressed: _addRow,
                  icon: const Icon(AppIcons.add, size: AppSpacing.iconSm),
                  label: const Text('Добавить источник'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final r in _rows) ...[
              _MoveRowCard(
                key: r.key,
                row: r,
                branches: sourceBranches,
                accounts: r.branch == null ? const [] : (_cache.accountsOf(r.branch!.id) ?? const []),
                cache: _cache,
                available: r.status == _RowStatus.done ? null : _availableFor(r),
                targetCurrency: _toCurrency,
                credited: _credited(r),
                needsRate: _needsRate(r),
                canRemove: _rows.length > 1 && r.status != _RowStatus.done,
                onBranch: (b) {
                  setState(() {
                    r.branch = b;
                    r.account = null;
                  });
                },
                onAccount: (a) {
                  setState(() => r.account = a);
                  _loadRef(r);
                },
                onRate: (rate) => setState(() => r.rate = rate),
                onAmount: () => setState(() {}),
                onRemove: () => _removeRow(r),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            if (_toCurrency != null && pending.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              MoneyOpSummary(
                title: 'Итог',
                lines: [
                  MoneySummaryLine.text(
                    'Зачислим на «${_toAccount!.name}»',
                    totalKnown ? MoneyFormat.format(total, _toCurrency!, exact: true) : 'укажите курс',
                  ),
                ],
                balances: [
                  if (toBalance != null && totalKnown && total > Decimal.zero)
                    BalanceChange(
                      label: 'Счёт «${_toAccount!.name}»',
                      before: Money(toBalance, _toCurrency!),
                      after: Money(toBalance + total, _toCurrency!),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MoveRowCard extends StatelessWidget {
  const _MoveRowCard({
    super.key,
    required this.row,
    required this.branches,
    required this.accounts,
    required this.cache,
    required this.available,
    required this.targetCurrency,
    required this.credited,
    required this.needsRate,
    required this.canRemove,
    required this.onBranch,
    required this.onAccount,
    required this.onRate,
    required this.onAmount,
    required this.onRemove,
  });

  final _MoveRow row;
  final List<Branch> branches;
  final List<BranchAccount> accounts;
  final _AccountsCache cache;
  final Decimal? available;
  final String? targetCurrency;
  final Decimal? credited;
  final bool needsRate;
  final bool canRemove;
  final ValueChanged<Branch?> onBranch;
  final ValueChanged<BranchAccount?> onAccount;
  final ValueChanged<Rate?> onRate;
  final VoidCallback onAmount;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = row.status == _RowStatus.done;
    final failed = row.status == _RowStatus.failed;
    final wide = MediaQuery.sizeOf(context).width >= FormKitStyle.dialogBreakpoint;
    final borderColor = done
        ? FormKitStyle.positive(context)
        : failed
            ? theme.colorScheme.error
            : FormKitStyle.border(context);

    final branchField = _branchSelect(
      label: 'Филиал-источник *',
      items: branches,
      value: row.branch,
      enabled: !done,
      recentKey: 'topup.source_branch',
      onChanged: onBranch,
    );
    final accountField = _accountSelect(
      label: 'Счёт списания *',
      items: accounts,
      value: row.account,
      cache: cache,
      enabled: !done && row.branch != null,
      recentKey: 'topup.source_account',
      onChanged: onAccount,
    );
    final amountField = MoneyField(
      controller: row.amount,
      currency: row.currency ?? 'USD',
      label: 'Сумма списания',
      enabled: !done && row.account != null,
      available: available,
      onChanged: (_) => onAmount(),
    );

    Widget? statusLine;
    if (done) {
      statusLine = Row(
        children: [
          Icon(AppIcons.check_circle, size: AppSpacing.iconSm, color: FormKitStyle.positive(context)),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              row.transferCode == null ? 'Перевод создан' : 'Перевод создан: ${row.transferCode}',
              style: theme.textTheme.bodySmall?.copyWith(color: FormKitStyle.positive(context)),
            ),
          ),
        ],
      );
    } else if (failed) {
      final f = row.error;
      final insufficient = f is InsufficientFundsFailure ||
          (f is Failure && f.message.toLowerCase().contains('insufficient'));
      statusLine = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(AppIcons.error_outline, size: AppSpacing.iconSm, color: theme.colorScheme.error),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              insufficient
                  ? 'Не прошёл: на счёте-источнике недостаточно средств. '
                      'Для зачисления без источника — вкладка «Ввод остатка».'
                  : 'Не прошёл: ${humanizeError(f)}',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
            ),
          ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: FormKitStyle.panel(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: branchField),
                const SizedBox(width: AppSpacing.md),
                Expanded(child: accountField),
                if (canRemove)
                  IconButton(
                    tooltip: 'Убрать источник',
                    onPressed: onRemove,
                    icon: Icon(AppIcons.remove_circle_outline, color: theme.colorScheme.error),
                  ),
              ],
            )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: branchField),
                if (canRemove)
                  IconButton(
                    tooltip: 'Убрать источник',
                    onPressed: onRemove,
                    icon: Icon(AppIcons.remove_circle_outline, color: theme.colorScheme.error),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            accountField,
          ],
          const SizedBox(height: AppSpacing.sm),
          amountField,
          if (needsRate && row.currency != null && targetCurrency != null) ...[
            const SizedBox(height: AppSpacing.sm),
            RateField(
              from: row.currency!,
              to: targetCurrency!,
              controller: row.rateCtrl,
              reference: row.ref?.rate,
              enabled: !done,
              onChanged: onRate,
            ),
            if (credited != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Зачислим ≈ ${MoneyFormat.format(credited!, targetCurrency!)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: FormKitStyle.secondaryText(context)),
                ),
              ),
          ],
          if (statusLine != null) ...[
            const SizedBox(height: AppSpacing.sm),
            statusLine,
          ],
        ],
      ),
    );
  }
}

// ─── Ввод остатка ─────────────────────────────────────────────────────────

class _OpeningBalanceTab extends StatefulWidget {
  const _OpeningBalanceTab({required this.branches, required this.cache});

  final List<Branch> branches;
  final _AccountsCache cache;

  @override
  State<_OpeningBalanceTab> createState() => _OpeningBalanceTabState();
}

class _OpeningBalanceTabState extends State<_OpeningBalanceTab> with AutomaticKeepAliveClientMixin {
  static const _quickReasons = <String>[
    'Начальный остаток',
    'Инкассация',
    'Корректировка по ревизии',
    'Взнос учредителя',
  ];

  final _formKey = GlobalKey<FormState>();
  final _amount = MoneyEditingController();
  final _reason = TextEditingController();
  final _doc = TextEditingController();

  Branch? _branch;
  BranchAccount? _account;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    _doc.dispose();
    super.dispose();
  }

  bool get _isDirty =>
      _amount.text.trim().isNotEmpty || _reason.text.trim().isNotEmpty || _doc.text.trim().isNotEmpty;

  String _description() {
    final reason = _reason.text.trim();
    final doc = _doc.text.trim();
    return doc.isEmpty ? 'Ввод остатка — $reason' : 'Ввод остатка — $reason · док. $doc';
  }

  Future<void> _submit(Branch branch) async {
    if (!validateAppForm(_formKey)) return;
    final account = _account;
    final amount = _amount.decimal;
    if (account == null || amount == null) return;

    final cache = widget.cache;
    final before = cache.balanceOf(account);
    final description = _description();
    final createdBy = context.read<AuthBloc>().state.user?.id ?? '';
    final messenger = ScaffoldMessenger.of(context);

    final done = await confirmMoneyOp(
      context,
      title: 'Зачислить на счёт?',
      summary: MoneyOpSummary(
        lines: [
          MoneySummaryLine.text('Филиал', branch.name),
          MoneySummaryLine.text('Счёт', '${account.name} · ${account.currency}'),
          MoneySummaryLine.money('Зачислим', Money(amount, account.currency), emphasis: true),
          MoneySummaryLine.text('Основание', _reason.text.trim()),
          if (_doc.text.trim().isNotEmpty) MoneySummaryLine.text('Документ', _doc.text.trim()),
        ],
        balances: [
          if (before != null)
            BalanceChange(
              label: 'Баланс счёта',
              before: Money(before, account.currency),
              after: Money(before + amount, account.currency),
            ),
        ],
        footnote: 'Деньги зачисляются без списания с другого счёта и попадут в журнал '
            'как корректировка с указанным основанием.',
      ),
      confirmLabel: 'Зачислить',
      onConfirm: () => sl<LedgerRemoteDataSource>().adjustAccountBalance(
        branchId: branch.id,
        accountId: account.id,
        amount: amount.toDouble(),
        currency: account.currency,
        type: 'credit',
        referenceType: 'adjustment',
        description: description,
        createdBy: createdBy,
      ),
    );
    if (!mounted || !done) return;
    setState(() {
      _amount.decimal = null;
      _reason.clear();
      _doc.clear();
    });
    _formKey.currentState?.reset();
    cache.refreshBalances(branch.id);
    messenger.showSnackBar(SnackBar(
      content: Text('Счёт «${account.name}» пополнен на ${MoneyFormat.format(amount, account.currency)}'),
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final branches = widget.branches;
    final branch = branches.length == 1 ? branches.first : branches.where((b) => b.id == _branch?.id).firstOrNull;
    final accounts = branch == null ? const <BranchAccount>[] : (widget.cache.accountsOf(branch.id) ?? const []);
    final account = accounts.where((a) => a.id == _account?.id).firstOrNull;
    final balance = account == null ? null : widget.cache.balanceOf(account);
    final amount = _amount.decimal;

    return AppFormLayout(
      isDirty: _isDirty,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl),
      actionBar: FormActionBar(
        primaryLabel: 'Зачислить',
        primaryIcon: AppIcons.add,
        onPrimary: branch == null && branches.isEmpty ? null : () {
          final b = branch;
          if (b == null) {
            validateAppForm(_formKey);
            return;
          }
          _submit(b);
        },
        disabledReason: branches.isEmpty ? 'Нет доступных филиалов' : null,
        secondaryLabel: 'К переводам',
        onSecondary: () => context.go('/transfers'),
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Note(
              icon: AppIcons.warning_amber,
              text: 'Зачисление без источника: остаток счёта увеличится, ни с какого счёта '
                  'не спишется. Используйте для начального остатка, инкассации или '
                  'корректировки по ревизии — основание обязательно.',
            ),
            const SizedBox(height: AppSpacing.lg),
            if (branches.length == 1)
              InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Филиал',
                  prefixIcon: Icon(AppIcons.business, size: AppSpacing.iconMd),
                ),
                child: Text(branches.first.name),
              )
            else
              _branchSelect(
                label: 'Филиал *',
                items: branches,
                value: branch,
                recentKey: 'topup.adjust_branch',
                onChanged: (b) => setState(() {
                  _branch = b;
                  _account = null;
                }),
              ),
            const SizedBox(height: AppSpacing.md),
            _accountSelect(
              label: 'Счёт *',
              items: accounts,
              value: account,
              cache: widget.cache,
              enabled: branch != null,
              recentKey: 'topup.adjust_account',
              onChanged: (a) => setState(() => _account = a),
            ),
            if (account != null && balance != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Сейчас на счёте: ${MoneyFormat.format(balance, account.currency)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: FormKitStyle.secondaryText(context)),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            MoneyField(
              controller: _amount,
              currency: account?.currency ?? 'USD',
              label: 'Сумма зачисления',
              enabled: account != null,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.md),
            ReasonField(
              controller: _reason,
              label: 'Основание',
              hint: 'Например: начальный остаток на 01.01',
              quickReasons: _quickReasons,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _doc,
              maxLength: 60,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Документ / № (необязательно)',
                hintText: 'Акт, ПКО, ведомость',
                prefixIcon: Icon(AppIcons.receipt_long, size: AppSpacing.iconMd),
              ),
            ),
            if (account != null && amount != null && amount > Decimal.zero && balance != null) ...[
              const SizedBox(height: AppSpacing.md),
              MoneyOpSummary(
                title: 'Итог',
                balances: [
                  BalanceChange(
                    label: 'Баланс счёта',
                    before: Money(balance, account.currency),
                    after: Money(balance + amount, account.currency),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
