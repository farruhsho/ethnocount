import 'dart:async';
import 'package:ethnocount/core/constants/field_limits.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/utils/branch_access.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/entities/user.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/data/datasources/remote/ledger_remote_ds.dart';
import 'package:ethnocount/presentation/approvals/approval_guards.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/branches/account_history.dart';
import 'package:ethnocount/presentation/branches/widgets/branches_list_pane.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';

import 'package:ethnocount/core/icons/app_icons.dart';
class BranchesPage extends StatefulWidget {
  const BranchesPage({super.key});

  @override
  State<BranchesPage> createState() => _BranchesPageState();
}

class _BranchesPageState extends State<BranchesPage> {
  final _repo = sl<BranchRepository>();
  final _ledgerDs = sl<LedgerRemoteDataSource>();
  late final StreamSubscription<List<Branch>> _sub;
  List<Branch> _branches = [];
  Branch? _selected;
  List<BranchAccount> _accounts = [];
  Map<String, double> _balances = {};
  bool _loading = true;
  StreamSubscription<List<BranchAccount>>? _accountsSub;
  StreamSubscription<Map<String, double>>? _balancesSub;

  AppUser? get _currentUser {
    try {
      return context.read<AuthBloc>().state.user;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _sub = _repo.watchBranches().listen((branches) {
      if (mounted) {
        setState(() {
          _branches = filterBranchesByAccess(branches, _currentUser);
          _loading = false;
        });
      }
    });
  }

  void _selectBranch(Branch branch) {
    setState(() => _selected = branch);
    _accountsSub?.cancel();
    _balancesSub?.cancel();
    _accountsSub = _repo.watchBranchAccounts(branch.id).listen((accs) {
      if (mounted) setState(() => _accounts = accs);
    });
    _balancesSub = _ledgerDs.watchBranchBalances(branch.id).listen((bals) {
      if (mounted) setState(() => _balances = bals);
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    _accountsSub?.cancel();
    _balancesSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // `canManage` теперь зависит от выбранного филиала: accountant может
    // управлять счетами только в assigned-филиалах (миграция 048).
    // Для верхнеуровневых действий («Добавить филиал», список) флаг
    // оставляем по creator-only — это управление БРАНЧАМИ, а не их
    // счетами.
    final canManageBranches =
        _currentUser?.canManageBranches ?? false;
    final canManageSelectedAccounts =
        _selected == null
            ? canManageBranches
            : (_currentUser?.canManageBranchAccountIn(_selected!.id) ?? false);

    if (context.isDesktop && context.isDark) {
      return _DesktopHeroLayout(
        branches: _branches,
        selected: _selected,
        accounts: _accounts,
        balances: _balances,
        loading: _loading,
        onSelect: _selectBranch,
        canManage: canManageSelectedAccounts,
        canCreateBranch: canManageBranches,
      );
    }

    return context.isDesktop
        ? _DesktopLayout(
            branches: _branches,
            selected: _selected,
            accounts: _accounts,
            balances: _balances,
            loading: _loading,
            onSelect: _selectBranch,
            canManage: canManageSelectedAccounts,
            canCreateBranch: canManageBranches,
          )
        : _MobileLayout(
            branches: _branches,
            loading: _loading,
            canManage: canManageBranches,
            canManageAccountsIn: (id) =>
                _currentUser?.canManageBranchAccountIn(id) ?? false,
          );
  }
}

// ─── Desktop ───

class _DesktopLayout extends StatelessWidget {
  const _DesktopLayout({
    required this.branches,
    required this.selected,
    required this.accounts,
    required this.balances,
    required this.loading,
    required this.onSelect,
    required this.canManage,
    required this.canCreateBranch,
  });

  final List<Branch> branches;
  final Branch? selected;
  final List<BranchAccount> accounts;
  final Map<String, double> balances;
  final bool loading;
  final ValueChanged<Branch> onSelect;

  /// Управление счетами ВЫБРАННОГО филиала: creator/director всегда,
  /// accountant — только если филиал в assignedBranchIds. См. миграцию 048.
  final bool canManage;

  /// Создание новых филиалов — только creator. accountant даже в своём
  /// филиале не может добавлять новые БРАНЧИ (только счета).
  final bool canCreateBranch;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Управление филиалами',
                        style: context.textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    Text(
                      '${branches.length} активных филиалов',
                      style: context.textTheme.bodySmall?.copyWith(
                        color: context.isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.lightTextSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (canCreateBranch)
                FilledButton.icon(
                  onPressed: () => _showCreateBranchDialog(context),
                  icon: const Icon(AppIcons.add_business),
                  label: const Text('Добавить филиал'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Branch list
                SizedBox(
                  width: 280,
                  child: _BranchList(
                    branches: branches,
                    selected: selected,
                    loading: loading,
                    onSelect: onSelect,
                  ),
                ),
                const SizedBox(width: AppSpacing.lg),
                // Branch detail
                Expanded(
                  child: selected != null
                      ? _BranchDetail(
                          branch: selected!,
                          accounts: accounts,
                          balances: balances,
                          canManage: canManage,
                        )
                      : const _EmptyDetail(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Desktop hero (dark, design-spec list pane) ───

class _DesktopHeroLayout extends StatelessWidget {
  const _DesktopHeroLayout({
    required this.branches,
    required this.selected,
    required this.accounts,
    required this.balances,
    required this.loading,
    required this.onSelect,
    required this.canManage,
    required this.canCreateBranch,
  });

  final List<Branch> branches;
  final Branch? selected;
  final List<BranchAccount> accounts;
  final Map<String, double> balances;
  final bool loading;
  final ValueChanged<Branch> onSelect;

  /// Per-branch право: управление счетами выбранного филиала.
  final bool canManage;

  /// Только creator: добавление новых филиалов.
  final bool canCreateBranch;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DashboardBloc, DashboardState>(
      builder: (context, dash) {
        // Per-branch lookups. We pull from DashboardBloc's `branchAccounts`
        // (already cached map of branchId → list of BranchAccount) and the
        // global `accountBalances` map. For the currently selected branch
        // we prefer the live `balances` already streamed into the page —
        // they're the most up-to-date when ledger entries fire.
        int accCount(String id) =>
            dash.branchAccounts[id]?.length ?? 0;
        double baseBal(Branch b) {
          final accs = dash.branchAccounts[b.id] ?? const <BranchAccount>[];
          double sum = 0;
          for (final a in accs) {
            if (a.currency != b.baseCurrency) continue;
            sum += b.id == selected?.id
                ? (balances[a.id] ?? dash.accountBalances[a.id] ?? 0)
                : (dash.accountBalances[a.id] ?? 0);
          }
          return sum;
        }

        // Warning = any account with negative balance OR reserve accounts
        // close to zero. Cheap heuristic; can be refined later.
        bool hasWarning(String id) {
          final accs = dash.branchAccounts[id] ?? const <BranchAccount>[];
          for (final a in accs) {
            final b = dash.accountBalances[a.id] ?? 0;
            if (b < 0) return true;
          }
          return false;
        }

        double totalUsd() {
          // No live FX cache here — return sum of USD accounts only as a
          // safe lower bound. KPI label still says "USD-экв." which is
          // accurate for the part we can compute synchronously.
          double sum = 0;
          for (final b in branches) {
            final accs = dash.branchAccounts[b.id] ?? const <BranchAccount>[];
            for (final a in accs) {
              if (a.currency.toUpperCase() != 'USD') continue;
              sum += (dash.accountBalances[a.id] ?? 0);
            }
          }
          return sum;
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 420,
              child: BranchesListPane(
                branches: branches,
                selectedId: selected?.id,
                onSelect: onSelect,
                accountsCount: accCount,
                balanceLookup: (id) {
                  final b = branches.firstWhere(
                    (br) => br.id == id,
                    orElse: () => selected ??
                        (branches.isNotEmpty ? branches.first : _placeholderBranch),
                  );
                  return baseBal(b);
                },
                staffLookup: (_) => 0,
                warningLookup: hasWarning,
                totalUsdEquivalent: totalUsd(),
                canCreate: canCreateBranch,
                onCreate: () => _showCreateBranchDialog(context),
              ),
            ),
            Expanded(
              child: Container(
                color: AppColors.darkBg,
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: selected != null
                    ? _BranchDetail(
                        branch: selected!,
                        accounts: accounts,
                        balances: balances,
                        canManage: canManage,
                      )
                    : const _EmptyDetail(),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Sentinel never actually used at runtime — pure type-system filler for
/// the `firstWhere(orElse:)` branch above. Required because [Branch] has
/// no const default constructor.
final _placeholderBranch = Branch(
  id: '',
  name: '',
  code: '',
  baseCurrency: 'USD',
  createdAt: DateTime.fromMillisecondsSinceEpoch(0),
);

// ─── Mobile ───

class _MobileLayout extends StatelessWidget {
  const _MobileLayout({
    required this.branches,
    required this.loading,
    required this.canManage,
    required this.canManageAccountsIn,
  });
  final List<Branch> branches;
  final bool loading;

  /// Создание новых филиалов: creator-only.
  final bool canManage;

  /// Per-branch право на счета: для accountant возвращает true только
  /// если его assigned_branch_ids содержит этот id.
  final bool Function(String branchId) canManageAccountsIn;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Филиалы')),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              onPressed: () => _showCreateBranchDialog(context),
              icon: const Icon(AppIcons.add_business),
              label: const Text('Добавить'),
            )
          : null,
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 80),
              itemCount: branches.length,
              itemBuilder: (context, i) {
                final branch = branches[i];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: AppColors.primary.withValues(alpha: 0.1),
                    child: Text(
                      branch.code.substring(0, branch.code.length.clamp(0, 2)),
                      style: TextStyle(
                          fontSize: 12,
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700),
                    ),
                  ),
                  title: Text(branch.name,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(branch.baseCurrency),
                  trailing: const Icon(AppIcons.chevron_right),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => _BranchDetailScreen(
                          branch: branch,
                          canManage: canManageAccountsIn(branch.id),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}

/// Mobile: full-screen branch detail with accounts. Reuses the same flexible
/// `_AccountCard` grid as desktop so creator gets edit/archive actions and
/// accountant sees full card data without горизонтального скролла таблицы.
class _BranchDetailScreen extends StatefulWidget {
  const _BranchDetailScreen({required this.branch, required this.canManage});
  final Branch branch;
  final bool canManage;

  @override
  State<_BranchDetailScreen> createState() => _BranchDetailScreenState();
}

class _BranchDetailScreenState extends State<_BranchDetailScreen> {
  final _repo = sl<BranchRepository>();
  final _ledgerDs = sl<LedgerRemoteDataSource>();
  List<BranchAccount> _accounts = [];
  Map<String, double> _balances = {};
  StreamSubscription<List<BranchAccount>>? _accSub;
  StreamSubscription<Map<String, double>>? _balSub;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _accSub = _repo.watchBranchAccounts(widget.branch.id).listen(
      (accs) {
        if (mounted) {
          setState(() {
            _accounts = accs;
            _loading = false;
          });
        }
      },
      onError: (_) {
        // Если стрим упал (RLS/сеть) — не зависаем на вечном спиннере.
        if (mounted) setState(() => _loading = false);
      },
    );
    _balSub = _ledgerDs.watchBranchBalances(widget.branch.id).listen((bals) {
      if (mounted) setState(() => _balances = bals);
    });
    // Страховка: если стрим за 5 секунд не отдал ни одного события (плохой
    // канал realtime / медленный ответ), снимаем спиннер и показываем
    // «Нет счетов».  Иначе мобильный пользователь видит бесконечную
    // загрузку и не понимает, почему «не вижу счета данные».
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted && _loading) setState(() => _loading = false);
    });
  }

  @override
  void dispose() {
    _accSub?.cancel();
    _balSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final branch = widget.branch;
    final canManage = widget.canManage;

    return Scaffold(
      appBar: AppBar(
        title: Text(branch.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (canManage)
            IconButton(
              icon: const Icon(AppIcons.edit),
              onPressed: () => _showEditBranchDialog(context, branch),
              tooltip: 'Изменить филиал',
            ),
        ],
      ),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              onPressed: () => _showAddAccountDialog(context, branch),
              icon: const Icon(AppIcons.add),
              label: const Text('Счёт'),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md, AppSpacing.md, AppSpacing.md, 80),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Базовая валюта: ${branch.baseCurrency}',
                      style: context.textTheme.bodySmall?.copyWith(
                        color: context.isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.lightTextSecondary,
                      )),
                  const SizedBox(height: AppSpacing.md),
                  Text('Счета филиала',
                      style: context.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: AppSpacing.sm),
                  if (_accounts.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(AppIcons.account_balance,
                                size: 48,
                                color: context.isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.lightTextSecondary),
                            const SizedBox(height: AppSpacing.sm),
                            const Text('Нет счетов'),
                          ],
                        ),
                      ),
                    )
                  else
                    LayoutBuilder(builder: (ctx, c) {
                      // На телефоне (узкое окно) — одна колонка во всю ширину.
                      // На планшете — 2 колонки.
                      const target = 320.0;
                      final cols =
                          (c.maxWidth / target).floor().clamp(1, 3);
                      final cardWidth = (c.maxWidth -
                              (cols - 1) * AppSpacing.md) /
                          cols;
                      return Wrap(
                        spacing: AppSpacing.md,
                        runSpacing: AppSpacing.md,
                        children: [
                          for (final acc in _accounts)
                            SizedBox(
                              width: cardWidth,
                              child: _AccountCard(
                                account: acc,
                                balance: _balances[acc.id] ?? 0.0,
                                canManage: canManage,
                                onEdit: () => _showEditAccountDialog(
                                    context, branch, acc),
                                onArchive: () =>
                                    _confirmArchiveAccount(context, acc),
                              ),
                            ),
                        ],
                      );
                    }),
                ],
              ),
            ),
    );
  }
}

// ─── Branch List (Desktop sidebar) ───

class _BranchList extends StatelessWidget {
  const _BranchList({
    required this.branches,
    required this.selected,
    required this.loading,
    required this.onSelect,
  });
  final List<Branch> branches;
  final Branch? selected;
  final bool loading;
  final ValueChanged<Branch> onSelect;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.2),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.md),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Text('Список филиалов',
                style: context.textTheme.labelLarge
                    ?.copyWith(fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.separated(
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemCount: branches.length,
                    itemBuilder: (context, i) {
                      final branch = branches[i];
                      final isSelected = selected?.id == branch.id;
                      return ListTile(
                        selected: isSelected,
                        selectedTileColor:
                            AppColors.primary.withValues(alpha: 0.08),
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundColor: isSelected
                              ? AppColors.primary
                              : AppColors.primary.withValues(alpha: 0.1),
                          child: Text(
                            branch.code
                                .substring(0, branch.code.length.clamp(0, 2)),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color:
                                  isSelected ? Colors.white : AppColors.primary,
                            ),
                          ),
                        ),
                        title: Text(branch.name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w500)),
                        subtitle: Text(branch.baseCurrency),
                        onTap: () => onSelect(branch),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ─── Branch Detail ───

class _BranchDetail extends StatelessWidget {
  const _BranchDetail({
    required this.branch,
    required this.accounts,
    required this.balances,
    this.canManage = false,
  });
  final Branch branch;
  final List<BranchAccount> accounts;
  final Map<String, double> balances;
  final bool canManage;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.2),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Branch header
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: Text(
                      branch.code
                          .substring(0, branch.code.length.clamp(0, 3)),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(branch.name,
                          style: context.textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                      Text('Базовая валюта: ${branch.baseCurrency}',
                          style: context.textTheme.bodyMedium),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                              color: Colors.green, shape: BoxShape.circle)),
                      const SizedBox(width: 6),
                      const Text('Активен',
                          style: TextStyle(
                              color: Colors.green, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                if (canManage)
                  OutlinedButton.icon(
                    onPressed: () =>
                        _showEditBranchDialog(context, branch),
                    icon: const Icon(AppIcons.edit, size: 18),
                    label: const Text('Изменить филиал'),
                  ),
                const SizedBox(width: AppSpacing.sm),
                OutlinedButton.icon(
                  onPressed: () =>
                      _showAddAccountDialog(context, branch),
                  icon: const Icon(AppIcons.add, size: 18),
                  label: const Text('Добавить счёт'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            const Divider(),
            const SizedBox(height: AppSpacing.md),

            // Accounts grid — flexible cards with full details
            Text('Счета филиала',
                style: context.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: AppSpacing.sm),
            Expanded(
              child: accounts.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.account_balance,
                              size: 40,
                              color: context.isDark
                                  ? AppColors.darkTextSecondary
                                  : AppColors.lightTextSecondary),
                          const SizedBox(height: AppSpacing.sm),
                          const Text('Нет счетов'),
                        ],
                      ),
                    )
                  : LayoutBuilder(
                      builder: (ctx, constraints) {
                        // Карточки шириной ~340px; помещаем по ширине,
                        // оставшееся пространство равномерно распределяет Wrap.
                        const target = 340.0;
                        final cols = (constraints.maxWidth / target)
                            .floor()
                            .clamp(1, 4);
                        final cardWidth =
                            (constraints.maxWidth - (cols - 1) * AppSpacing.md) /
                                cols;
                        return SingleChildScrollView(
                          child: Wrap(
                            spacing: AppSpacing.md,
                            runSpacing: AppSpacing.md,
                            children: [
                              for (final acc in accounts)
                                SizedBox(
                                  width: cardWidth,
                                  child: _AccountCard(
                                    account: acc,
                                    balance: balances[acc.id] ?? 0.0,
                                    canManage: canManage,
                                    onEdit: () => _showEditAccountDialog(
                                        context, branch, acc),
                                    onArchive: () => _confirmArchiveAccount(
                                        context, acc),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Гибкая карточка счёта: вся информация про карту (номер, держатель, банк,
/// expiry, заметки) на одном экране. Ширина задаётся снаружи (через Wrap +
/// LayoutBuilder), высота — по содержимому. Бухгалтер видит только данные;
/// у creator справа в шапке появляются кнопки edit / archive.
class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.account,
    required this.balance,
    required this.canManage,
    required this.onEdit,
    required this.onArchive,
  });

  final BranchAccount account;
  final double balance;
  final bool canManage;
  final VoidCallback onEdit;
  final VoidCallback onArchive;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final secondary = isDark
        ? AppColors.darkTextSecondary
        : AppColors.lightTextSecondary;
    final balColor = balance > 0
        ? Colors.green
        : (balance < 0 ? Colors.red : null);

    // SEC: показываем только маскированный last4 ('•••• 1234'). Полный PAN
    // (account.cardNumber) сервер уже не отдаёт; даже если он попал в модель,
    // не выводим его в UI.
    final cardNumberLine = account.cardMasked;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(
          color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.18),
        ),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header: name + type badge + actions
          Row(
            children: [
              Expanded(
                child: Text(
                  account.name,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              _AccountTypeBadge(type: account.type),
              if (canManage) ...[
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(AppIcons.edit, size: 18),
                  onPressed: onEdit,
                  tooltip: 'Изменить',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
                IconButton(
                  icon: Icon(
                    account.archivedAt != null
                        ? AppIcons.unarchive
                        : AppIcons.archive,
                    size: 18,
                  ),
                  color: account.archivedAt != null ? Colors.teal : Colors.red,
                  onPressed: onArchive,
                  tooltip:
                      account.archivedAt != null ? 'Восстановить' : 'Удалить',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),

          // Balance + currency + status
          Row(
            children: [
              Text(
                '${balance.toStringAsFixed(2)} ${account.currency}',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: balColor ?? Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (account.isActive ? Colors.green : Colors.red)
                      .withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  account.isActive ? 'Активен' : 'Неактивен',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: account.isActive ? Colors.green : Colors.red,
                  ),
                ),
              ),
            ],
          ),

          // Card-specific fields (if present)
          if (cardNumberLine != null ||
              account.cardholderName != null ||
              account.bankName != null ||
              account.expiryFormatted != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest
                    .withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (cardNumberLine != null)
                    _AccountField(
                      icon: AppIcons.credit_card,
                      label: 'Номер карты',
                      value: cardNumberLine,
                      mono: true,
                    ),
                  if (account.cardholderName != null &&
                      account.cardholderName!.isNotEmpty)
                    _AccountField(
                      icon: AppIcons.person_outline,
                      label: 'Держатель',
                      value: account.cardholderName!,
                    ),
                  if (account.bankName != null &&
                      account.bankName!.isNotEmpty)
                    _AccountField(
                      icon: AppIcons.account_balance,
                      label: 'Банк',
                      value: account.bankName!,
                    ),
                  if (account.expiryFormatted != null)
                    _AccountField(
                      icon: AppIcons.calendar_today,
                      label: 'Срок',
                      value: account.expiryFormatted!,
                    ),
                ],
              ),
            ),
          ],

          if (account.notes != null && account.notes!.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(AppIcons.notes, size: 14, color: secondary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    account.notes!.trim(),
                    style: TextStyle(
                        fontSize: 12,
                        color: secondary,
                        fontStyle: FontStyle.italic,
                        height: 1.35),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AccountField extends StatelessWidget {
  const _AccountField({
    required this.icon,
    required this.label,
    required this.value,
    this.mono = false,
  });
  final IconData icon;
  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final secondary = context.isDark
        ? AppColors.darkTextSecondary
        : AppColors.lightTextSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(icon, size: 14, color: secondary),
          const SizedBox(width: 6),
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: secondary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                fontFamily: mono ? 'JetBrains Mono' : null,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _confirmArchiveAccount(
    BuildContext context, BranchAccount account) async {
  final isArchived = account.archivedAt != null;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      title: Row(
        children: [
          Icon(
            isArchived ? AppIcons.unarchive : AppIcons.warning_amber,
            color: isArchived ? Colors.teal : Colors.red,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(isArchived ? 'Восстановить счёт?' : 'Удалить счёт?'),
          ),
        ],
      ),
      content: Text(isArchived
          ? '${account.name} снова станет активным.'
          : '${account.name} будет архивирован. Историю операций это не затронет, но новые проводки в этот счёт будут невозможны.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(false),
          child: const Text('Отмена'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: isArchived ? Colors.teal : Colors.red,
          ),
          onPressed: () => Navigator.of(dialogCtx).pop(true),
          icon: Icon(isArchived
              ? AppIcons.unarchive
              : AppIcons.delete_forever),
          label: Text(isArchived ? 'Восстановить' : 'Удалить'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  // Архивация — деструктивная операция; accountant отправляет заявку
  // директору, creator/director делает напрямую. Восстановление из
  // архива (isArchived=true → archive=false) проходит без согласования —
  // это безопасное действие, и держать его в очереди излишне.
  if (!isArchived) {
    final go = await context.guardArchiveBranchAccount(account);
    if (!go || !context.mounted) return;
  }

  final messenger = ScaffoldMessenger.of(context);
  final result = await sl<BranchRepository>().archiveBranchAccount(
    accountId: account.id,
    archive: !isArchived,
  );
  if (!context.mounted) return;
  result.fold(
    (failure) => messenger.showSnackBar(
      SnackBar(
        content: Text(humanizeError(failure)),
        backgroundColor: Theme.of(context).colorScheme.error,
        behavior: SnackBarBehavior.floating,
      ),
    ),
    (_) => messenger.showSnackBar(
      SnackBar(
        content: Text(
            isArchived ? '${account.name} восстановлен' : '${account.name} удалён'),
        behavior: SnackBarBehavior.floating,
      ),
    ),
  );
}

class _AccountTypeBadge extends StatelessWidget {
  const _AccountTypeBadge({required this.type});
  final AccountType type;

  static const _colors = {
    AccountType.cash: Colors.green,
    AccountType.card: Colors.blue,
    AccountType.reserve: Colors.orange,
    AccountType.transit: Colors.purple,
  };

  @override
  Widget build(BuildContext context) {
    final color = _colors[type] ?? Colors.grey;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        type.displayName,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _EmptyDetail extends StatelessWidget {
  const _EmptyDetail();

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.2),
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.business,
                size: 48,
                color: context.isDark
                    ? AppColors.darkTextSecondary
                    : AppColors.lightTextSecondary),
            const SizedBox(height: AppSpacing.md),
            Text('Выберите филиал',
                style: context.textTheme.bodyLarge?.copyWith(
                  color: context.isDark
                      ? AppColors.darkTextSecondary
                      : AppColors.lightTextSecondary,
                )),
          ],
        ),
      ),
    );
  }
}

// ─── Dialogs ───

void _showCreateBranchDialog(BuildContext context) {
  showDialog(
    context: context,
    builder: (_) => const _CreateBranchDialog(),
  );
}

class _CreateBranchDialog extends StatefulWidget {
  const _CreateBranchDialog();

  @override
  State<_CreateBranchDialog> createState() => _CreateBranchDialogState();
}

class _CreateBranchDialogState extends State<_CreateBranchDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  String _currency = 'USD';
  bool _loading = false;
  Object? _error;
  // null означает «без ограничений» (=все валюты).
  Set<String>? _supportedCurrencies;

  static const _currencies = ['USD', 'USDT', 'EUR', 'RUB', 'UZS', 'AED', 'CNY', 'KZT', 'KGS', 'TJS', 'TRY'];

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(AppIcons.add_business),
          SizedBox(width: 8),
          Text('Новый филиал'),
        ],
      ),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                maxLength: FieldLimits.entityName,
                buildCounter: FieldLimits.noCounter,
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Название филиала *',
                  border: OutlineInputBorder(),
                  hintText: 'Москва',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Введите название' : null,
              ),
              const SizedBox(height: AppSpacing.sm),
              TextFormField(
                controller: _codeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Код филиала *',
                  border: OutlineInputBorder(),
                  hintText: 'MSK',
                ),
                textCapitalization: TextCapitalization.characters,
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Введите код' : null,
              ),
              const SizedBox(height: AppSpacing.sm),
              DropdownButtonFormField<String>(
                key: ValueKey('branch-curr-$_currency'),
                initialValue: _currency,
                decoration: const InputDecoration(
                  labelText: 'Базовая валюта *',
                  border: OutlineInputBorder(),
                ),
                items: _currencies
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) {
                  setState(() {
                    _currency = v ?? 'USD';
                    _supportedCurrencies?.add(_currency);
                  });
                },
              ),
              const SizedBox(height: AppSpacing.md),
              _SupportedCurrenciesPicker(
                allCurrencies: _currencies,
                baseCurrency: _currency,
                value: _supportedCurrencies,
                onChanged: (v) => setState(() => _supportedCurrencies = v),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                FormErrorBanner(
                  error: _error,
                  title: 'Филиал не создан',
                  onRetry: _submit,
                  onDismiss: () => setState(() => _error = null),
                ),
              ],
            ],
          ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton.icon(
          onPressed: _loading ? null : _submit,
          icon: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(AppIcons.check),
          label: const Text('Создать'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = sl<BranchRepository>();
    final selected = _supportedCurrencies;
    final result = await repo.createBranch(
      name: _nameCtrl.text.trim(),
      code: _codeCtrl.text.trim().toUpperCase(),
      baseCurrency: _currency,
      supportedCurrencies: selected == null
          ? null
          : (selected.toList()..sort()),
    );
    if (!mounted) return;
    setState(() => _loading = false);
    result.fold(
      (failure) => setState(() => _error = failure),
      (_) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Филиал создан'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      },
    );
  }
}

void _showEditBranchDialog(BuildContext context, Branch branch) {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => _EditBranchDialog(branch: branch),
  );
}

class _EditBranchDialog extends StatefulWidget {
  const _EditBranchDialog({required this.branch});
  final Branch branch;

  @override
  State<_EditBranchDialog> createState() => _EditBranchDialogState();
}

class _EditBranchDialogState extends State<_EditBranchDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _codeCtrl;
  late final TextEditingController _reasonCtrl;
  late String _currency;
  late final String _originalCode;
  late Set<String>? _supportedCurrencies;
  late final List<String>? _originalSupported;
  bool _loading = false;
  Object? _error;

  static const _currencies = [
    'USD', 'USDT', 'EUR', 'RUB', 'UZS', 'AED', 'CNY', 'KZT', 'KGS', 'TJS', 'TRY',
  ];

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.branch.name);
    _codeCtrl = TextEditingController(text: widget.branch.code);
    _reasonCtrl = TextEditingController();
    _currency = widget.branch.baseCurrency;
    _originalCode = widget.branch.code;
    final s = widget.branch.supportedCurrencies;
    _supportedCurrencies = s == null ? null : Set<String>.from(s);
    _originalSupported = s == null ? null : (List<String>.from(s)..sort());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  bool get _codeChanged =>
      _codeCtrl.text.trim().toUpperCase() != _originalCode.trim().toUpperCase();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(AppIcons.edit),
          SizedBox(width: 8),
          Text('Изменить филиал'),
        ],
      ),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  maxLength: FieldLimits.entityName,
                  buildCounter: FieldLimits.noCounter,
                  controller: _nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Название филиала *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Введите название'
                      : null,
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  controller: _codeCtrl,
                  decoration: InputDecoration(
                    labelText: 'Код филиала *',
                    border: const OutlineInputBorder(),
                    helperText: _codeChanged
                        ? 'Изменение кода будет записано в историю'
                        : 'Используется в номерах транзакций (ELX-...)',
                    helperMaxLines: 2,
                  ),
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (_) => setState(() {}),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Введите код'
                      : null,
                ),
                if (_codeChanged) ...[
                  const SizedBox(height: AppSpacing.sm),
                  // F6: смена кода — только с причиной (история кодов + аудит).
                  ReasonField(
                    controller: _reasonCtrl,
                    label: 'Причина изменения кода *',
                    hint: 'Например: переименование региона',
                    quickReasons: const [
                      'Ошибка в коде',
                      'Переименование филиала',
                      'Унификация кодов',
                    ],
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),
                DropdownButtonFormField<String>(
                  key: ValueKey('edit-branch-curr-$_currency'),
                  initialValue: _currency,
                  decoration: const InputDecoration(
                    labelText: 'Базовая валюта *',
                    border: OutlineInputBorder(),
                  ),
                  items: _currencies
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) => setState(() {
                    _currency = v ?? _currency;
                    _supportedCurrencies?.add(_currency);
                  }),
                ),
                const SizedBox(height: AppSpacing.md),
                _SupportedCurrenciesPicker(
                  allCurrencies: _currencies,
                  baseCurrency: _currency,
                  value: _supportedCurrencies,
                  onChanged: (v) => setState(() => _supportedCurrencies = v),
                ),
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  FormErrorBanner(
                    error: _error,
                    title: 'Филиал не сохранён',
                    onRetry: _submit,
                    onDismiss: () => setState(() => _error = null),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton.icon(
          onPressed: _loading ? null : _submit,
          icon: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(AppIcons.check),
          label: const Text('Сохранить'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    final repo = sl<BranchRepository>();
    final newCode = _codeCtrl.text.trim().toUpperCase();
    final newName = _nameCtrl.text.trim();

    final newSupported = _supportedCurrencies == null
        ? null
        : (_supportedCurrencies!.toList()..sort());
    final supportedChanged = !_listsEqual(newSupported, _originalSupported);

    final result = await repo.updateBranch(
      branchId: widget.branch.id,
      name: newName != widget.branch.name ? newName : null,
      code: newCode != widget.branch.code ? newCode : null,
      baseCurrency:
          _currency != widget.branch.baseCurrency ? _currency : null,
      // supportedCurrencies: null = не трогать; пустой [] = сбросить;
      // непустой массив = заменить полностью.
      supportedCurrencies: supportedChanged ? (newSupported ?? const <String>[]) : null,
      codeChangeReason: _codeChanged ? _reasonCtrl.text.trim() : null,
    );

    if (!mounted) return;
    setState(() => _loading = false);
    result.fold(
      (failure) => setState(() => _error = failure),
      (_) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Филиал обновлён'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      },
    );
  }
}

void _showAddAccountDialog(BuildContext context, Branch branch) {
  showDialog(
    context: context,
    builder: (_) => _AddAccountDialog(branch: branch),
  );
}

void _showEditAccountDialog(
    BuildContext context, Branch branch, BranchAccount account) {
  showDialog(
    context: context,
    builder: (_) => _EditAccountDialog(branch: branch, account: account),
  );
}

class _EditAccountDialog extends StatefulWidget {
  const _EditAccountDialog({required this.branch, required this.account});
  final Branch branch;
  final BranchAccount account;

  @override
  State<_EditAccountDialog> createState() => _EditAccountDialogState();
}

class _EditAccountDialogState extends State<_EditAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late AccountType _type;
  late String _currency;
  bool _loading = false;
  Object? _error;

  /// F6: после первой операции валюта и тип счёта не меняются.
  /// Пока проверяем или если проверить не удалось — тоже заблокированы.
  bool _opsChecked = false;
  bool? _hasOps;

  bool get _lockCurrencyAndType => !_opsChecked || _hasOps != false;

  static const _currencies = ['USD', 'USDT', 'UZS', 'RUB', 'EUR', 'TRY', 'AED', 'CNY', 'KZT', 'KGS', 'TJS'];

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.account.name);
    _type = widget.account.type;
    _currency = widget.account.currency;
    accountHasOperations(
      branchId: widget.branch.id,
      accountId: widget.account.id,
    ).then((has) {
      if (!mounted) return;
      setState(() {
        _opsChecked = true;
        _hasOps = has;
      });
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    final locked = _hasOps != false;
    final type = locked ? widget.account.type : _type;
    final currency = locked ? widget.account.currency : _currency;
    setState(() {
      _loading = true;
      _error = null;
    });
    // Правка счёта: accountant отправляет заявку директору, creator/director
    // правит напрямую (правило [[project-director-approval]]). Без этого гварда
    // редактирование счёта обходило согласование (archive был защищён, update — нет).
    final go = await context.guardUpdateBranchAccount(
      widget.account,
      name: _nameCtrl.text.trim(),
      type: type,
      currency: currency,
    );
    if (!mounted) return;
    if (!go) {
      setState(() => _loading = false);
      Navigator.of(context).pop();
      return;
    }
    final repo = sl<BranchRepository>();
    final result = await repo.updateBranchAccount(
      accountId: widget.account.id,
      name: _nameCtrl.text.trim(),
      type: type,
      currency: currency,
    );
    if (!mounted) return;
    setState(() => _loading = false);
    result.fold(
      (failure) => setState(() => _error = failure),
      (_) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Счёт обновлён'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Изменить счёт'),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                maxLength: FieldLimits.entityName,
                buildCounter: FieldLimits.noCounter,
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Название',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Введите название' : null,
              ),
              const SizedBox(height: AppSpacing.sm),
              DropdownButtonFormField<AccountType>(
                key: ValueKey('br-edit-acc-type-$_type-$_lockCurrencyAndType'),
                initialValue: _type,
                decoration: InputDecoration(
                  labelText: 'Тип счёта',
                  border: const OutlineInputBorder(),
                  suffixIcon: _lockCurrencyAndType
                      ? const Icon(AppIcons.lock_outline, size: 18)
                      : null,
                ),
                items: AccountType.values
                    .map((t) => DropdownMenuItem(
                        value: t, child: Text(t.displayName)))
                    .toList(),
                onChanged: _lockCurrencyAndType
                    ? null
                    : (v) => setState(() => _type = v ?? _type),
              ),
              const SizedBox(height: AppSpacing.sm),
              DropdownButtonFormField<String>(
                key: ValueKey(
                    'br-edit-acc-curr-$_currency-$_lockCurrencyAndType'),
                initialValue:
                    _currencies.contains(_currency) ? _currency : null,
                hint: Text(_currency),
                decoration: InputDecoration(
                  labelText: 'Валюта',
                  border: const OutlineInputBorder(),
                  suffixIcon: _lockCurrencyAndType
                      ? const Icon(AppIcons.lock_outline, size: 18)
                      : null,
                  helperText: !_opsChecked
                      ? 'Проверяем историю счёта…'
                      : (_hasOps != false ? accountLockHint(_hasOps) : null),
                  helperMaxLines: 3,
                ),
                items: _currencies
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: _lockCurrencyAndType
                    ? null
                    : (v) => setState(() => _currency = v ?? _currency),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                FormErrorBanner(
                  error: _error,
                  title: 'Счёт не сохранён',
                  onDismiss: () => setState(() => _error = null),
                ),
              ],
            ],
          ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: _loading ? null : _submit,
          child: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Text('Сохранить'),
        ),
      ],
    );
  }
}

