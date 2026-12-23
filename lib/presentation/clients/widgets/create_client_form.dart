import 'dart:async';

import 'package:ethnocount/core/constants/field_limits.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/icons/app_icons.dart';
import 'package:ethnocount/core/utils/branch_access.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/client.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/clients/bloc/client_bloc.dart';
import 'package:ethnocount/presentation/clients/widgets/client_money_op_form.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';

/// Телефон клиента для показа: «+998 90 123 45 67». Старые записи в
/// произвольном виде показываются как есть.
String displayClientPhone(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return t;
  final n = PhoneNormalizer.normalize(t);
  return n.isValid ? (n.formatted ?? t) : t;
}

String _digits(String s) => s.replaceAll(RegExp(r'\D'), '');

/// Новый клиент (F9): телефон первым полем со страной по филиалу и поиском
/// дубля, имя, страна из списка, филиал (фиксирован, если он один), валюта
/// по умолчанию — базовая валюта филиала. Окно закрывается только после
/// ответа сервера; ошибка остаётся в форме, введённое не теряется.
Future<bool> showCreateClientForm(BuildContext context) async {
  final bloc = context.read<ClientBloc>();
  final ok = await showAppForm<bool>(
    context: context,
    title: 'Новый клиент',
    size: AppFormSize.small,
    builder: (_) => BlocProvider<ClientBloc>.value(
      value: bloc,
      child: const CreateClientForm(),
    ),
  );
  return ok ?? false;
}

/// Тело формы «Новый клиент» (нужны `ClientBloc`, `AuthBloc`, `DashboardBloc`).
class CreateClientForm extends StatefulWidget {
  const CreateClientForm({super.key});

  @override
  State<CreateClientForm> createState() => _CreateClientFormState();
}

class _CreateClientFormState extends State<CreateClientForm> {
  final _formKey = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _name = TextEditingController();

