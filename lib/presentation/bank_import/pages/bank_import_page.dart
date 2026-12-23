import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/extensions/date_x.dart';
import 'package:ethnocount/core/extensions/number_x.dart';
import 'package:ethnocount/core/utils/branch_access.dart';
import 'package:ethnocount/domain/entities/bank_transaction.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/services/bank_import_service.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/bank_import/bloc/bank_import_bloc.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';

import 'package:ethnocount/core/icons/app_icons.dart';
class BankImportPage extends StatefulWidget {
  const BankImportPage({super.key});

  @override
  State<BankImportPage> createState() => _BankImportPageState();
}

class _BankImportPageState extends State<BankImportPage> {
  String? _selectedBranchId;
  String? _selectedAccountId;
  final _categoryCtrl = TextEditingController();
  final _bankNameCtrl = TextEditingController();

  @override
  void dispose() {
    _categoryCtrl.dispose();
    _bankNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xlsx', 'xls'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    if (file.bytes == null) return;

    if (!mounted) return;
    context.read<BankImportBloc>().add(BankImportFilePicked(
          file.path ?? 'file',
          file.bytes!,
          bankName: _bankNameCtrl.text.trim().isEmpty ? null : _bankNameCtrl.text.trim(),
        ));
  }

  BranchAccount? _selectedAccount(List<BranchAccount> accounts) {
    for (final a in accounts) {
      if (a.id == _selectedAccountId) return a;
    }
    return null;
  }

  /// Валюты строк выписки, не совпадающие с валютой [account]. Пустая
  /// валюта строки (в выписке её нет) = валюта счёта — не конфликт.
  /// Сервер (094) проверяет то же самое и отклоняет импорт целиком;
  /// здесь — чтобы показать причину до нажатия «Импортировать».
  static List<String> _foreignCurrencies(
    List<BankTransaction> txs,
    BranchAccount? account,
  ) {
    if (account == null) return const [];
    final own = BankImportService.normalizeCurrency(account.currency);
    final foreign = <String>{
      for (final t in txs)
        if (t.currency.isNotEmpty && t.currency != own) t.currency,
    };
    return foreign.toList()..sort();
  }

  void _doImport() {
    final user = context.read<AuthBloc>().state.user;
    if (user == null || _selectedBranchId == null || _selectedAccountId == null) return;

    context.read<BankImportBloc>().add(BankImportExecute(
          branchId: _selectedBranchId!,
          accountId: _selectedAccountId!,
          createdBy: user.id,
          category: _categoryCtrl.text.trim().isEmpty ? null : _categoryCtrl.text.trim(),
        ));
  }

