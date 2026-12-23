import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/extensions/date_x.dart';
import 'package:ethnocount/core/utils/currency_utils.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/client.dart';
import 'package:ethnocount/domain/entities/purchase.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/domain/repositories/client_repository.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/purchases/bloc/purchase_bloc.dart';
import 'package:ethnocount/presentation/purchases/widgets/purchase_forms.dart';
import 'package:ethnocount/core/money/money.dart';

import 'package:ethnocount/core/icons/app_icons.dart';
class PurchasesPage extends StatefulWidget {
  const PurchasesPage({super.key});

  @override
  State<PurchasesPage> createState() => _PurchasesPageState();
}

class _PurchasesPageState extends State<PurchasesPage> {
  final _branchRepo = sl<BranchRepository>();
  final _clientRepo = sl<ClientRepository>();

  String _search = '';
  Purchase? _selected;
  String? _filterBranchId;
  List<Branch> _branches = [];
  List<Client> _clients = [];
  StreamSubscription<List<Branch>>? _branchSub;
  StreamSubscription<List<Client>>? _clientSub;

  @override
  void initState() {
    super.initState();
    context.read<PurchaseBloc>().add(const PurchasesLoadRequested());
    _branchSub = _branchRepo.watchBranches().listen((branches) {
      if (mounted) setState(() => _branches = branches);
    });
    _clientSub = _clientRepo.watchClients().listen((clients) {
      if (mounted) setState(() => _clients = clients);
    });
  }

  @override
  void dispose() {
    _branchSub?.cancel();
    _clientSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<PurchaseBloc, PurchaseBlocState>(
      listener: (context, state) {
        if (state.status == PurchaseBlocStatus.success) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.successMessage ?? 'Готово'),
              behavior: SnackBarBehavior.floating,
            ),
          );
          setState(() => _selected = null);
        }
        if (state.status == PurchaseBlocStatus.error) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.errorMessage ?? 'Ошибка'),
              backgroundColor: Theme.of(context).colorScheme.error,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
      builder: (context, state) {
        final filtered = state.purchases.where((p) {
          final q = _search.toLowerCase();
          final matchSearch = q.isEmpty ||
              p.description.toLowerCase().contains(q) ||
              p.transactionCode.toLowerCase().contains(q) ||
              (p.clientName?.toLowerCase().contains(q) ?? false);
          final matchBranch =
              _filterBranchId == null || p.branchId == _filterBranchId;
          return matchSearch && matchBranch;
        }).toList();

        final isLoading = state.status == PurchaseBlocStatus.loading ||
            state.status == PurchaseBlocStatus.creating;

        if (context.isDesktop) {
          return _DesktopLayout(
            purchases: filtered,
            selected: _selected,
            search: _search,
            filterBranchId: _filterBranchId,
            branches: _branches,
            clients: _clients,
            isLoading: isLoading,
            onSelect: (p) => setState(() => _selected = p),
            onSearch: (v) => setState(() => _search = v),
            onFilterBranch: (id) => setState(() => _filterBranchId = id),
          );
        }
        return _MobileLayout(
          purchases: filtered,
          branches: _branches,
          clients: _clients,
          search: _search,
          isLoading: isLoading,
          canManage: context.watch<AuthBloc>().state.user?.canManagePurchases ?? false,
          onSearch: (v) => setState(() => _search = v),
        );
      },
    );
  }
}

// ─── Desktop Layout ───

class _DesktopLayout extends StatelessWidget {
  final List<Purchase> purchases;
  final Purchase? selected;
  final String search;
  final String? filterBranchId;
  final List<Branch> branches;
  final List<Client> clients;
  final bool isLoading;
  final ValueChanged<Purchase> onSelect;
  final ValueChanged<String> onSearch;
  final ValueChanged<String?> onFilterBranch;

  const _DesktopLayout({
    required this.purchases,
    required this.selected,
    required this.search,
    required this.filterBranchId,
    required this.branches,
    required this.clients,
    required this.isLoading,
    required this.onSelect,
    required this.onSearch,
    required this.onFilterBranch,
  });