class _AddAccountDialog extends StatefulWidget {
  const _AddAccountDialog({required this.branch});
  final Branch branch;

  @override
  State<_AddAccountDialog> createState() => _AddAccountDialogState();
}

class _AddAccountDialogState extends State<_AddAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  AccountType _type = AccountType.cash;
  String _currency = 'USD';
  bool _loading = false;
  Object? _error;

  // KGS/TRY добавлены (F14): без них dropdown падал по assert, если базовая
  // валюта филиала = KGS/TRY (initState ставит _currency = baseCurrency).
  static const _currencies = ['USD', 'USDT', 'EUR', 'RUB', 'UZS', 'AED', 'CNY', 'KZT', 'KGS', 'TJS', 'TRY'];

  @override
  void initState() {
    super.initState();
    _currency = widget.branch.baseCurrency;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Новый счёт — ${widget.branch.name}'),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                maxLength: FieldLimits.entityName,
                buildCounter: FieldLimits.noCounter,
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Название счёта *',
                  border: OutlineInputBorder(),
                  hintText: 'Касса USD',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Введите название' : null,
              ),
              const SizedBox(height: AppSpacing.sm),
              DropdownButtonFormField<AccountType>(
                key: ValueKey('acc-type-$_type'),
                initialValue: _type,
                decoration: const InputDecoration(
                  labelText: 'Тип счёта',
                  border: OutlineInputBorder(),
                ),
                items: AccountType.values
                    .map((t) =>
                        DropdownMenuItem(value: t, child: Text(t.displayName)))
                    .toList(),
                onChanged: (v) => setState(() => _type = v ?? AccountType.cash),
              ),
              const SizedBox(height: AppSpacing.sm),
              DropdownButtonFormField<String>(
                key: ValueKey('acc-curr-$_currency'),
                initialValue: _currency,
                decoration: const InputDecoration(
                  labelText: 'Валюта',
                  border: OutlineInputBorder(),
                ),
                items: _currencies
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setState(() => _currency = v ?? 'USD'),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                FormErrorBanner(
                  error: _error,
                  title: 'Счёт не создан',
                  onRetry: _submit,
                  onDismiss: () => setState(() => _error = null),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: _loading ? null : _submit,
          child: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Text('Добавить'),
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!validateAppForm(_formKey)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = sl<BranchRepository>();
    final result = await repo.createBranchAccount(
      branchId: widget.branch.id,
      name: _nameCtrl.text.trim(),
      type: _type,
      currency: _currency,
    );
    if (!mounted) return;
    setState(() => _loading = false);
    result.fold(
      (failure) => setState(() => _error = failure),
      (_) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Счёт добавлен'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      },
    );
  }
}