  @override
  Widget build(BuildContext context) {
    final dashState = context.watch<DashboardBloc>().state;
    final user = context.watch<AuthBloc>().state.user;
    final branches = filterBranchesByAccess(dashState.branches, user);
    final accounts = _selectedBranchId != null
        ? (dashState.branchAccounts[_selectedBranchId] ?? [])
        : <BranchAccount>[];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Импорт из банка'),
        leading: IconButton(
          icon: const Icon(AppIcons.arrow_back),
          onPressed: () => context.go('/ledger'),
        ),
      ),
      body: BlocConsumer<BankImportBloc, BankImportState>(
        listener: (context, state) {
          if (state.status == BankImportStatus.success) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Импортировано ${state.importedCount} операций'),
                backgroundColor: Colors.green,
              ),
            );
            context.go('/ledger');
          }
        },
        builder: (context, state) {
          final selectedAccount = _selectedAccount(accounts);
          final foreignCurrencies =
              _foreignCurrencies(state.transactions, selectedAccount);
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '1. Выберите файл выписки',
                          style: context.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Поддерживаются CSV и Excel (Сбербанк, Альфа-Банк, Тинькофф и др.)',
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.lightTextSecondary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _bankNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Банк (опционально)',
                            hintText: 'Сбербанк, Альфа-Банк...',
                            prefixIcon: Icon(AppIcons.account_balance),
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: state.status == BankImportStatus.importing
                              ? null
                              : _pickFile,
                          icon: const Icon(AppIcons.upload_file),
                          label: const Text('Выбрать файл'),
                        ),
                        if (state.status == BankImportStatus.error &&
                            state.transactions.isEmpty) ...[
                          const SizedBox(height: 12),
                          FormErrorBanner(
                            error: state.errorMessage ??
                                'Не удалось прочитать файл выписки.',
                            title: 'Файл не загружен',
                            onRetry: _pickFile,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (state.transactions.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '2. Настройка импорта',
                                style: context.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '${state.transactions.length} операций',
                                style: context.textTheme.bodySmall,
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                            initialValue: _selectedBranchId,
                            decoration: const InputDecoration(
                              labelText: 'Филиал',
                              prefixIcon: Icon(AppIcons.business),
                            ),
                            items: branches
                                .map((b) => DropdownMenuItem(
                                      value: b.id,
                                      child: Text(b.name),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              setState(() {
                                _selectedBranchId = v;
                                _selectedAccountId = null;
                              });
                            },
                          ),
                          const SizedBox(height: 12),
                          // Счёт — поиском (у филиала бывает много карт);
                          // ключ по филиалу сбрасывает выбор при его смене.
                          SearchSelect<BranchAccount>(
                            key: ValueKey('bank-import-acc-$_selectedBranchId'),
                            items: accounts,
                            value: _selectedAccount(accounts),
                            itemKey: (a) => a.id,
                            itemLabel: (a) => a.name,
                            itemSubtitle: (a) =>
                                '${a.type.displayName} · ${a.currency}'
                                '${a.cardLast4 != null ? ' · •••• ${a.cardLast4}' : ''}',
                            itemLeading: (a) => Icon(
                              a.type == AccountType.card
                                  ? AppIcons.credit_card
                                  : AppIcons.account_balance_wallet,
                              size: 20,
                            ),
                            label: 'Счёт/карта',
                            hint: _selectedBranchId == null
                                ? 'Сначала выберите филиал'
                                : 'Выберите счёт',
                            dialogTitle: 'Счёт для импорта',
                            recentKey: 'bank_import.account',
                            enabled: _selectedBranchId != null &&
                                accounts.isNotEmpty,
                            onChanged: (a) =>
                                setState(() => _selectedAccountId = a?.id),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _categoryCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Категория (опционально)',
                              hintText: 'Например: Закупки, Аренда',
                              prefixIcon: Icon(AppIcons.category),
                            ),
                          ),
                          if (foreignCurrencies.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            FormErrorBanner(
                              title: 'Валюта выписки не совпадает со счётом',
                              error: 'В выписке есть операции в '
                                  '${foreignCurrencies.join(', ')}, а счёт '
                                  '«${selectedAccount!.name}» — в '
                                  '${selectedAccount.currency}. Выберите счёт '
                                  'в валюте выписки.',
                            ),
                          ],
                          if (state.status == BankImportStatus.error) ...[
                            const SizedBox(height: 12),
                            FormErrorBanner(
                              error: state.errorMessage ??
                                  'Импорт не выполнен.',
                              title: 'Импорт не выполнен',
                              onRetry: _selectedBranchId != null &&
                                      _selectedAccountId != null
                                  ? _doImport
                                  : null,
                            ),
                          ],
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: state.status == BankImportStatus.importing ||
                                    _selectedBranchId == null ||
                                    _selectedAccountId == null ||
                                    foreignCurrencies.isNotEmpty
                                ? null
                                : _doImport,
                            icon: state.status == BankImportStatus.importing
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(AppIcons.check),
                            label: Text(
                              state.status == BankImportStatus.importing
                                  ? 'Импорт...'
                                  : 'Импортировать',
                            ),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: Text(
                            'Предпросмотр',
                            style: context.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columns: const [
                              DataColumn(label: Text('Дата')),
                              DataColumn(label: Text('Сумма')),
                              DataColumn(label: Text('Описание')),
                              DataColumn(label: Text('Тип')),
                            ],
                            rows: state.transactions.take(20).map((tx) {
                              return DataRow(
                                cells: [
                                  DataCell(Text(tx.date.formatted)),
                                  DataCell(Text(
                                    tx.amount.withCurrency(tx.currency.isNotEmpty
                                        ? tx.currency
                                        : selectedAccount?.currency ?? ''),
                                    style: TextStyle(
                                      color: tx.isCredit ? Colors.green : Colors.red,
                                    ),
                                  )),
                                  DataCell(Text(
                                    tx.description,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  )),
                                  DataCell(Text(tx.isCredit ? 'Поступление' : 'Списание')),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
                        if (state.transactions.length > 20)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(
                              '... и ещё ${state.transactions.length - 20}',
                              style: context.textTheme.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