  @override
  Widget build(BuildContext context) {
    final canManage = context.watch<AuthBloc>().state.user?.canManagePurchases ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Покупки'),
        actions: [
          if (canManage)
            FilledButton.icon(
              onPressed: () => _showCreateDialog(context),
              icon: const Icon(AppIcons.add, size: 18),
              label: const Text('Новая покупка'),
            ),
          if (canManage) const SizedBox(width: AppSpacing.md),
        ],
      ),
      body: Row(
        children: [
          Expanded(
            flex: selected != null ? 6 : 10,
            child: Column(
              children: [
                _FilterBar(
                  search: search,
                  filterBranchId: filterBranchId,
                  branches: branches,
                  onSearch: onSearch,
                  onFilterBranch: onFilterBranch,
                ),
                Expanded(
                  child: isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : purchases.isEmpty
                          ? _EmptyState(
                              onCreate: canManage ? () => _showCreateDialog(context) : null)
                          : _PurchasesTable(
                              purchases: purchases,
                              selected: selected,
                              onTap: onSelect,
                            ),
                ),
              ],
            ),
          ),
          if (selected != null) ...[
            const VerticalDivider(width: 1),
            SizedBox(
              width: 380,
              child: _DetailPanel(purchase: selected!),
            ),
          ],
        ],
      ),
    );
  }

  void _showCreateDialog(BuildContext context) {
    showCreatePurchaseForm(context: context, branches: branches, clients: clients);
  }
}

// ─── Mobile Layout ───

class _MobileLayout extends StatelessWidget {
  final List<Purchase> purchases;
  final List<Branch> branches;
  final List<Client> clients;
  final String search;
  final bool isLoading;
  final bool canManage;
  final ValueChanged<String> onSearch;

  const _MobileLayout({
    required this.purchases,
    required this.branches,
    required this.clients,
    required this.search,
    required this.isLoading,
    required this.canManage,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Покупки'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.md, 0, AppSpacing.md, AppSpacing.sm),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'Поиск по описанию, коду...',
                prefixIcon: const Icon(AppIcons.search),
                filled: true,
                fillColor: Theme.of(context).colorScheme.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: onSearch,
            ),
          ),
        ),
      ),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              onPressed: () => showCreatePurchaseForm(
                context: context,
                branches: branches,
                clients: clients,
              ),
              icon: const Icon(AppIcons.add),
              label: const Text('Покупка'),
            )
          : null,
      body: isLoading && purchases.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : purchases.isEmpty
              ? _EmptyState(
                  onCreate: canManage
                      ? () => showCreatePurchaseForm(
                            context: context,
                            branches: branches,
                            clients: clients,
                          )
                      : null)
              : RefreshIndicator(
                  onRefresh: () async {
                    context
                        .read<PurchaseBloc>()
                        .add(const PurchasesLoadRequested());
                  },
                  child: ListView.separated(
                    padding: const EdgeInsets.only(bottom: 80),
                    itemCount: purchases.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final p = purchases[i];
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor:
                              AppColors.primary.withValues(alpha: 0.1),
                          // В вебе emoji-флагов нет — тогда код валюты.
                          child: CurrencyUtils.flag(p.currency).isNotEmpty
                              ? Text(
                                  CurrencyUtils.flag(p.currency),
                                  style: const TextStyle(fontSize: 18),
                                )
                              : Text(
                                  p.currency,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                        title: Text(p.description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15)),
                        subtitle: Text(p.transactionCode,
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                    fontSize: 13,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outline)),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              MoneyFormat.formatDouble(p.totalAmount, p.currency, exact: true),
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14),
                            ),
                            Text(
                              p.createdAt.historyFormatted,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontSize: 12),
                            ),
                          ],
                        ),
                        onTap: () => showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          // Лист открывается вне поддерева страницы — блок
                          // передаём явно (иначе «Изменить/Удалить» падали).
                          builder: (_) => BlocProvider<PurchaseBloc>.value(
                            value: context.read<PurchaseBloc>(),
                            child: _DetailPanel(purchase: p, inSheet: true),
                          ),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