bool _listsEqual(List<String>? a, List<String>? b) {
  if (a == null && b == null) return true;
  if (a == null || b == null) return false;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Чипы выбора валют, поддерживаемых филиалом. `value == null` — «все валюты»
/// (галка снята). Базовая валюта всегда включена и не может быть отключена.
class _SupportedCurrenciesPicker extends StatelessWidget {
  const _SupportedCurrenciesPicker({
    required this.allCurrencies,
    required this.baseCurrency,
    required this.value,
    required this.onChanged,
  });

  final List<String> allCurrencies;
  final String baseCurrency;
  final Set<String>? value;
  final ValueChanged<Set<String>?> onChanged;

  @override
  Widget build(BuildContext context) {
    final isLimited = value != null;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Ограничить валюты филиала'),
          subtitle: Text(
            isLimited
                ? 'Видны только выбранные валюты в переводах и счетах'
                : 'Все валюты системы доступны филиалу',
            style: const TextStyle(fontSize: 11),
          ),
          value: isLimited,
          onChanged: (v) {
            if (v) {
              onChanged({baseCurrency});
            } else {
              onChanged(null);
            }
          },
        ),
        if (isLimited) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: allCurrencies.map((c) {
              final selected = value!.contains(c);
              final isBase = c == baseCurrency;
              return FilterChip(
                label: Text(c),
                selected: selected,
                showCheckmark: false,
                avatar: isBase
                    ? Icon(AppIcons.star,
                        size: 14, color: theme.colorScheme.primary)
                    : null,
                onSelected: isBase
                    ? null
                    : (v) {
                        final next = Set<String>.from(value!);
                        if (v) {
                          next.add(c);
                        } else {
                          next.remove(c);
                        }
                        onChanged(next);
                      },
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          Text(
            'Базовая валюта (★) обязательна — её нельзя снять',
            style: TextStyle(
              fontSize: 11,
              fontStyle: FontStyle.italic,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}
