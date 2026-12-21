import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:trina_grid/trina_grid.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/extensions/date_x.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/entities/transfer.dart';
import 'package:ethnocount/domain/entities/user.dart';
import 'package:ethnocount/data/datasources/remote/user_remote_ds.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/domain/repositories/transfer_repository.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/transfers/bloc/transfer_bloc.dart';
import 'package:ethnocount/presentation/common/widgets/desktop_data_grid.dart';
import 'package:ethnocount/presentation/transfers/widgets/edit_transfer_dialog.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_money_actions.dart';
import 'package:ethnocount/domain/services/transfer_quote.dart';
import 'package:ethnocount/core/money/money.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_status_chip.dart' show TransferStatusChip;
import 'package:ethnocount/core/utils/branch_access.dart';

import 'package:ethnocount/core/icons/app_icons.dart';
/// Экран принятых переводов: toDelivery + withCourier + delivered.
class AcceptedTransfersPage extends StatefulWidget {
  const AcceptedTransfersPage({super.key});

  @override
  State<AcceptedTransfersPage> createState() => _AcceptedTransfersPageState();
}

class _AcceptedTransfersPageState extends State<AcceptedTransfersPage> {
  String? _branchFilter;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    context.read<TransferBloc>().add(TransfersLoadRequested(
          branchId: _branchFilter,
          statusFilter: null,
          startDate: null,
          endDate: null,
        ));
  }

  @override
  Widget build(BuildContext context) {
    final user = context.select<AuthBloc, dynamic>((b) => b.state.user);
    final allBranches = context.select<DashboardBloc, List<Branch>>(
      (bloc) => bloc.state.branches,
    );
    final branchAccounts = context.select<DashboardBloc, Map<String, List<BranchAccount>>>(
      (bloc) => bloc.state.branchAccounts,
    );
    final branches = filterBranchesByAccess(allBranches, user);
    final state = context.watch<TransferBloc>().state;
    final transfers = state.transfers
        .where((t) => t.isToDelivery || t.isWithCourier || t.isDelivered)
        .toList();

    return BlocListener<TransferBloc, TransferBlocState>(
      listenWhen: (prev, curr) =>
          prev.status != curr.status &&
          curr.status == TransferBlocStatus.success,
      listener: (context, _) => _load(),
      child: Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(AppIcons.check_circle_outline, size: 28, color: AppColors.success),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        'Принятые переводы',
                        style: context.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      if (branches.isNotEmpty)
                        DropdownButton<String>(
                          value: _branchFilter,
                          hint: const Text('Все филиалы'),
                          items: [
                            const DropdownMenuItem(value: null, child: Text('Все филиалы')),
                            ...branches.map((b) => DropdownMenuItem(
                                  value: b.id,
                                  child: Text(b.name),
                                )),
                          ],
                          onChanged: (v) {
                            setState(() {
                              _branchFilter = v;
                              _load();
                            });
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Принятые и выданные переводы • курс • налом / по карте',
                    style: TextStyle(
                      fontSize: 13,
                      color: context.isDark
                          ? AppColors.darkTextSecondary
                          : AppColors.lightTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (state.status == TransferBlocStatus.loading && transfers.isEmpty)
            const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            )
          else if (transfers.isEmpty)
            SliverFillRemaining(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      AppIcons.inbox,
                      size: 64,
                      color: context.isDark
                          ? AppColors.darkTextTertiary
                          : AppColors.lightTextTertiary,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Нет принятых переводов',
                      style: TextStyle(
                        color: context.isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.lightTextSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (context.isDesktop)
            SliverFillRemaining(
              hasScrollBody: true,
              child: Builder(
                builder: (ctx) {
                  final branchAccounts = ctx.select<DashboardBloc, Map<String, List<BranchAccount>>>(
                    (bloc) => bloc.state.branchAccounts,
                  );
                  return StreamBuilder<List<AppUser>>(
                    stream: sl<UserRemoteDataSource>().watchUsers(),
                    builder: (_, userSnap) {
                      final userNames = <String, String>{};
                      for (final u in userSnap.data ?? []) {
                        userNames[u.id] = u.displayName.isNotEmpty
                            ? u.displayName
                            : (u.email.isNotEmpty ? u.email : '—');
                      }
                      if (!userSnap.hasData && userSnap.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      return _buildAcceptedDesktopTable(
                        ctx,
                        transfers,
                        allBranches,
                        branchAccounts,
                        userNames,
                      );
                    },
                  );
                },
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final t = transfers[index];
                    return _AcceptedTransferTile(
                      transfer: t,
                      branches: allBranches,
                      branchAccounts: branchAccounts,
                      // «Выдать» доступно как из toDelivery (быстрый путь
                      // для cash без курьера и для card), так и из
                      // withCourier (cash после возврата курьера).
                      // Выдача — тот же диалог, что в «Переводах»: выбор
                      // счёта (касса/карта), сумма (весь остаток или часть),
                      // сводка и подтверждение. Раньше — полная выдача в
                      // один клик без выбора счёта и без подтверждения.
                      onIssue: _canIssue(t)
                          ? () => TransferMoneyActions.issue(
                                context,
                                t,
                                payoutAccounts: branchAccounts[t.toBranchId],
                                presetFullRemaining: true,
                              )
                          : null,
                      onEdit: () => EditTransferDialog.show(context, t),
                    );
                  },
                  childCount: transfers.length,
                ),
              ),
            ),
        ],
      ),
    ),
    );
  }

  /// Выдать можно принятый (к выдаче / у курьера), не партнёрский
  /// перевод с остатком к выдаче.
  static bool _canIssue(Transfer t) =>
      (t.isToDelivery || t.isWithCourier) &&
      !t.isPartnerTransfer &&
      t.remainingToIssue > 0;

  /// Двойной клик по строке: если перевод можно выдать — выбор действия
  /// («Выдать…» / «Изменить реквизиты»), иначе сразу правка реквизитов.
  Future<void> _openRowActions(
    BuildContext context,
    Transfer t,
    Map<String, List<BranchAccount>> branchAccounts,
  ) async {
    if (!_canIssue(t)) {
      await EditTransferDialog.show(context, t);
      return;
    }
    final code = TransferMoneyActions.transferCode(t);
    final remaining = MoneyFormat.formatDouble(
      t.remainingToIssue,
      t.toCurrency ?? t.currency,
      exact: true,
    );
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('Перевод $code'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('issue'),
            child: ListTile(
              leading: const Icon(AppIcons.payments),
              title: const Text('Выдать получателю…'),
              subtitle: Text('Остаток к выдаче: $remaining'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('edit'),
            child: const ListTile(
              leading: Icon(AppIcons.edit),
              title: Text('Изменить реквизиты'),
            ),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (action == 'issue') {
      await TransferMoneyActions.issue(
        context,
        t,
        payoutAccounts: branchAccounts[t.toBranchId],
        presetFullRemaining: true,
      );
    } else if (action == 'edit') {
      await EditTransferDialog.show(context, t);
    }
  }

  static String _userDisplay(Map<String, String> userNames, String userId) {
    final name = userNames[userId];
    return (name != null && name.isNotEmpty) ? name : '—';
  }

  Widget _buildAcceptedDesktopTable(
    BuildContext context,
    List<Transfer> transfers,
    List<Branch> branches,
    Map<String, List<BranchAccount>> branchAccounts,
    Map<String, String> userNames,
  ) {
    String branchName(String id) {
      final match = branches.where((b) => b.id == id);
      return match.isNotEmpty ? match.first.name : id;
    }

    String accountName(String id) {
      for (final list in branchAccounts.values) {
        final acc = list.where((a) => a.id == id).firstOrNull;
        if (acc != null) return acc.name;
      }
      return id;
    }

    final columns = [
      FinancialColumns.text(title: 'Код', field: 'code', width: 100, frozen: true),
      FinancialColumns.text(title: 'Дата', field: 'date', width: 95),
      FinancialColumns.text(title: 'Филиал отправителя', field: 'from', width: 140),
      FinancialColumns.text(title: 'Счёт отправителя', field: 'fromAccount', width: 140),
      FinancialColumns.text(title: 'Имя отправителя', field: 'senderName', width: 120),
      FinancialColumns.text(title: 'Филиал получателя', field: 'to', width: 140),
      FinancialColumns.text(title: 'Имя получателя', field: 'receiverName', width: 120),
      FinancialColumns.text(title: 'Сумма', field: 'amountDisplay', width: 100),
      FinancialColumns.text(title: 'Валюта отправителя', field: 'fromCurrency', width: 75),
      FinancialColumns.text(title: 'Курс', field: 'rate', width: 60),
      FinancialColumns.text(title: 'Конвертировано', field: 'convertedDisplay', width: 100),
      FinancialColumns.text(title: 'Валюта получателя', field: 'toCurrency', width: 75),
      FinancialColumns.text(title: 'Комиссия', field: 'commissionDisplay', width: 90),
      FinancialColumns.text(title: 'Счёт выдачи', field: 'toAccount', width: 140),
      FinancialColumns.status(title: 'Статус', field: 'status', width: 80),
      FinancialColumns.text(title: 'Создал', field: 'createdBy', width: 100),
      FinancialColumns.text(title: 'Принял', field: 'confirmedBy', width: 100),
    ];

    return FutureBuilder<_TransfersGridContext>(
      future: _loadGridContext(transfers),
      builder: (ctx, snap) {
        final accMap = snap.data?.accountsById ?? const <String, BranchAccount>{};
        final issuanceAccountIds =
            snap.data?.payoutAccountIdsByTransferId ?? const <String, List<String>>{};
        final rows = transfers.map((t) {
          final sentCur = t.currency;
          final recvCur = t.toCurrency ?? t.currency;
          final q = TransferQuote.ofTransfer(t);
          final sentText = t.isSplitCurrency
              ? t.splitPartsDisplay
              : q.totalDebit.format(exact: true);
          // Принятый перевод: сумма к выплате = converted_amount в валюте
          // получения (её и выдают).
          final recvText = MoneyFormat.formatDouble(t.convertedAmount, recvCur, exact: true);
          final rateDisplay = q.isCrossCurrency && q.rate != null ? q.rate!.label : '—';
          final commissionText = q.commission.isPositive ? q.commission.format(exact: true) : '—';
          // «Счёт выдачи» — реальная карта/касса, с которой получателя
          // выдали деньги. Берём из transfer_issuances; если выдачи ещё
          // не было — fallback на запланированный toAccountId.
          final paidFromIds = issuanceAccountIds[t.id] ?? const <String>[];
          final paidFromNames = paidFromIds
              .map((id) => accMap[id]?.name)
              .whereType<String>()
              .toSet()
              .toList();
          final toAcc = t.toAccountId.isNotEmpty ? accMap[t.toAccountId] : null;
          final toAccountDisplay = paidFromNames.isNotEmpty
              ? paidFromNames.join(', ')
              : (toAcc?.name ?? '—');

          return TrinaRow(cells: {
            'code': TrinaCell(value: t.transactionCode ?? t.id.substring(0, 8)),
            'date': TrinaCell(value: t.createdAt.fullFormatted),
            'from': TrinaCell(value: branchName(t.fromBranchId)),
            'fromAccount': TrinaCell(value: accountName(t.fromAccountId)),
            'senderName': TrinaCell(value: t.senderName ?? '—'),
            'to': TrinaCell(value: branchName(t.toBranchId)),
            'receiverName': TrinaCell(value: t.receiverName ?? '—'),
            'amountDisplay': TrinaCell(value: sentText),
            'fromCurrency': TrinaCell(value: sentCur),
            'rate': TrinaCell(value: rateDisplay),
            'convertedDisplay': TrinaCell(value: recvText),
            'toCurrency': TrinaCell(value: recvCur),
            'commissionDisplay': TrinaCell(value: commissionText),
            'toAccount': TrinaCell(value: toAccountDisplay),
            'status': TrinaCell(value: t.status.name),
            'createdBy': TrinaCell(value: _userDisplay(userNames, t.createdBy)),
            'confirmedBy': TrinaCell(value: t.confirmedBy != null ? _userDisplay(userNames, t.confirmedBy!) : '—'),
          });
        }).toList();

        return Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: DesktopDataGrid(
            gridId: 'accepted_transfers',
            columns: columns,
            rows: rows,
            frozenColumns: 1,
            showPagination: transfers.length > 50,
            onRowDoubleTap: (event) {
              final idx = event.rowIdx;
              if (idx >= 0 && idx < transfers.length) {
                _openRowActions(context, transfers[idx], branchAccounts);
              }
            },
          ),
        );
      },
    );
  }

  /// Загружает справочник счетов и сопоставление transfer → список счетов,
  /// с которых деньги реально вышли (из `transfer_issuances`). Нужно, чтобы
  /// в колонке «Счёт выдачи» показывать действительно использованные
  /// карты/кассы, а не только запланированный toAccountId.
  Future<_TransfersGridContext> _loadGridContext(
      List<Transfer> transfers) async {
    final branchRepo = sl<BranchRepository>();
    final transferRepo = sl<TransferRepository>();

    final payoutByTransfer = <String, List<String>>{};
    for (final t in transfers) {
      if (!(t.isDelivered || t.issuedAmount > 0)) continue;
      try {
        final issuances = await transferRepo.watchIssuances(t.id).first;
        final ids = issuances
            .map((i) => i.fromAccountId)
            .whereType<String>()
            .where((id) => id.isNotEmpty)
            .toList();
        if (ids.isNotEmpty) payoutByTransfer[t.id] = ids;
      } catch (_) {/* пропускаем — fallback на toAccountId */}
    }

    final ids = <String>{};
    for (final t in transfers) {
      if (t.fromAccountId.isNotEmpty) ids.add(t.fromAccountId);
      if (t.toAccountId.isNotEmpty) ids.add(t.toAccountId);
    }
    for (final list in payoutByTransfer.values) {
      ids.addAll(list);
    }

    final accMap = <String, BranchAccount>{};
    for (final id in ids) {
      final r = await branchRepo.getBranchAccount(id);
      r.fold((_) {}, (a) => accMap[id] = a);
    }

    return _TransfersGridContext(
      accountsById: accMap,
      payoutAccountIdsByTransferId: payoutByTransfer,
    );
  }
}

class _TransfersGridContext {
  const _TransfersGridContext({
    required this.accountsById,
    required this.payoutAccountIdsByTransferId,
  });
  final Map<String, BranchAccount> accountsById;
  final Map<String, List<String>> payoutAccountIdsByTransferId;
}

class _AcceptedTransferTile extends StatelessWidget {
  const _AcceptedTransferTile({
    required this.transfer,
    required this.branches,
    this.branchAccounts = const {},
    this.onIssue,
    this.onEdit,
  });

  final Transfer transfer;
  final List<Branch> branches;
  final Map<String, List<BranchAccount>> branchAccounts;
  final VoidCallback? onIssue;
  final VoidCallback? onEdit;

  String _branchName(String id) {
    final match = branches.where((b) => b.id == id);
    return match.isNotEmpty ? match.first.name : id;
  }

  String _accountName(String id) {
    for (final list in branchAccounts.values) {
      final acc = list.where((a) => a.id == id).firstOrNull;
      if (acc != null) return acc.name;
    }
    return id;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final t = transfer;
    final recvCur = t.toCurrency ?? t.currency;
    final q = TransferQuote.ofTransfer(t);

    return FutureBuilder<({BranchAccount? fromAcc, BranchAccount? toAcc})>(
      future: _loadAccounts(t),
      builder: (context, snap) {
        final fromAcc = snap.data?.fromAcc;
        final toAcc = snap.data?.toAcc;
        final toType = toAcc?.type.displayName ?? '—';
        final isCash = toAcc?.type == AccountType.cash;
        final isCard = toAcc?.type == AccountType.card;

        return Card(
          elevation: 0,
          margin: const EdgeInsets.only(bottom: AppSpacing.sm),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            side: BorderSide(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_branchName(t.fromBranchId)} → ${_branchName(t.toBranchId)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    TransferStatusChip(status: t.status),
                  ],
                ),
                if (t.transactionCode != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      t.transactionCode!,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.lightTextSecondary,
                        fontFamily: 'JetBrains Mono',
                      ),
                    ),
                  ),
                if (t.senderName != null && t.senderName!.isNotEmpty)
                  Text('Отправитель: ${t.senderName}${t.senderPhone != null && t.senderPhone!.isNotEmpty ? ' • ${t.senderPhone}' : ''}',
                      style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                if (t.receiverName != null && t.receiverName!.isNotEmpty)
                  Text('Получатель: ${t.receiverName}${t.receiverPhone != null && t.receiverPhone!.isNotEmpty ? ' • ${t.receiverPhone}' : ''}',
                      style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                Text('Счёт отправителя: ${_accountName(t.fromAccountId)}',
                    style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                if (toAcc != null)
                  Text('Счёт получателя: ${toAcc.name} ($toType)',
                      style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary)),
                const SizedBox(height: AppSpacing.md),
                // Сумма, валюта, курс, налом/карта
                Wrap(
                  spacing: AppSpacing.lg,
                  runSpacing: AppSpacing.sm,
                  children: [
                    _InfoChip(
                      icon: AppIcons.arrow_upward,
                      label: 'Списано: ${q.totalDebit.format(exact: true)}',
                      color: AppColors.error,
                    ),
                    _InfoChip(
                      icon: AppIcons.payments,
                      label: t.isDelivered
                          ? 'Выдано: ${MoneyFormat.formatDouble(t.convertedAmount, recvCur, exact: true)}'
                          : (t.issuedAmount > 0
                              ? 'Выдано ${MoneyFormat.formatDouble(t.issuedAmount, recvCur, exact: true)} · '
                                  'остаток ${MoneyFormat.formatDouble(t.remainingToIssue, recvCur, exact: true)}'
                              : 'К выдаче: ${MoneyFormat.formatDouble(t.convertedAmount, recvCur, exact: true)}'),
                      color: AppColors.primary,
                    ),
                    if (q.isCrossCurrency && q.rate != null)
                      _InfoChip(
                        icon: AppIcons.currency_exchange,
                        label: 'Курс: ${q.rate!.label}',
                        color: AppColors.secondary,
                      ),
                    if (q.commission.isPositive)
                      _InfoChip(
                        icon: AppIcons.percent,
                        label: 'Комиссия: ${q.commission.format(exact: true)}',
                        color: AppColors.warning,
                      ),
                    _InfoChip(
                      icon: isCash ? AppIcons.payments : AppIcons.credit_card,
                      label: isCash ? 'Наличные' : (isCard ? 'Карта' : toType),
                      color: isCash ? Colors.green : Colors.blue,
                    ),
                    if (fromAcc != null)
                      _InfoChip(
                        icon: AppIcons.account_balance_wallet,
                        label: 'Счёт отправителя: ${fromAcc.name}',
                        color: Colors.grey,
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Row(
                  children: [
                    Text(
                      t.createdAt.toIso8601String().split('T').first,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? AppColors.darkTextTertiary
                            : AppColors.lightTextTertiary,
                      ),
                    ),
                    if (onEdit != null || onIssue != null) ...[
                      const Spacer(),
                      if (onEdit != null)
                        OutlinedButton.icon(
                          onPressed: onEdit,
                          icon: const Icon(AppIcons.edit, size: 16),
                          label: const Text('Изменить'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                          ),
                        ),
                      if (onEdit != null && onIssue != null)
                        const SizedBox(width: 8),
                      if (onIssue != null)
                        FilledButton.icon(
                          onPressed: onIssue,
                          icon: const Icon(AppIcons.check_circle_outline, size: 16),
                          label: const Text('Выдать'),
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.teal,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<({BranchAccount? fromAcc, BranchAccount? toAcc})> _loadAccounts(
      Transfer t) async {
    final repo = sl<BranchRepository>();
    final fromResult = await repo.getBranchAccount(t.fromAccountId);
    final toResult = await repo.getBranchAccount(t.toAccountId);
    return (
      fromAcc: fromResult.fold((_) => null, (a) => a),
      toAcc: toResult.fold((_) => null, (a) => a),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.2 : 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