  String? _phoneE164;
  String? _country;
  bool _countryTouched = false;
  Branch? _branch;
  String? _currency;
  bool _currencyTouched = false;
  bool _submitting = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    final branches = _branches();
    final selectedId = context.read<DashboardBloc>().state.selectedBranchId;
    _branch = branches.length == 1
        ? branches.first
        : branches.where((b) => b.id == selectedId).firstOrNull;
    _currency = _defaultCurrency(_branch);
    _country = _defaultCountry(_branch)?.name;
  }

  @override
  void dispose() {
    _phone.dispose();
    _name.dispose();
    super.dispose();
  }

  List<Branch> _branches() => filterBranchesByAccess(
        context.read<DashboardBloc>().state.branches,
        context.read<AuthBloc>().state.user,
      );

  static String _defaultCurrency(Branch? b) {
    final c = b?.baseCurrency.trim().toUpperCase();
    return c != null && CurrencyCatalog.codes.contains(c) ? c : 'USD';
  }

  static PhoneCountry? _defaultCountry(Branch? b) => PhoneCountry.forCurrency(b?.baseCurrency);

  PhoneCountry get _phoneCountry => _defaultCountry(_branch) ?? PhoneCountry.uz;

  void _onBranch(Branch? b) {
    setState(() {
      _branch = b;
      if (!_currencyTouched) _currency = _defaultCurrency(b);
      if (!_countryTouched && _phoneE164 == null) _country = _defaultCountry(b)?.name;
    });
  }

  void _onPhone(String? e164) {
    setState(() {
      _phoneE164 = e164;
      if (e164 != null && !_countryTouched) {
        final c = PhoneNormalizer.normalize(e164).country;
        if (c != null) _country = c.name;
      }
    });
  }

  /// Клиенты с тем же номером (сравнение по цифрам — подходит и для старых
  /// записей вида «+998 90 123 45 67»).
  List<Client> _duplicates(List<Client> clients) {
    final e164 = _phoneE164;
    if (e164 == null) return const [];
    final d = _digits(e164);
    return [
      for (final c in clients)
        if (c.phone.isNotEmpty && _digits(c.phone) == d) c,
    ];
  }

  bool get _isDirty => _phone.text.trim().isNotEmpty || _name.text.trim().isNotEmpty;

  Future<void> _submit() async {
    if (_submitting) return;
    if (!validateAppForm(_formKey)) return;
    final branch = _branch;
    final phone = _phoneE164 ?? PhoneField.e164Of(_phone.text, defaultCountry: _phoneCountry);
    if (branch == null || phone == null) return;

    final bloc = context.read<ClientBloc>();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final completer = Completer<void>();
      bloc.add(ClientCreateRequested(
        name: _name.text.trim(),
        phone: phone,
        country: (_country ?? '').trim(),
        currency: _currency ?? _defaultCurrency(branch),
        branchId: branch.id,
        completer: completer,
      ));
      await completer.future.timeout(kClientOpTimeout);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = context.watch<AuthBloc>().state.user;
    final branches = filterBranchesByAccess(context.watch<DashboardBloc>().state.branches, user);
    final clients = context.select<ClientBloc, List<Client>>((b) => b.state.clients);
    final duplicates = _duplicates(clients);
    final wide = AppFormScope.of(context) != AppFormPresentation.page;
    final countries = <String>{
      for (final c in PhoneCountry.values) c.name,
      if (_country != null && _country!.trim().isNotEmpty) _country!.trim(),
    }.toList();
    final noBranches = branches.isEmpty;

    return AppFormLayout(
      isDirty: _isDirty,
      banner: _error == null
          ? null
          : FormErrorBanner(
              error: _error,
              title: 'Клиент не создан',
              onRetry: _submit,
              onDismiss: () => setState(() => _error = null),
            ),
      actionBar: FormActionBar(
        primaryLabel: 'Создать',
        primaryIcon: AppIcons.person_add,
        onPrimary: noBranches ? null : _submit,
        loading: _submitting,
        disabledReason: noBranches ? 'Нет доступных филиалов — клиента создать нельзя' : null,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PhoneField(
              controller: _phone,
              defaultCountry: _phoneCountry,
              isRequired: true,
              autofocus: wide,
              onChanged: _onPhone,
            ),
            if (duplicates.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              _DuplicateNote(clients: duplicates),
            ],
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              maxLength: FieldLimits.personName,
              buildCounter: FieldLimits.noCounter,
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'ФИО клиента *',
                prefixIcon: Icon(AppIcons.person_outline, size: AppSpacing.iconMd),
              ),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty) return 'Введите имя клиента';
                if (t.length < 2) return 'Слишком короткое имя';
                return null;
              },
            ),
            const SizedBox(height: AppSpacing.md),
            SearchSelect<String>(
              label: 'Страна',
              items: countries,
              value: _country,
              itemLabel: (c) => c,
              allowClear: true,
              onCreateNew: (q) async => q.trim().isEmpty ? null : q.trim(),
              createNewLabel: 'Другая страна',
              onChanged: (c) => setState(() {
                _country = c;
                _countryTouched = true;
              }),
            ),
            const SizedBox(height: AppSpacing.md),
            if (noBranches)
              Text(
                'Нет доступных филиалов. Клиента можно создать после назначения филиала.',
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
              )
            else if (branches.length == 1)
              InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Филиал',
                  prefixIcon: Icon(AppIcons.account_tree, size: AppSpacing.iconMd),
                  helperText: 'Единственный доступный филиал',
                ),
                child: Text(branches.first.name),
              )
            else
              SearchSelect<Branch>(
                label: 'Филиал *',
                items: branches,
                value: branches.where((b) => b.id == _branch?.id).firstOrNull,
                itemLabel: (b) => b.name,
                itemSubtitle: (b) => '${b.code} · ${b.baseCurrency}',
                itemKey: (b) => b.id,
                recentKey: 'client.branch',
                requiredMessage: 'Выберите филиал',
                onChanged: _onBranch,
              ),
            const SizedBox(height: AppSpacing.md),
            SearchSelect<String>(
              label: 'Основная валюта *',
              items: CurrencyCatalog.codes,
              value: _currency,
              itemLabel: (c) => c,
              itemSubtitle: (c) => CurrencyCatalog.name(c),
              requiredMessage: 'Выберите валюту',
              onChanged: (c) => setState(() {
                _currency = c;
                _currencyTouched = true;
              }),
            ),
          ],
        ),
      ),
    );
  }
}

class _DuplicateNote extends StatelessWidget {
  const _DuplicateNote({required this.clients});

  final List<Client> clients;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = clients.first;
    final more = clients.length > 1 ? ' и ещё ${clients.length - 1}' : '';
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: FormKitStyle.warningContainer(context),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(AppIcons.warning_amber, size: AppSpacing.iconMd, color: FormKitStyle.warning(context)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'С этим номером уже есть клиент: ${first.name} (${first.clientCode})$more. '
              'Проверьте, не дубль ли это.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}