// ─── Filter Bar ───

class _FilterBar extends StatelessWidget {
  final String search;
  final String? filterBranchId;
  final List<Branch> branches;
  final ValueChanged<String> onSearch;
  final ValueChanged<String?> onFilterBranch;

  const _FilterBar({
    required this.search,
    required this.filterBranchId,
    required this.branches,
    required this.onSearch,
    required this.onFilterBranch,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              decoration: InputDecoration(
                hintText: 'Поиск по описанию, коду, клиенту...',
                prefixIcon: const Icon(AppIcons.search, size: 20),
                filled: true,
                isDense: true,
                fillColor: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest
                    .withValues(alpha: 0.5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: onSearch,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          if (branches.isNotEmpty)
            DropdownButton<String?>(
              value: filterBranchId,
              hint: const Text('Все филиалы'),
              underline: const SizedBox(),
              borderRadius: BorderRadius.circular(10),
              items: [
                const DropdownMenuItem(
                    value: null, child: Text('Все филиалы')),
                ...branches.map(
                  (b) => DropdownMenuItem(
                      value: b.id, child: Text(b.name)),
                ),
              ],
              onChanged: onFilterBranch,
            ),
        ],
      ),
    );
  }
}

// ─── Purchases Table ───

class _PurchasesTable extends StatelessWidget {
  final List<Purchase> purchases;
  final Purchase? selected;
  final ValueChanged<Purchase> onTap;

  const _PurchasesTable({
    required this.purchases,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      child: DataTable(
        headingRowHeight: 40,
        dataRowMinHeight: 44,
        dataRowMaxHeight: 56,
        showCheckboxColumn: false,
        columns: [
          DataColumn(label: Text('Код', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
          DataColumn(label: Text('Описание', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
          DataColumn(label: Text('Сумма', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)), numeric: true),
          DataColumn(label: Text('Оплата', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
          DataColumn(label: Text('Клиент', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
          DataColumn(label: Text('Дата и время', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
        ],
        rows: purchases.map((p) {
          final isSelected = selected?.id == p.id;
          return DataRow(
            selected: isSelected,
            color: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return AppColors.primary.withValues(alpha: 0.08);
              }
              return null;
            }),
            onSelectChanged: (_) => onTap(p),
            cells: [
              DataCell(
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    p.transactionCode,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
              DataCell(
                SizedBox(
                  width: 180,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              color: theme.colorScheme.onSurface)),
                      if (p.category != null)
                        Text(p.category!,
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                                fontSize: 13)),
                    ],
                  ),
                ),
              ),
              DataCell(
                Text(
                  CurrencyUtils.withFlag(p.currency, MoneyFormat.formatDouble(p.totalAmount, p.currency, exact: true)),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              DataCell(_PaymentBreakdownChip(payments: p.payments)),
              DataCell(
                Text(p.clientName ?? '—',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      color: theme.colorScheme.onSurface,
                    )),
              ),
              DataCell(
                Text(p.createdAt.historyFormatted,
                    style: TextStyle(
                      fontSize: 14,
                      color: theme.colorScheme.onSurface,
                    )),
              ),
            ],
          );
        }).toList(),
      ),
    );
  }
}

class _PaymentBreakdownChip extends StatelessWidget {
  final List<PurchasePayment> payments;
  const _PaymentBreakdownChip({required this.payments});

  @override
  Widget build(BuildContext context) {
    if (payments.isEmpty) return const Text('—');
    return Row(
      children: payments.take(3).map((p) {
        return Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Tooltip(
            message:
                '${p.accountName}: ${MoneyFormat.formatDouble(p.amount, p.currency, exact: true)}',
            child: Chip(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              labelPadding:
                  const EdgeInsets.symmetric(horizontal: 6),
              label: Text(
                '${p.percentage.toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

// ─── Detail Panel ───

class _DetailPanel extends StatelessWidget {
  final Purchase purchase;

  /// Панель открыта нижним листом (телефон) — после изменения/удаления
  /// лист закрываем: данные в нём устарели.
  final bool inSheet;
  const _DetailPanel({required this.purchase, this.inSheet = false});

  Future<void> _showEditDialog(BuildContext context) async {
    final navigator = Navigator.of(context);
    final ok = await showEditPurchaseForm(context: context, purchase: purchase);
    if (ok && inSheet && navigator.mounted) navigator.pop();
  }

  Future<void> _showDeleteDialog(BuildContext context) async {
    final navigator = Navigator.of(context);
    final ok = await showDeletePurchaseForm(context: context, purchase: purchase);
    if (ok && inSheet && navigator.mounted) navigator.pop();
  }

  static const _colors = [
    Color(0xFF4CAF50),
    Color(0xFF2196F3),
    Color(0xFFFF9800),
    Color(0xFF9C27B0),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = context.watch<AuthBloc>().state.user;
    final canManage = user?.canManagePurchases ?? false;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Детали покупки'),
        actions: [
          if (canManage) ...[
            IconButton(
              icon: const Icon(AppIcons.edit),
              onPressed: () => _showEditDialog(context),
              tooltip: 'Изменить',
            ),
            IconButton(
              icon: const Icon(AppIcons.delete_outline),
              onPressed: () => _showDeleteDialog(context),
              tooltip: 'Удалить',
            ),
          ],
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.3)),
              ),
              child: Text(
                purchase.transactionCode,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                  color: AppColors.primary,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          _InfoRow(
            label: 'Итого',
            value:
                CurrencyUtils.withFlag(purchase.currency, MoneyFormat.formatDouble(purchase.totalAmount, purchase.currency, exact: true)),
            isHighlight: true,
          ),
          _InfoRow(label: 'Описание', value: purchase.description),
          if (purchase.category != null)
            _InfoRow(label: 'Категория', value: purchase.category!),
          _InfoRow(label: 'Филиал', value: purchase.branchId),
          if (purchase.clientName != null)
            _InfoRow(label: 'Клиент', value: purchase.clientName!),
          _InfoRow(
            label: 'Дата',
            value: purchase.createdAt.historyFormatted,
          ),
          const SizedBox(height: AppSpacing.xl),
          Text('Разбивка платежей',
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: AppSpacing.sm),
          ...purchase.payments.asMap().entries.map((entry) {
            final i = entry.key;
            final p = entry.value;
            final color = _colors[i % _colors.length];
            return Card(
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: color,
                      child: Text('${i + 1}',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.white)),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.accountName,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w500)),
                          Text(
                            MoneyFormat.formatDouble(p.amount, p.currency, exact: true),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${p.percentage.toStringAsFixed(1)}%',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: color,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SizedBox(
                          width: 80,
                          height: 6,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: p.percentage / 100,
                              backgroundColor:
                                  color.withValues(alpha: 0.2),
                              color: color,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}



class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isHighlight;

  const _InfoRow({
    required this.label,
    required this.value,
    this.isHighlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: isHighlight
                  ? Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: AppColors.primary,
                      )
                  : Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Empty State ───

class _EmptyState extends StatelessWidget {
  final VoidCallback? onCreate;
  const _EmptyState({this.onCreate});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.shopping_cart,
              size: 64,
              color: Theme.of(context).colorScheme.outlineVariant),
          const SizedBox(height: AppSpacing.md),
          Text('Покупок пока нет',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  )),
          const SizedBox(height: AppSpacing.sm),
          const Text('Нажмите «Новая покупка» чтобы добавить'),
          if (onCreate != null) ...[
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(AppIcons.add),
              label: const Text('Новая покупка'),
            ),
          ],
        ],
      ),
    );
  }
}
