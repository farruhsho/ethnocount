import 'dart:async';
import 'package:ethnocount/core/constants/field_limits.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ethnocount/core/constants/app_colors.dart';
import 'package:ethnocount/core/constants/app_spacing.dart';
import 'package:ethnocount/core/di/injection.dart';
import 'package:ethnocount/core/extensions/context_x.dart';
import 'package:ethnocount/core/utils/branch_access.dart';
import 'package:ethnocount/core/utils/currency_utils.dart';
import 'package:ethnocount/domain/entities/branch.dart';
import 'package:ethnocount/domain/entities/branch_account.dart';
import 'package:ethnocount/domain/entities/enums.dart';
import 'package:ethnocount/domain/repositories/branch_repository.dart';
import 'package:ethnocount/presentation/auth/bloc/auth_bloc.dart';
import 'package:ethnocount/presentation/dashboard/bloc/dashboard_bloc.dart';
import 'package:ethnocount/presentation/settings/bloc/user_prefs_cubit.dart';
import 'package:ethnocount/presentation/transfers/bloc/transfer_bloc.dart';
import 'package:ethnocount/presentation/transfers/widgets/account_picker_grid.dart';
import 'package:ethnocount/presentation/transfers/widgets/contact_autocomplete_field.dart';
import 'package:ethnocount/presentation/transfers/widgets/hero_amount_section.dart';
import 'package:ethnocount/presentation/transfers/widgets/live_receipt_preview.dart';
import 'package:ethnocount/presentation/transfers/widgets/mobile_hero_amount.dart';
import 'package:ethnocount/presentation/transfers/widgets/mobile_route_picker.dart';
import 'package:ethnocount/presentation/transfers/widgets/mobile_step_indicator.dart';
import 'package:ethnocount/presentation/transfers/widgets/route_map_header.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_top_chrome.dart';
import 'package:ethnocount/core/theme/app_theme.dart';
import 'package:ethnocount/domain/services/transfer_quote.dart';
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
import 'package:ethnocount/presentation/common/forms/form_kit_style.dart';
import 'package:ethnocount/presentation/transfers/widgets/payout_account_picker.dart' show accountLabel;
import 'package:ethnocount/presentation/transfers/widgets/transfer_commission_input.dart';
import 'package:ethnocount/presentation/transfers/widgets/transfer_rates.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:ethnocount/core/icons/app_icons.dart';
class CreateTransferPage extends StatefulWidget {
  const CreateTransferPage({super.key});

  @override
  State<CreateTransferPage> createState() => _CreateTransferPageState();
}

class _CreateTransferPageState extends State<CreateTransferPage> {
  final _formKey = GlobalKey<FormState>();
  /// Сумма: [MoneyEditingController] — разряды, «,» → «.», значение в
  /// [Decimal] без потери копеек.
  final _amountController = MoneyEditingController();

  /// Значение комиссии (процент или сумма). Пусто = 0.
  final _commissionValueController = MoneyEditingController();

  /// Курс в нотации «1 сильная = X слабой» (RateField). Множитель для RPC
  /// берётся из [_rate] (`rate.multiplier(from, to)`).
  final _rateCtrl = TextEditingController();
  Rate? _rate;

  /// Курс справочника для пары (подсказка и отклонение в RateField).
  Rate? _refRate;
  String? _refKey;

  /// Множитель «валюта комиссии → валюта перевода» из справочника.
  Decimal? _commissionFx;
  String? _fxKey;
  bool _commissionFxPending = false;

  /// Оператор отметил «Курс подтверждаю» (курс отличается от справочника).
  bool _rateConfirmed = false;

  /// Ошибка проведения (сервер или проверка) — баннер у кнопки.
  Object? _submitError;

  /// Событие создания отправлено в блок — ждём его success/error
  /// (TransferBloc глобальный: чужие ошибки потока сюда не относятся).
  bool _awaitingCreate = false;
  final _senderNameCtrl = TextEditingController();
  final _senderPhoneCtrl = TextEditingController();
  final _senderInfoCtrl = TextEditingController();
  final _receiverNameCtrl = TextEditingController();
  final _receiverPhoneCtrl = TextEditingController();
  final _receiverInfoCtrl = TextEditingController();
  final _descriptionCtrl = TextEditingController();

  /// Сбрасывает курс при смене пары валют: прежнее число не имеет смысла.
  /// Курс справочника подставится заново ([_syncRates]).
  void _resetRateInput() {
    _rate = null;
    _rateConfirmed = false;
    _rateCtrl.clear();
    _refKey = null;
  }

  // ─────────────────────── Расчёт (TransferQuote) ───────────────────────

  static Decimal _dec(num v) => Decimal.tryParse(v.toString()) ?? Decimal.zero;

  Branch? _branchById(String? id) =>
      id == null ? null : _allBranches.where((b) => b.id == id).firstOrNull;

  List<String> _receiverCurrencies(Branch? toBranch) {
    final list = List<String>.from(_availableCurrencies(branch: toBranch));
    if (_toCurrency.isNotEmpty && !list.contains(_toCurrency)) {
      list.insert(0, _toCurrency);
    }
    return list;
  }

  /// Валюта комиссии, в которой её посчитает сервер: «на отдельный счёт» —
  /// валюта счёта комиссии; процент — валюта перевода; фикс. — выбранная.
  String get _effectiveCommissionCurrency {
    final cur = _transferCurrency.isEmpty ? 'USD' : _transferCurrency;
    if (_commissionMode == CommissionMode.fromAccount) {
      final acc = _fromAccounts.where((a) => a.id == _commissionAccountId).firstOrNull;
      return acc?.currency ?? cur;
    }
    if (_commissionType == CommissionType.percentage) return cur;
    return _commissionCurrency.isEmpty ? cur : _commissionCurrency;
  }

  /// Единый расчёт формы: комиссия, к списанию, «получит», проверки.
  /// [balance] — остаток счёта списания (для «Недостаточно средств»).
  TransferQuote _quote({double? balance}) {
    final cur = _transferCurrency.isEmpty ? 'USD' : _transferCurrency;
    return TransferQuote.compute(
      amount: _amountController.decimal ?? Decimal.zero,
      currency: cur,
      toCurrency: _toCurrency.isEmpty ? cur : _toCurrency,
      rate: _rate,
      commissionType: _commissionType,
      commissionValue: _commissionValueController.decimal ?? Decimal.zero,
      commissionCurrency: _effectiveCommissionCurrency,
      commissionMode: _commissionMode,
      commissionFxRate: _commissionFx,
      available: _fromAccountId == null || balance == null ? null : _dec(balance),
    );
  }

  double _balanceOf(String? accountId) {
    if (accountId == null) return 0;
    return (context.read<DashboardBloc>().state.accountBalances[accountId] ?? 0).toDouble();
  }

  static double _receivedForDisplay(TransferQuote q) {
    final v = q.receiverGetsConverted?.toDouble() ?? 0;
    return v < 0 ? 0 : v;
  }

  String get _commissionLabel => _commissionType == CommissionType.percentage
      ? 'Комиссия (${_commissionValueController.text.isEmpty ? '0' : _commissionValueController.text}%)'
      : 'Комиссия';

  String get _commissionPayerLabel => switch (_commissionMode) {
        CommissionMode.fromTransfer => 'удерживается из перевода',
        CommissionMode.fromAccount => 'на отдельный счёт',
        CommissionMode.fromSender => 'платит отправитель',
        CommissionMode.toReceiver => 'получатель',
      };

  static String _quoteText(Rate r, String from, String to) {
    try {
      final (base, quote) = Rate.orientation(from, to);
      return Rate.quoted(from: from, to: to, value: r.valueIn(base, quote)).inputText;
    } on ArgumentError {
      return '';
    }
  }

  /// Курс отличается от справочника больше порога, а галочки нет.
  bool get _rateNeedsConfirmation {
    final r = _rate;
    final ref = _refRate;
    if (r == null || ref == null || _rateConfirmed) return false;
    try {
      return r.deviatesFrom(ref);
    } on ArgumentError {
      return false;
    }
  }

  /// Подтягивает курс справочника для пары (подсказка, отклонение,
  /// предзаполнение пустого поля) и множитель пересчёта комиссии.
  /// Вызывается из build: синхронно только меняет ключи, загрузка — async.
  void _scheduleRateSync() {
    final cur = _transferCurrency.isEmpty ? 'USD' : _transferCurrency;
    final toCur = _toCurrency.isEmpty ? cur : _toCurrency;
    final pairKey = '$cur/$toCur';
    if (_refKey != pairKey) {
      _refKey = pairKey;
      _refRate = null;
      final stale = _rate;
      if (stale != null) {
        try {
          stale.multiplier(cur, toCur);
        } on ArgumentError {
          // Курс от прежней пары — не годится.
          _rate = null;
          _rateConfirmed = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _refKey == pairKey) _rateCtrl.clear();
          });
        }
      }
      if (cur != toCur) {
        TransferRates.reference(cur, toCur).then((r) {
          if (!mounted || _refKey != pairKey) return;
          setState(() => _refRate = r);
          if (r == null) return;
          // Предзаполняем курсом справочника, если оператор ничего не ввёл.
          // После кадра — чтобы не столкнуться со сбросом поля RateField
          // при смене пары.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _refKey != pairKey || _rateCtrl.text.trim().isNotEmpty) return;
            final text = _quoteText(r, cur, toCur);
            if (text.isEmpty) return;
            setState(() {
              _rateCtrl.text = text;
              _rate = Rate.tryParseQuoted(text, from: cur, to: toCur);
            });
          });
        });
      }
    }
    final commCur = _effectiveCommissionCurrency;
    final fxKey = '$commCur/$cur';
    if (_fxKey != fxKey) {
      _fxKey = fxKey;
      _commissionFx = commCur == cur ? Decimal.one : null;
      _commissionFxPending = commCur != cur;
      if (commCur != cur) {
        TransferRates.multiplier(commCur, cur).then((m) {
          if (!mounted || _fxKey != fxKey) return;
          setState(() {
            _commissionFx = m;
            _commissionFxPending = false;
          });
        });
      }
    }
  }

  CommissionType _commissionType = CommissionType.fixed;
  CommissionMode _commissionMode = CommissionMode.fromTransfer;
  String _transferCurrency = 'USD';
  String _toCurrency = 'USD';
  String _commissionCurrency = 'USD';

  String? _fromBranchId;
  String? _toBranchId;
  String? _fromAccountId;
  String? _commissionAccountId;

  // Dealer mode (опц.): buy/sell rate для расчёта spread profit.
  bool _dealerMode = false;
  String _baseCurrency = 'USD';
  final _buyRateCtrl = TextEditingController();
  final _sellRateCtrl = TextEditingController();

  /// Шаг пошагового сценария (ширина < 1200): 0 — сумма, 1 — стороны,
  /// 2 — проверка. В широких раскладках не используется.
  int _mobileStep = 0;
  static const _mobileStepNames = ['Сумма и маршрут', 'Стороны', 'Проверка'];

  /// Ширина колонки пошагового сценария на планшете.
  static const double _stepperMaxWidth = 640;

  /// Ошибка недостатка средств — подсвечиваем поле суммы красным.
  String? _balanceError;

  String? _commissionError;

  /// Филиалы, к которым у пользователя есть доступ (для выбора отправителя).
  List<Branch> _branches = [];
  /// Все филиалы (для выбора получателя — бухгалтеры видят все).
  List<Branch> _allBranches = [];
  List<BranchAccount> _fromAccounts = [];

  StreamSubscription<List<Branch>>? _branchesSub;
  StreamSubscription<List<BranchAccount>>? _accountsSub;

  /// Идемпотентный ключ создания перевода — СТАБИЛЕН на весь жизненный цикл
  /// формы. Раньше генерировался заново в каждом `_submit` (`Uuid().v4()`),
  /// из-за чего двойной тап давал два РАЗНЫХ ключа, серверный uniq-индекс
  /// `uniq_transfers_idempotency` не срабатывал → двойной дебет. Новый ключ
  /// минтуется только после успешного создания.
  String _idempotencyKey = const Uuid().v4();

  /// Синхронный барьер против повторного входа в `_submit`, пока идут
  /// await'ы (pre-flight баланса/курса/AML) ДО того, как BLoC перейдёт в
  /// состояние `creating`. Без него кнопка оставалась активной во время
  /// сетевого AML-скрина — окно для двойного нажатия и двойного дебета.
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    // After first frame: [context.read<AuthBloc>] is reliable; stream alone can
    // emit before UI and leave dropdowns disabled (empty items).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _branchesSub?.cancel();
      _branchesSub = sl<BranchRepository>().watchBranches().listen((branches) {
        if (!mounted) return;
        final user = context.read<AuthBloc>().state.user;
        setState(() {
          _allBranches = branches;
          _branches = filterBranchesByAccess(branches, user);
          // Бухгалтер всегда закреплён за своим филиалом —
          // автоматически выставляем первый из его assigned.
          if (user != null &&
              !user.role.isAdminOrCreator &&
              _branches.isNotEmpty &&
              _fromBranchId == null) {
            _fromBranchId = _branches.first.id;
            _loadAccountsFor(_fromBranchId!);
          }
        });
      });
    });
  }

  void _loadAccountsFor(String branchId) {
    _accountsSub?.cancel();
    _accountsSub = sl<BranchRepository>().watchBranchAccounts(branchId).listen(
      (accounts) {
        if (!mounted) return;
        setState(() {
          _fromAccounts = accounts;
          if (_fromAccountId != null) {
            final match = accounts.where((a) => a.id == _fromAccountId);
            if (match.isNotEmpty) {
              _transferCurrency = match.first.currency;
              _toCurrency = match.first.currency;
              _commissionCurrency = match.first.currency;
            }
          }
        });
      },
    );
  }

  @override
  void dispose() {
    _branchesSub?.cancel();
    _accountsSub?.cancel();
    _amountController.dispose();
    _commissionValueController.dispose();
    _rateCtrl.dispose();
    _senderNameCtrl.dispose();
    _senderPhoneCtrl.dispose();
    _senderInfoCtrl.dispose();
    _receiverNameCtrl.dispose();
    _receiverPhoneCtrl.dispose();
    _receiverInfoCtrl.dispose();
    _descriptionCtrl.dispose();
    _buyRateCtrl.dispose();
    _sellRateCtrl.dispose();
    super.dispose();
  }

  /// Подставляет валюту, выбранную из найденного контакта.
  ///
  /// Защиты:
  ///  • если уже выбран from-account — НЕ трогаем _transferCurrency
  ///    (валюта счёта авторитетнее, иначе создадим перевод в валюте, не
  ///    совпадающей со счётом — сервер откажет либо появится несоответствие).
  ///  • если валюта не в списке доступных — молча игнорируем.
  void _applyContactCurrency(String currency) {
    if (!_availableCurrencies().contains(currency)) return;
    if (_fromAccountId != null) return; // счёт уже авторитетен
    setState(() {
      _transferCurrency = currency;
      _toCurrency = currency;
      if (_commissionMode != CommissionMode.fromAccount) {
        _commissionCurrency = currency;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<TransferBloc, TransferBlocState>(
      listener: (context, state) {
        if (!_awaitingCreate) return;
        if (state.status == TransferBlocStatus.success) {
          _awaitingCreate = false;
          // Минтуем новый идемпотентный ключ: текущий уже «израсходован»
          // успешным созданием, повторно использовать его нельзя (иначе
          // следующий перевод отобьётся сервером как дубль).
          _idempotencyKey = const Uuid().v4();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.successMessage ?? 'Перевод создан'),
              behavior: SnackBarBehavior.floating,
            ),
          );
          context.go('/transfers');
        }
        if (state.status == TransferBlocStatus.error) {
          _awaitingCreate = false;
          final msg = state.errorMessage ?? 'Ошибка';
          final displayMsg = _formatInsufficientFundsError(msg, _transferCurrency);
          // Ошибка — у кнопки «Провести» (FormErrorBanner), введённое не
          // теряется; ключ идемпотентности тот же — повтор безопасен.
          setState(() {
            _submitError = displayMsg;
            if (msg.toLowerCase().contains('insufficient') || msg.contains('недостаточно')) {
              _balanceError = displayMsg;
            }
          });
        }
      },
      builder: (context, state) {
        final isCreating =
            state.status == TransferBlocStatus.creating || _isSubmitting;
        _scheduleRateSync();
        // D5: раскладка выбирается ТОЛЬКО по ширине окна (не по теме):
        //  • ≥ 1200 — широкий hero-экран (на web — классическая форма:
        //    hero с Row(Expanded+SCSV) и несколькими BlocBuilder ловит
        //    mouse_tracker `_debugDuringDeviceUpdate` при hover);
        //  • < 1200 — пошаговый мобильный сценарий.
        // Hero-раскладки нарисованы в dark-fintech палитре — в светлой теме
        // они показываются в тёмной теме приложения (Theme(AppTheme.dark)),
        // а не подменяются другой раскладкой.
        final isWide = context.isDesktop;
        final useHero = isWide && !kIsWeb;
        final useMobileHero = !isWide;
        if (useHero) {
          final user = context.read<AuthBloc>().state.user;
          final fromBranch = _allBranches
              .where((b) => b.id == _fromBranchId)
              .cast<Branch?>()
              .firstWhere((_) => true, orElse: () => null);
          return Theme(
            data: AppTheme.dark,
            child: Scaffold(
            backgroundColor: AppColors.darkBg,
            appBar: TransferTopChrome(
              operatorName: user?.displayName ?? '',
              operatorBranchCode: fromBranch?.code ?? '',
              onCancel: () => context.go('/transfers'),
            ),
            // SizedBox.expand + Material force a fully-bounded constraint
            // chain. Without it the Form>Row was occasionally laying out
            // to zero height on full-screen Flutter web (the page rendered
            // blank until the window was resized). Material(transparency)
            // makes nested InkWells find their parent and avoids the
            // `_debugDuringDeviceUpdate` mouse_tracker assertion that fires
            // when InkWells inside a Form get re-parented mid-hover.
            body: SizedBox.expand(
              child: Material(
                type: MaterialType.transparency,
                child: Form(
                  key: _formKey,
                  child: _buildHeroDesktopBody(context, state),
                ),
              ),
            ),
          ),
          );
        }
        if (useMobileHero) {
          return Theme(
            data: AppTheme.dark,
            child: _buildMobileHeroScaffold(context, state, isCreating),
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('Новый перевод'),
            leading: IconButton(
              icon: const Icon(AppIcons.arrow_back),
              onPressed: () => context.go('/transfers'),
            ),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  children: [_buildDesktopForm(context, state)],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDesktopForm(BuildContext context, TransferBlocState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _buildSenderSection()),
            const SizedBox(width: AppSpacing.sectionGap),
            Expanded(child: _buildReceiverSection()),
          ],
        ),
        const SizedBox(height: AppSpacing.sectionGap),
        _buildDetailsSection(),
        const SizedBox(height: AppSpacing.sectionGap),
        _buildPreview(),
        const SizedBox(height: AppSpacing.sectionGap),
        if (_submitError != null) ...[
          _buildSubmitErrorBanner(),
          const SizedBox(height: AppSpacing.sm),
        ],
        _buildSubmitButton(context, state),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // Hero desktop layout (design-spec from transfer-create-desktop.jsx)
  // ═══════════════════════════════════════════════════════════════

  Widget _buildHeroDesktopBody(
      BuildContext context, TransferBlocState state) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeroRouteMap(),
                const SizedBox(height: 22),
                _buildHeroAmount(),
                const SizedBox(height: 28),
                _HeroSectionHeading(
                  title: 'Счёт списания',
                  subtitle: _fromBranchId == null
                      ? 'Сначала выберите филиал отправителя'
                      : 'Какая касса платит',
                  icon: AppIcons.account_balance_wallet,
                ),
                const SizedBox(height: 12),
                _buildHeroAccountGrid(),
                const SizedBox(height: 28),
                _HeroSectionHeading(
                  title: 'Параметры перевода',
                  subtitle: 'Курс, комиссия и режим списания',
                  icon: AppIcons.tune,
                ),
                const SizedBox(height: 12),
                _buildMoneyParams(),
                const SizedBox(height: 28),
                _HeroSectionHeading(
                  title: 'Стороны',
                  subtitle:
                      'Для квитанции, аудита и поиска по истории операций',
                  icon: AppIcons.person_outline,
                ),
                const SizedBox(height: 12),
                _buildHeroPartiesGrid(),
                const SizedBox(height: 14),
                _buildHeroDescription(),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
        Container(
          width: 480,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.20),
            border: const Border(
              left: BorderSide(color: AppColors.darkBorder, width: 0.5),
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildPreview(receipt: true),
                const SizedBox(height: 16),
                _buildHeroSubmitStack(context, state),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeroRouteMap() {
    return BlocBuilder<DashboardBloc, DashboardState>(
      buildWhen: (a, b) => a.branches != b.branches,
      builder: (context, dash) {
        final user = context.read<AuthBloc>().state.user;
        final allFrom = _branches.isNotEmpty
            ? _branches
            : filterBranchesByAccess(dash.branches, user);
        final allTo = _allBranches.isNotEmpty ? _allBranches : dash.branches;
        final isAccountant = user != null && !user.role.isAdminOrCreator;
        return RouteMapHeader(
          fromBranches: allFrom,
          toBranches: allTo,
          selectedFromId: _fromBranchId,
          selectedToId: _toBranchId,
          fromLocked: isAccountant,
          onFromChanged: (id) {
            setState(() {
              _fromBranchId = id;
              _fromAccountId = null;
              _fromAccounts = [];
            });
            _loadAccountsFor(id);
          },
          onToChanged: (id) => setState(() => _toBranchId = id),
        );
      },
    );
  }

  Widget _buildHeroAmount() {
    return BlocBuilder<DashboardBloc, DashboardState>(
      builder: (context, dash) {
        final balance = (dash.accountBalances[_fromAccountId] ?? 0).toDouble();
        final fromBranch = _branchById(_fromBranchId);
        final toBranch = _branchById(_toBranchId);
        final q = _quote(balance: balance);
        return HeroAmountSection(
          amountController: _amountController,
          fromCurrency: q.currency,
          toCurrency: q.toCurrency,
          fromBranchCode: fromBranch?.code ?? '',
          toBranchCode: toBranch?.code ?? '',
          received: _receivedForDisplay(q),
          balance: balance,
          insufficient:
              _fromAccountId != null && q.has(TransferQuoteIssue.insufficientFunds),
          rate: q.multiplier?.toDouble() ?? 0,
          commissionLabel: _commissionLabel,
          commission: q.commission.toDouble(),
          commissionCurrency: q.commission.currency,
          totalDebit: q.totalDebit.toDouble(),
          onAmountChanged: (_) => setState(() {
            _balanceError = null;
            _submitError = null;
          }),
          onChangeToCurrency: (v) => setState(() {
            _toCurrency = v;
            _resetRateInput();
          }),
          toCurrencyOptions: _receiverCurrencies(toBranch),
        );
      },
    );
  }

  Widget _buildHeroAccountGrid() {
    return BlocBuilder<DashboardBloc, DashboardState>(
      builder: (context, dash) {
        return AccountPickerGrid(
          accounts: _fromAccounts,
          selectedId: _fromAccountId,
          onSelected: (id) {
            setState(() {
              _fromAccountId = id;
              _balanceError = null;
              final m = _fromAccounts.where((a) => a.id == id);
              if (m.isNotEmpty) {
                _transferCurrency = m.first.currency;
                _toCurrency = m.first.currency;
                if (_commissionMode != CommissionMode.fromAccount) {
                  _commissionCurrency = m.first.currency;
                }
                _resetRateInput();
              }
            });
          },
          balanceLookup: (id) =>
              (dash.accountBalances[id] ?? 0).toDouble(),
        );
      },
    );
  }

  /// Курс (если валюты разные), комиссия, кто платит, счёт комиссии и
  /// дилерский режим — один блок для всех раскладок.
  Widget _buildMoneyParams() {
    final senderCurrencies = _availableCurrencies(branch: _branchById(_fromBranchId));
    final cur = _transferCurrency.isEmpty ? 'USD' : _transferCurrency;
    final toCur = _toCurrency.isEmpty ? cur : _toCurrency;
    final q = _quote();
    String? commissionIssue = _commissionError;
    for (final issue in const [
      TransferQuoteIssue.commissionNegative,
      TransferQuoteIssue.commissionPercentOutOfRange,
      TransferQuoteIssue.commissionFxMissing,
      TransferQuoteIssue.commissionPercentForeignAccount,
      TransferQuoteIssue.commissionTooBig,
    ]) {
      // Курс пересчёта комиссии ещё грузится — не пугаем ошибкой.
      if (issue == TransferQuoteIssue.commissionFxMissing && _commissionFxPending) continue;
      if (q.has(issue)) {
        commissionIssue ??= q.describe(issue);
      }
    }
    final commissionAccount =
        _fromAccounts.where((a) => a.id == _commissionAccountId).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (cur != toCur) ...[
          RateField(
            controller: _rateCtrl,
            from: cur,
            to: toCur,
            reference: _refRate,
            enabled: !_isSubmitting,
            onChanged: (r) => setState(() {
              _rate = r;
              _submitError = null;
            }),
            onConfirmationChanged: (v) => setState(() => _rateConfirmed = v),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        TransferCommissionInput(
          type: _commissionType,
          onTypeChanged: (t) => setState(() {
            _commissionType = t;
            _commissionError = null;
          }),
          controller: _commissionValueController,
          currency: _effectiveCommissionCurrency,
          currencies: senderCurrencies,
          onCurrencyChanged: _commissionMode == CommissionMode.fromAccount
              ? null
              : (v) => setState(() {
                    _commissionCurrency = v;
                    _commissionError = null;
                  }),
          errorText: commissionIssue,
          enabled: !_isSubmitting,
          onChanged: (_) => setState(() {
            _commissionError = null;
            _submitError = null;
          }),
        ),
        const SizedBox(height: AppSpacing.sm),
        CommissionModePicker(
          mode: _commissionMode,
          enabled: !_isSubmitting,
          onChanged: (m) => setState(() {
            _commissionMode = m;
            _commissionError = null;
            if (m != CommissionMode.fromAccount) _commissionAccountId = null;
          }),
        ),
        if (_commissionMode == CommissionMode.fromAccount) ...[
          const SizedBox(height: AppSpacing.sm),
          DropdownButtonFormField<String>(
            key: ValueKey('commission-acc-${commissionAccount?.id}-${_fromAccounts.length}'),
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Счёт для зачисления комиссии',
              helperText: 'Комиссия будет добавлена на этот счёт как доход',
              helperMaxLines: 2,
              border: OutlineInputBorder(),
              prefixIcon: Icon(AppIcons.account_balance, size: 18),
              isDense: true,
            ),
            initialValue: commissionAccount?.id,
            validator: (v) => v == null ? 'Выберите счёт для зачисления комиссии' : null,
            items: _fromAccounts
                .map((a) => DropdownMenuItem(
                      value: a.id,
                      child: Text(
                        CurrencyUtils.withFlag(a.currency, accountLabel(a)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ))
                .toList(),
            onChanged: _isSubmitting
                ? null
                : (v) => setState(() {
                      _commissionAccountId = v;
                      _commissionError = null;
                      final acc = _fromAccounts.where((a) => a.id == v).firstOrNull;
                      if (acc != null) _commissionCurrency = acc.currency;
                    }),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        DealerModeSection(
          enabled: _dealerMode,
          onToggle: (v) => setState(() {
            _dealerMode = v;
            if (!v) {
              _buyRateCtrl.clear();
              _sellRateCtrl.clear();
            }
          }),
          baseCurrency: _baseCurrency,
          sourceCurrency: cur,
          onBaseChanged: (v) => setState(() => _baseCurrency = v),
          buyController: _buyRateCtrl,
          sellController: _sellRateCtrl,
          onRatesChanged: () => setState(() {}),
          spreadProfit: _dealerSpreadPreview,
        ),
      ],
    );
  }

  Widget _buildHeroPartiesGrid() {
    // LayoutBuilder removed (web mouse_tracker compatibility). Mobile path
    // routes through `_buildMobileHeroScaffold` and stacks parties one per
    // step, so this method only runs on desktop hero where the column is
    // always > 620 px → always two-column.
    final sender = _PartyCard(
      role: 'Отправитель',
      accent: AppColors.warning,
      isSender: true,
      nameCtrl: _senderNameCtrl,
      phoneCtrl: _senderPhoneCtrl,
      infoCtrl: _senderInfoCtrl,
      onCurrencyPicked: _applyContactCurrency,
    );
    final receiver = _PartyCard(
      role: 'Получатель',
      accent: AppColors.primary,
      isSender: false,
      nameCtrl: _receiverNameCtrl,
      phoneCtrl: _receiverPhoneCtrl,
      infoCtrl: _receiverInfoCtrl,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: sender),
        const SizedBox(width: 14),
        Expanded(child: receiver),
      ],
    );
  }

  Widget _buildHeroDescription() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.darkCard,
        border: Border.all(color: AppColors.darkBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'НАЗНАЧЕНИЕ / КОММЕНТАРИЙ',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: AppColors.darkTextTertiary,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            maxLength: FieldLimits.note,
            buildCounter: FieldLimits.noCounter,
            controller: _descriptionCtrl,
            maxLines: 2,
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.darkTextPrimary,
            ),
            decoration: const InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: 'Контракт, инвойс, причина перевода…',
              hintStyle: TextStyle(color: AppColors.darkTextDisabled),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroSubmitStack(BuildContext context, TransferBlocState state) {
    final isCreating = state.status == TransferBlocStatus.creating || _isSubmitting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_submitError != null) ...[
          _buildSubmitErrorBanner(),
          const SizedBox(height: 10),
        ],
        _GradientPrimaryButton(
          label: isCreating ? 'Обработка…' : 'Создать перевод',
          icon: AppIcons.send,
          enabled: !isCreating,
          loading: isCreating,
          onPressed: () => _submit(context),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed:
                    isCreating ? null : () => context.go('/transfers'),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.darkBorder),
                  foregroundColor: AppColors.darkTextSecondary,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                child: const Text(
                  'Отменить',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // Mobile hero layout (design-spec from transfer-create-mobile.jsx)
  // ═══════════════════════════════════════════════════════════════

  Widget _buildMobileHeroScaffold(
      BuildContext context, TransferBlocState state, bool isCreating) {
    final stepName = _mobileStepNames[_mobileStep];
    return Scaffold(
      backgroundColor: AppColors.darkBg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(AppIcons.arrow_back, size: 20),
          color: AppColors.darkTextPrimary,
          onPressed: () {
            if (_mobileStep == 0) {
              context.go('/transfers');
            } else {
              setState(() {
                _mobileStep -= 1;
                // Поле курса пересоздаётся без галочки — подтверждаем заново.
                if (_mobileStep == 0) _rateConfirmed = false;
              });
            }
          },
        ),
        centerTitle: true,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'НОВЫЙ ПЕРЕВОД',
              style: GoogleFonts.inter(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: AppColors.darkTextTertiary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              stepName,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.darkTextPrimary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(AppIcons.close, size: 18),
            color: AppColors.darkTextSecondary,
            onPressed: () => context.go('/transfers'),
          ),
        ],
      ),
      // Пошаговый сценарий работает на всех ширинах < 1200 (D5): на
      // планшете колонка ограничена, чтобы поля не растягивались.
      body: Form(
        key: _formKey,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _stepperMaxWidth),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                  child: MobileStepIndicator(
                    current: _mobileStep,
                    total: 3,
                    showLabel: false,
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                    child: _buildMobileHeroStepBody(context, state),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _stepperMaxWidth),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
              child: _buildMobileStepCta(context, state, isCreating),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileHeroStepBody(
      BuildContext context, TransferBlocState state) {
    switch (_mobileStep) {
      case 0:
        return _buildMobileStepAmount(context);
      case 1:
        return _buildMobileStepParties(context);
      case 2:
      default:
        return _buildMobileStepReview(context);
    }
  }

  Widget _buildMobileStepAmount(BuildContext context) {
    return BlocBuilder<DashboardBloc, DashboardState>(
      builder: (context, dash) {
        final user = context.read<AuthBloc>().state.user;
        final allFrom = _branches.isNotEmpty
            ? _branches
            : filterBranchesByAccess(dash.branches, user);
        final allTo = _allBranches.isNotEmpty ? _allBranches : dash.branches;
        final isAccountant =
            user != null && !user.role.isAdminOrCreator;
        final balance = (dash.accountBalances[_fromAccountId] ?? 0).toDouble();
        final q = _quote(balance: balance);
        final fromBranch = _branchById(_fromBranchId);
        final receiverCurrencies = _receiverCurrencies(_branchById(_toBranchId));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MobileRoutePicker(
              fromBranches: allFrom,
              toBranches: allTo,
              selectedFromId: _fromBranchId,
              selectedToId: _toBranchId,
              fromLocked: isAccountant,
              onFromChanged: (id) {
                setState(() {
                  _fromBranchId = id;
                  _fromAccountId = null;
                  _fromAccounts = [];
                });
                _loadAccountsFor(id);
              },
              onToChanged: (id) => setState(() => _toBranchId = id),
            ),
            const SizedBox(height: 14),
            MobileHeroAmount(
              amountController: _amountController,
              fromCurrency: q.currency,
              toCurrency: q.toCurrency,
              balance: balance,
              received: _receivedForDisplay(q),
              insufficient: _fromAccountId != null &&
                  q.has(TransferQuoteIssue.insufficientFunds),
              rate: q.multiplier?.toDouble() ?? 0,
              accountSelected: _fromAccountId != null,
              onAmountChanged: (_) => setState(() {
                _balanceError = null;
                _submitError = null;
              }),
              onAccountTap: () => _openMobileAccountSheet(context, fromBranch),
              onCurrencyTap: () =>
                  _openMobileCurrencySheet(context, receiverCurrencies),
              onQuickPick: (v) {
                setState(() {
                  _amountController.decimal = _dec(v);
                  _balanceError = null;
                });
              },
              onMaxPick: () {
                setState(() {
                  // Весь остаток без лишних копеек (а не округление вверх).
                  _amountController.decimal = _dec(balance)
                      .floor(scale: CurrencyCatalog.minorUnits(q.currency));
                  _balanceError = null;
                });
              },
            ),
            const SizedBox(height: 18),
            _HeroSectionHeading(
              title: q.isCrossCurrency ? 'Курс и комиссия' : 'Комиссия',
              subtitle: 'Тип, размер и кто платит',
              icon: AppIcons.tune,
            ),
            const SizedBox(height: 10),
            _buildMoneyParams(),
          ],
        );
      },
    );
  }

  Widget _buildMobileStepParties(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PartyCard(
          role: 'Отправитель',
          accent: AppColors.warning,
          isSender: true,
          nameCtrl: _senderNameCtrl,
          phoneCtrl: _senderPhoneCtrl,
          infoCtrl: _senderInfoCtrl,
          onCurrencyPicked: _applyContactCurrency,
        ),
        const SizedBox(height: 14),
        _PartyCard(
          role: 'Получатель',
          accent: AppColors.primary,
          isSender: false,
          nameCtrl: _receiverNameCtrl,
          phoneCtrl: _receiverPhoneCtrl,
          infoCtrl: _receiverInfoCtrl,
        ),
        const SizedBox(height: 14),
        _buildHeroDescription(),
      ],
    );
  }

  Widget _buildMobileStepReview(BuildContext context) {
    return BlocBuilder<DashboardBloc, DashboardState>(
      builder: (context, dash) {
        final balance = (dash.accountBalances[_fromAccountId] ?? 0).toDouble();
        final q = _quote(balance: balance);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildReceipt(q, compact: true),
            if (q.issues.isNotEmpty) ...[
              const SizedBox(height: 12),
              _buildIssuesList(q),
            ],
          ],
        );
      },
    );
  }

  Widget _buildMobileStepCta(
      BuildContext context, TransferBlocState state, bool isCreating) {
    // Почему «Далее» неактивна — подсказка над кнопкой (без догадок).
    String? step0Blocker() {
      if (_fromBranchId == null || _toBranchId == null) {
        return 'Выберите филиалы отправителя и получателя';
      }
      if (_fromBranchId == _toBranchId) {
        return 'Филиалы отправителя и получателя совпадают';
      }
      if (_fromAccountId == null) return 'Выберите счёт списания';
      final q = _quote(balance: _balanceOf(_fromAccountId));
      final issues = q.issues
          .where((i) => !(i == TransferQuoteIssue.commissionFxMissing && _commissionFxPending))
          .toList();
      if (q.has(TransferQuoteIssue.amountNotPositive)) return null; // ещё вводят
      if (issues.isNotEmpty) return q.describe(issues.first);
      if (_commissionFxPending && q.has(TransferQuoteIssue.commissionFxMissing)) {
        return 'Загружаем курс для пересчёта комиссии…';
      }
      if (_rateNeedsConfirmation) {
        return 'Курс отличается от справочника — отметьте «Курс подтверждаю»';
      }
      if (_commissionMode == CommissionMode.fromAccount &&
          _commissionAccountId == null) {
        return 'Выберите счёт для зачисления комиссии';
      }
      return null;
    }

    bool step0Ready() {
      if (_fromAccountId == null) return false;
      final q = _quote(balance: _balanceOf(_fromAccountId));
      return step0Blocker() == null && q.isValid;
    }

    bool step1Ready() =>
        _senderNameCtrl.text.trim().isNotEmpty &&
        _receiverNameCtrl.text.trim().isNotEmpty;

    final label = switch (_mobileStep) {
      0 => 'Далее · стороны',
      1 => 'Далее · проверка',
      _ => isCreating ? 'Обработка…' : 'Создать перевод',
    };
    final icon = _mobileStep == 2 ? AppIcons.send : AppIcons.arrow_forward;
    final ready = switch (_mobileStep) {
      0 => step0Ready(),
      1 => step1Ready(),
      _ => !isCreating,
    };
    final hint = switch (_mobileStep) {
      0 => step0Blocker(),
      1 => step1Ready() ? null : 'Укажите имена отправителя и получателя',
      _ => null,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_mobileStep == 2 && _submitError != null) ...[
          _buildSubmitErrorBanner(),
          const SizedBox(height: 8),
        ],
        if (hint != null) ...[
          Text(
            hint,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: AppColors.darkTextSecondary),
          ),
          const SizedBox(height: 6),
        ],
        _GradientPrimaryButton(
          label: label,
          icon: icon,
          enabled: ready,
          loading: _mobileStep == 2 && isCreating,
          onPressed: () {
            if (_mobileStep < 2) {
              setState(() => _mobileStep += 1);
            } else {
              _submit(context);
            }
          },
        ),
      ],
    );
  }

  /// Bottom sheet with cash accounts of the active sender branch.
  Future<void> _openMobileAccountSheet(
      BuildContext context, Branch? branch) async {
    if (_fromBranchId == null || _fromAccounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Сначала выберите филиал отправителя'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final dash = context.read<DashboardBloc>().state;
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.darkCard,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        final viewInsets = MediaQuery.viewInsetsOf(ctx);
        return Padding(
          padding: EdgeInsets.only(bottom: viewInsets.bottom),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.darkBorder,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Касса · ${branch?.name ?? '—'}',
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.darkTextPrimary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  AccountPickerGrid(
                    accounts: _fromAccounts,
                    selectedId: _fromAccountId,
                    onSelected: (id) => Navigator.of(ctx).pop(id),
                    balanceLookup: (id) =>
                        (dash.accountBalances[id] ?? 0).toDouble(),
                    columns: 1,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked != null) {
      setState(() {
        _fromAccountId = picked;
        _balanceError = null;
        final m = _fromAccounts.where((a) => a.id == picked);
        if (m.isNotEmpty) {
          _transferCurrency = m.first.currency;
          _toCurrency = m.first.currency;
          if (_commissionMode != CommissionMode.fromAccount) {
            _commissionCurrency = m.first.currency;
          }
          _resetRateInput();
        }
      });
    }
  }

  /// Bottom sheet with a 3-column grid of `toCurrency` options.
  Future<void> _openMobileCurrencySheet(
      BuildContext context, List<String> options) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.darkCard,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.darkBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Валюта получателя',
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.darkTextPrimary,
                  ),
                ),
                const SizedBox(height: 14),
                GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.6,
                  children: [
                    for (final c in options)
                      Material(
                        color: c == _toCurrency
                            ? AppColors.primarySurface
                            : AppColors.darkSurface,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => Navigator.of(ctx).pop(c),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: c == _toCurrency
                                    ? AppColors.primary
                                    : AppColors.darkBorder,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              c,
                              style: GoogleFonts.jetBrainsMono(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: c == _toCurrency
                                    ? AppColors.primary
                                    : AppColors.darkTextPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null) {
      setState(() {
        _toCurrency = picked;
        _resetRateInput();
      });
    }
  }

  Widget _buildSenderSection() {
    return BlocBuilder<DashboardBloc, DashboardState>(
      buildWhen: (prev, curr) => prev.branches != curr.branches,
      builder: (context, dash) {
        final user = context.read<AuthBloc>().state.user;
        final senderBranches = _branches.isNotEmpty
            ? _branches
            : filterBranchesByAccess(dash.branches, user);

        // Бухгалтер ВСЕГДА закреплён за своим филиалом — никакого
        // dropdown'а, даже если он по какой-то причине видит несколько
        // (миграция 025 это запрещает на БД-уровне, тут страховка).
        // Берём первый из его assigned — RPC всё равно отобьёт чужой.
        final isAccountant =
            user != null && !user.role.isAdminOrCreator;
        final pinnedBranch = (isAccountant && senderBranches.isNotEmpty)
            ? senderBranches.first
            : null;

        return _FormSection(
          title: 'Отправитель',
          icon: AppIcons.arrow_upward,
          children: [
            if (pinnedBranch != null)
              InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Филиал отправителя',
                  helperText: 'привязан к вашему профилю',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(AppIcons.lock_outline, size: 18),
                ),
                child: Text(
                  pinnedBranch.name,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              )
            else
              DropdownButtonFormField<String>(
                key: ValueKey(
                  'from-branch-${senderBranches.length}-$_fromBranchId',
                ),
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Филиал отправителя',
                  border: OutlineInputBorder(),
                ),
                initialValue: _fromBranchId != null &&
                        senderBranches.any((b) => b.id == _fromBranchId)
                    ? _fromBranchId
                    : null,
                hint: senderBranches.isEmpty
                    ? const Text('Нет доступных филиалов')
                    : const Text('Выберите филиал'),
                items: senderBranches
                    .map((b) =>
                        DropdownMenuItem(value: b.id, child: Text(b.name)))
                    .toList(),
                onChanged: senderBranches.isEmpty
                    ? null
                    : (v) {
                        setState(() {
                          _fromBranchId = v;
                          _fromAccountId = null;
                          _fromAccounts = [];
                        });
                        if (v != null) _loadAccountsFor(v);
                      },
                validator: (v) => v == null ? 'Выберите филиал' : null,
              ),
            if (senderBranches.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: 4),
                child: Text(
                  'Обратитесь к администратору для назначения филиалов.',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.formFieldGap),
            DropdownButtonFormField<String>(
              key: ValueKey('from-acc-$_fromAccountId-${_fromAccounts.length}'),
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Счёт отправителя',
                border: OutlineInputBorder(),
              ),
              initialValue: _fromAccountId != null &&
                      _fromAccounts.any((a) => a.id == _fromAccountId)
                  ? _fromAccountId
                  : null,
              items: _fromAccounts
                  .map(
                    (a) => DropdownMenuItem(
                      value: a.id,
                      child: Text(
                        CurrencyUtils.withFlag(a.currency, '${a.name} (${a.currency})'),
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                setState(() {
                  _fromAccountId = v;
                  _balanceError = null;
                  if (v != null) {
                    final match = _fromAccounts.where((a) => a.id == v);
                    if (match.isNotEmpty) {
                      final newCurrency = match.first.currency;
                      // Валюта перевода жёстко = валюта счёта. Получение и
                      // комиссия тоже сбрасываются на эту валюту — это
                      // ожидаемое поведение по умолчанию (выбрал сума-счёт —
                      // перевод в сумах). Хочешь cross-currency — поменяй
                      // «Валюта получения» уже ПОСЛЕ выбора счёта.
                      _transferCurrency = newCurrency;
                      _toCurrency = newCurrency;
                      // В режиме fromAccount комиссия привязана к своему
                      // счёту — не трогаем. В остальных режимах подгоняем.
                      if (_commissionMode != CommissionMode.fromAccount) {
                        _commissionCurrency = newCurrency;
                      }
                      _resetRateInput();
                    }
                  }
                });
              },
              validator: (v) => v == null ? 'Выберите счёт' : null,
            ),
        if (_fromAccountId != null)
          BlocBuilder<DashboardBloc, DashboardState>(
            builder: (context, dashState) {
              final balance = dashState.accountBalances[_fromAccountId] ?? 0;
              final isNegative = balance < 0;
              // Берём валюту ПРЯМО из выбранного счёта, а не из
              // `_transferCurrency` — последний обновляется через setState и
              // может застрять на старом значении, если поток счетов пришёл
              // после рендера (race). Авторитет — сам счёт.
              final accountCurrency = _fromAccounts
                  .where((a) => a.id == _fromAccountId)
                  .map((a) => a.currency)
                  .cast<String?>()
                  .firstWhere((_) => true, orElse: () => _transferCurrency) ??
                  _transferCurrency;
              if (isNegative) {
                // Защита от расхождения кэша balances с ledger_entries.
                // Если на счёте отрицательное значение, это почти всегда
                // не реальный овердрафт, а сбившийся кэш. Предупреждаем
                // creator-а сразу — запустить миграцию 031 + audit.
                return Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .error
                          .withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Theme.of(context)
                            .colorScheme
                            .error
                            .withValues(alpha: 0.35),
                        width: 0.6,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(AppIcons.error_outline,
                            size: 16,
                            color: Theme.of(context).colorScheme.error),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Баланс: ${MoneyFormat.formatDouble(balance.toDouble(), accountCurrency, exact: true)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Отрицательный баланс — остаток разошёлся с журналом операций. '
                                'Попросите администратора пересчитать балансы.',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  'Доступно: ${MoneyFormat.formatDouble(balance.toDouble(), accountCurrency, exact: true)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              );
            },
          ),
        const SizedBox(height: AppSpacing.md),
        TextFormField(
          maxLength: FieldLimits.personName,
          buildCounter: FieldLimits.noCounter,
          controller: _senderNameCtrl,
          decoration: const InputDecoration(
            labelText: 'ФИО отправителя',
            border: OutlineInputBorder(),
            prefixIcon: Icon(AppIcons.person_outline, size: 20),
            isDense: true,
          ),
        ),
        const SizedBox(height: AppSpacing.formFieldGap),
        ContactAutocompleteField(
          side: 'sender',
          phoneController: _senderPhoneCtrl,
          nameController: _senderNameCtrl,
          infoController: _senderInfoCtrl,
          label: 'Телефон отправителя',
          hintText: '+7 900 123 45 67',
          onCurrencyPicked: _applyContactCurrency,
        ),
        const SizedBox(height: AppSpacing.formFieldGap),
        TextFormField(
          maxLength: FieldLimits.info,
          buildCounter: FieldLimits.noCounter,
          controller: _senderInfoCtrl,
          decoration: const InputDecoration(
            labelText: 'Доп. инфо отправителя',
            border: OutlineInputBorder(),
            prefixIcon: Icon(AppIcons.info_outline, size: 20),
            isDense: true,
          ),
        ),
          ],
        );
      },
    );
  }

  Widget _buildReceiverSection() {
    return BlocBuilder<DashboardBloc, DashboardState>(
      buildWhen: (prev, curr) => prev.branches != curr.branches,
      builder: (context, dash) {
        final allBranches = _allBranches.isNotEmpty
            ? _allBranches
            : dash.branches;
        final receiverItems = allBranches
            .where((b) => b.id != _fromBranchId)
            .toList();

        return _FormSection(
          title: 'Получатель',
          icon: AppIcons.arrow_downward,
          children: [
            DropdownButtonFormField<String>(
              key: ValueKey(
                'to-branch-${receiverItems.length}-$_toBranchId-$_fromBranchId',
              ),
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Филиал получателя',
                border: OutlineInputBorder(),
              ),
              initialValue: _toBranchId != null &&
                      receiverItems.any((b) => b.id == _toBranchId)
                  ? _toBranchId
                  : null,
              hint: receiverItems.isEmpty
                  ? const Text('Нет других филиалов')
                  : const Text('Выберите филиал'),
              items: receiverItems
                  .map((b) => DropdownMenuItem(value: b.id, child: Text(b.name)))
                  .toList(),
              onChanged: receiverItems.isEmpty
                  ? null
                  : (v) => setState(() => _toBranchId = v),
              validator: (v) => v == null ? 'Выберите филиал' : null,
            ),
        const SizedBox(height: AppSpacing.sm),
        TextFormField(
          maxLength: FieldLimits.note,
          buildCounter: FieldLimits.noCounter,
          controller: _descriptionCtrl,
          decoration: const InputDecoration(
            labelText: 'Назначение платежа',
            hintText: 'Оплата по договору, аванс, возврат...',
            border: OutlineInputBorder(),
            prefixIcon: Icon(AppIcons.description, size: 20),
            isDense: true,
          ),
          maxLines: 2,
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          'Счёт получателя укажет бухгалтер филиала при подтверждении',
          style: TextStyle(
            fontSize: 12,
            color: FormKitStyle.secondaryText(context),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        TextFormField(
          maxLength: FieldLimits.personName,
          buildCounter: FieldLimits.noCounter,
          controller: _receiverNameCtrl,
          decoration: const InputDecoration(
            labelText: 'ФИО получателя',
            border: OutlineInputBorder(),
            prefixIcon: Icon(AppIcons.person_outline, size: 20),
            isDense: true,
          ),
        ),
        const SizedBox(height: AppSpacing.formFieldGap),
        ContactAutocompleteField(
          side: 'receiver',
          phoneController: _receiverPhoneCtrl,
          nameController: _receiverNameCtrl,
          infoController: _receiverInfoCtrl,
          label: 'Телефон получателя',
          hintText: '+998 90 123 45 67',
        ),
        const SizedBox(height: AppSpacing.formFieldGap),
        TextFormField(
          maxLength: FieldLimits.info,
          buildCounter: FieldLimits.noCounter,
          controller: _receiverInfoCtrl,
          decoration: const InputDecoration(
            labelText: 'Доп. инфо получателя',
            border: OutlineInputBorder(),
            prefixIcon: Icon(AppIcons.info_outline, size: 20),
            isDense: true,
          ),
        ),
          ],
        );
      },
    );
  }

  /// Возвращает список валют, доступных для выбранного отправляющего филиала.
  /// Если в настройках филиала задан `supportedCurrencies` — используем его,
  /// иначе — глобальный список (для обратной совместимости).
  List<String> _availableCurrencies({Branch? branch}) {
    final supported = branch?.supportedCurrencies;
    if (supported != null && supported.isNotEmpty) {
      return List<String>.from(supported);
    }
    return CurrencyUtils.supported;
  }

  Widget _buildDetailsSection() {
    return BlocBuilder<DashboardBloc, DashboardState>(
      buildWhen: (a, b) => a.accountBalances != b.accountBalances,
      builder: (context, dash) {
        final cur = _transferCurrency.isEmpty ? 'USD' : _transferCurrency;
        final balance =
            _fromAccountId == null ? null : dash.accountBalances[_fromAccountId];
        return _FormSection(
          title: 'Параметры перевода',
          icon: AppIcons.tune,
          children: [
            // ── Сумма + валюта отправителя в одной строке ──
            // Валюта перевода жёстко привязана к валюте выбранного счёта.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: MoneyField(
                    controller: _amountController,
                    currency: cur,
                    label: 'Сумма к списанию',
                    available: balance == null ? null : _dec(balance),
                    errorText: _balanceError,
                    enabled: !_isSubmitting,
                    onChanged: (_) => setState(() {
                      _balanceError = null;
                      _submitError = null;
                    }),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  flex: 2,
                  child: _LockedCurrencyField(
                    label: 'Валюта',
                    currency: _fromAccountId != null ? _transferCurrency : null,
                    helperText: _fromAccountId != null
                        ? 'из счёта'
                        : 'Выберите счёт',
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            // ── Валюта получения ──
            // Если в настройках выключен флаг «использовать курсы валют»,
            // блок скрыт и валюта получения приравнивается к валюте
            // отправителя. Курс — RateField в блоке ниже.
            BlocBuilder<UserPrefsCubit, UserPrefs>(
              buildWhen: (a, b) => a.useExchangeRates != b.useExchangeRates,
              builder: (context, prefs) {
                if (!prefs.useExchangeRates) {
                  if (_toCurrency != _transferCurrency) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      setState(() {
                        _toCurrency = _transferCurrency;
                        _resetRateInput();
                      });
                    });
                  }
                  return const SizedBox.shrink();
                }
                final receiverBranch = _allBranches
                    .where((b) => b.id == _toBranchId)
                    .cast<Branch?>()
                    .firstWhere((_) => true, orElse: () => null);
                final receiverCurrencies =
                    _availableCurrencies(branch: receiverBranch);
                final isSame = _toCurrency == _transferCurrency;
                return Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _buildCurrencyDropdown(
                          label: 'Валюта получения',
                          value: _toCurrency,
                          options: receiverCurrencies,
                          helperText: isSame
                              ? 'Совпадает с валютой отправителя — конвертация не нужна'
                              : null,
                          onChanged: (v) {
                            setState(() {
                              _toCurrency = v;
                              _resetRateInput();
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),

            // ── Курс, комиссия, кто платит, дилерский режим ──
            _buildMoneyParams(),
          ],
        );
      },
    );
  }

  Widget _buildCurrencyDropdown({
    required String label,
    required String value,
    required List<String> options,
    required ValueChanged<String> onChanged,
    String? helperText,
  }) {
    final opts = List<String>.from(options);
    if (value.isNotEmpty && !opts.contains(value)) opts.insert(0, value);
    final effectiveValue =
        opts.contains(value) ? value : (opts.isNotEmpty ? opts.first : 'USD');
    return DropdownButtonFormField<String>(
      key: ValueKey('curr-dd-$label-$effectiveValue'),
      initialValue: effectiveValue,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        helperText: helperText,
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
      ),
      items: opts
          .map(
            (c) => DropdownMenuItem(
              value: c,
              child: Row(
                children: [
                  Text(CurrencyUtils.flag(c)),
                  const SizedBox(width: 8),
                  Text(c),
                ],
              ),
            ),
          )
          .toList(),
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }

  /// Предварительный расчёт. [receipt] — «чек» в правой колонке широкой
  /// hero-раскладки; иначе — карточка. Выбор — по раскладке, не по теме (D5).
  Widget _buildPreview({bool receipt = false}) {
    return BlocBuilder<DashboardBloc, DashboardState>(
      buildWhen: (a, b) => a.accountBalances != b.accountBalances,
      builder: (context, dash) {
        final balance = (dash.accountBalances[_fromAccountId] ?? 0).toDouble();
        final q = _quote(balance: balance);
        if (!q.amount.isPositive) return const SizedBox.shrink();
        if (receipt) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: _buildReceipt(q),
            ),
          );
        }
        return _buildPreviewCard(q);
      },
    );
  }

  /// «Чек» перевода (широкий экран и шаг «Проверка» на телефоне).
  Widget _buildReceipt(TransferQuote q, {bool compact = false}) {
    final fromBranch = _branchById(_fromBranchId);
    final toBranch = _branchById(_toBranchId);
    final user = context.read<AuthBloc>().state.user;
    return LiveReceiptPreview(
      fromBranchName: fromBranch?.name ?? '—',
      fromBranchCode: fromBranch != null
          ? shortBranchCode(fromBranch.name, explicitCode: fromBranch.code)
          : '—',
      fromCountryFlag: flagForBranchCountry(fromBranch?.address),
      toBranchName: toBranch?.name ?? '—',
      toBranchCode: toBranch != null
          ? shortBranchCode(toBranch.name, explicitCode: toBranch.code)
          : '—',
      toCountryFlag: flagForBranchCountry(toBranch?.address),
      fromCurrency: q.currency,
      toCurrency: q.toCurrency,
      amount: q.amount.toDouble(),
      received: _receivedForDisplay(q),
      rate: q.multiplier?.toDouble() ?? 0,
      commissionLabel: _commissionLabel,
      commission: q.commission.toDouble(),
      commissionCurrency: q.commission.currency,
      commissionPayer: _commissionPayerLabel,
      totalDebit: q.totalDebit.toDouble(),
      senderName: _senderNameCtrl.text.trim(),
      senderPhone: _senderPhoneCtrl.text.trim(),
      receiverName: _receiverNameCtrl.text.trim(),
      receiverPhone: _receiverPhoneCtrl.text.trim(),
      description: _descriptionCtrl.text.trim(),
      operatorName: user?.displayName ?? '—',
      operatorBranchCode: fromBranch?.code ?? '',
      // Стабильный номер черновика (раньше — время, мигал при каждом вводе).
      draftId: 'TR-DRAFT-${_idempotencyKey.substring(0, 8).toUpperCase()}',
      insufficient:
          _fromAccountId != null && q.has(TransferQuoteIssue.insufficientFunds),
      compact: compact,
    );
  }

  /// Карточка «Предварительный расчёт» (классическая форма).
  Widget _buildPreviewCard(TransferQuote q) {
    final scheme = Theme.of(context).colorScheme;
    final secondary = FormKitStyle.secondaryText(context);
    final received = q.receiverGetsConverted;
    final commissionInCur = q.commissionInTransferCurrency;
    final commissionExtra = <String>[
      _commissionPayerLabel,
      if (_commissionType == CommissionType.fixed &&
          _effectiveCommissionCurrency != q.commission.currency &&
          (_commissionValueController.decimal ?? Decimal.zero) > Decimal.zero)
        'введено ${MoneyFormat.format(_commissionValueController.decimal!, _effectiveCommissionCurrency, exact: true)}',
      if (commissionInCur != null && commissionInCur.currency != q.commission.currency)
        '≈ ${commissionInCur.format(exact: true)}',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.25),
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.calculate, size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                'Предварительный расчёт',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                  color: secondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('Получатель получит', style: TextStyle(fontSize: 12, color: secondary)),
          const SizedBox(height: 4),
          Text(
            received == null ? '— ${q.toCurrency}' : received.format(exact: true),
            style: FormKitStyle.amount(context, fontSize: 28, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: AppSpacing.md),
          Divider(height: 1, color: scheme.primary.withValues(alpha: 0.15)),
          const SizedBox(height: AppSpacing.md),
          _BreakdownRow(
            label: 'Спишем со счёта',
            value: q.totalDebit.format(exact: true),
            icon: AppIcons.arrow_upward,
            iconColor: FormKitStyle.negative(context),
          ),
          const SizedBox(height: 6),
          _BreakdownRow(
            label: _commissionLabel,
            value: q.commission.format(exact: true),
            icon: AppIcons.account_balance,
            iconColor: FormKitStyle.warning(context),
            extra: commissionExtra,
          ),
          if (q.isCrossCurrency) ...[
            const SizedBox(height: 6),
            _BreakdownRow(
              label: 'Курс',
              value: q.rate?.label ?? 'не указан',
              icon: AppIcons.swap_horiz,
              iconColor: scheme.primary,
              extra: _rateDeviationText(q),
            ),
          ],
          if (q.balanceAfter != null) ...[
            const SizedBox(height: 6),
            _BreakdownRow(
              label: 'Остаток счёта после',
              value: q.balanceAfter!.format(exact: true),
              icon: AppIcons.account_balance_wallet,
              iconColor: secondary,
            ),
          ],
          if (q.issues.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            _buildIssuesList(q),
          ],
        ],
      ),
    );
  }

  /// «справочник 1 USD = 12 790 UZS (−0.1%)» или null.
  String? _rateDeviationText(TransferQuote q) {
    final r = q.rate;
    final ref = _refRate;
    if (r == null || ref == null || !q.isCrossCurrency) return null;
    try {
      return 'справочник ${ref.label} (${MoneyFormat.percent(r.deviationPercent(ref))})';
    } on ArgumentError {
      return null;
    }
  }

  /// Проблемы расчёта списком (жёлтым — до проведения).
  Widget _buildIssuesList(TransferQuote q) {
    final color = FormKitStyle.warning(context);
    final messages = [
      for (final i in q.issues)
        if (!(i == TransferQuoteIssue.commissionFxMissing && _commissionFxPending))
          q.describe(i),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final m in messages)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(AppIcons.error_outline, size: 13, color: color),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(m, style: TextStyle(fontSize: 11.5, color: color)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSubmitErrorBanner() => FormErrorBanner(
        error: _submitError!,
        title: 'Перевод не создан',
        onDismiss: () => setState(() => _submitError = null),
      );

  Widget _buildSubmitButton(BuildContext context, TransferBlocState state) {
    final isCreating =
        state.status == TransferBlocStatus.creating || _isSubmitting;

    return SizedBox(
      height: 48,
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: isCreating ? null : () => _submit(context),
        icon: isCreating
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : const Icon(AppIcons.send),
        label: Text(isCreating ? 'Обработка...' : 'Создать перевод'),
      ),
    );
  }

  /// Публичная точка входа: ставит синхронный барьер `_isSubmitting` ДО
  /// первого await, затем делегирует в [_doSubmit]. Барьер снимается в
  /// `finally` — кнопка остаётся заблокированной всё время асинхронных
  /// проверок, а после диспатча события блокировку держит `isCreating` из
  /// состояния BLoC. В паре со стабильным `_idempotencyKey` это полностью
  /// исключает двойной дебет при двойном тапе/медленной сети.
  Future<void> _submit(BuildContext context) async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    try {
      await _doSubmit(context);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _doSubmit(BuildContext context) async {
    setState(() => _submitError = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    // Hero-раскладки не имеют валидаторов у выбора маршрута/счёта —
    // проверяем явно, иначе `!` ниже упадёт.
    if (_fromBranchId == null || _toBranchId == null) {
      setState(() => _submitError = 'Выберите филиалы отправителя и получателя');
      return;
    }
    if (_fromAccountId == null) {
      setState(() => _submitError = 'Выберите счёт списания');
      return;
    }
    if (_commissionMode == CommissionMode.fromAccount &&
        _commissionAccountId == null) {
      setState(() {
        _commissionError = 'Выберите счёт для зачисления комиссии';
        _submitError = _commissionError;
      });
      return;
    }

    final balance = _balanceOf(_fromAccountId);
    var q = _quote(balance: balance);

    // Курс пересчёта комиссии ещё не пришёл — догружаем сейчас: серверный
    // private.fx_rate без него откажет «курс не настроен».
    if (q.has(TransferQuoteIssue.commissionFxMissing)) {
      final cur = q.currency;
      final commCur = _effectiveCommissionCurrency;
      final m = await TransferRates.multiplier(commCur, cur);
      if (!mounted) return;
      if (m != null) {
        setState(() {
          _commissionFx = m;
          _fxKey = '$commCur/$cur';
          _commissionFxPending = false;
        });
        q = _quote(balance: balance);
      }
    }

    if (!q.isValid) {
      final insufficient = q.has(TransferQuoteIssue.insufficientFunds);
      setState(() {
        if (insufficient) {
          _balanceError = q.describe(TransferQuoteIssue.insufficientFunds);
        }
        _submitError = [
          ...q.messages,
          if (insufficient)
            'Пополните счёт через «Пополнение филиала» (вкладка «Без источника»).',
          if (q.has(TransferQuoteIssue.commissionFxMissing) ||
              q.has(TransferQuoteIssue.rateMissing))
            'Курсы задаются в разделе «Курсы валют».',
        ].join('\n');
      });
      return;
    }

    // Курс сильно отличается от справочника — нужна явная галочка (на
    // телефоне поле курса на шаге 1, форма его сейчас не проверяет).
    if (_rateNeedsConfirmation) {
      setState(() => _submitError =
          'Курс отличается от справочника больше чем на 5%. Вернитесь к полю '
          'курса и отметьте «Курс подтверждаю».');
      return;
    }

    // D5: подтверждение денежной операции — ВСЕГДА, в любой раскладке и
    // теме (раньше на телефоне в тёмной теме его не было). Суммы — с
    // копейками, «получит» — в валюте получения.
    if (!context.mounted) return;
    final ok = await confirmMoneyOp(
      context,
      title: 'Создать перевод?',
      summary: _confirmSummary(q),
      confirmLabel: 'Создать перевод',
    );
    if (!ok) return;

    // F4 (AML/KYC) — НЕблокирующий предполётный скрин субъекта. Любая
    // ошибка скрина не мешает создать перевод; при срабатывании порога
    // оператор подтверждает вручную и флаг пишется в журнал.
    if (!context.mounted) return;
    final amount = q.amount.toDouble();
    final amlOk =
        await _amlPreflight(context, amount: amount, currency: q.currency);
    if (!amlOk) return;

    if (!context.mounted) return;
    final commissionValue =
        (_commissionValueController.decimal ?? Decimal.zero).toDouble();
    _awaitingCreate = true;
    context.read<TransferBloc>().add(TransferCreateRequested(
          fromBranchId: _fromBranchId!,
          toBranchId: _toBranchId!,
          fromAccountId: _fromAccountId!,
          toAccountId: null,
          toCurrency: q.isCrossCurrency ? q.toCurrency : null,
          amount: amount,
          currency: q.currency,
          // Множитель «валюта перевода → валюта получения» из котировки
          // «1 сильная = X слабой» (RateField).
          exchangeRate: q.isCrossCurrency ? q.multiplier!.toDouble() : 1.0,
          commissionType: _commissionType.name,
          commissionValue: commissionValue,
          commissionCurrency: _effectiveCommissionCurrency,
          commissionMode: _commissionMode.name,
          commissionAccountId: _commissionMode == CommissionMode.fromAccount
              ? _commissionAccountId
              : null,
          idempotencyKey: _idempotencyKey,
          description: _descriptionCtrl.text.trim().isNotEmpty ? _descriptionCtrl.text.trim() : null,
          senderName: _senderNameCtrl.text.trim().isNotEmpty ? _senderNameCtrl.text.trim() : null,
          senderPhone: _senderPhoneCtrl.text.trim().isNotEmpty ? _senderPhoneCtrl.text.trim() : null,
          senderInfo: _senderInfoCtrl.text.trim().isNotEmpty ? _senderInfoCtrl.text.trim() : null,
          receiverName: _receiverNameCtrl.text.trim().isNotEmpty ? _receiverNameCtrl.text.trim() : null,
          receiverPhone: _receiverPhoneCtrl.text.trim().isNotEmpty ? _receiverPhoneCtrl.text.trim() : null,
          receiverInfo: _receiverInfoCtrl.text.trim().isNotEmpty ? _receiverInfoCtrl.text.trim() : null,
          // Dealer mode — только если toggle включён и оба курса валидны.
          buyRate: _dealerBuyValue > 0 && _dealerSellValue > 0 ? _dealerBuyValue : null,
          sellRate: _dealerBuyValue > 0 && _dealerSellValue > 0 ? _dealerSellValue : null,
          baseCurrency:
              _dealerBuyValue > 0 && _dealerSellValue > 0 ? _baseCurrency : null,
        ));
  }

  /// Сводка для подтверждения: маршрут, списание, комиссия, курс,
  /// «получит» в валюте получения, остаток счёта до/после.
  MoneyOpSummary _confirmSummary(TransferQuote q) {
    final fromBranch = _branchById(_fromBranchId);
    final toBranch = _branchById(_toBranchId);
    final account = _fromAccounts.where((a) => a.id == _fromAccountId).firstOrNull;
    final commissionAccount =
        _fromAccounts.where((a) => a.id == _commissionAccountId).firstOrNull;
    final receiver = _receiverNameCtrl.text.trim();
    final warnings = <String>[];
    final r = q.rate;
    final ref = _refRate;
    if (r != null && ref != null && q.isCrossCurrency) {
      try {
        if (r.deviatesFrom(ref)) {
          warnings.add('Курс отличается от справочника (${ref.label}) на '
              '${MoneyFormat.percent(r.deviationPercent(ref))}');
        }
      } on ArgumentError {
        // Справочник другой пары — не сравниваем.
      }
    }
    final commissionHint = switch (_commissionMode) {
      CommissionMode.fromAccount => commissionAccount == null
          ? 'на отдельный счёт'
          : 'на счёт ${accountLabel(commissionAccount)}',
      _ => _commissionPayerLabel,
    };
    return MoneyOpSummary(
      title: '${fromBranch?.name ?? '—'} → ${toBranch?.name ?? '—'}',
      lines: [
        MoneySummaryLine.money(
          'Спишем со счёта',
          q.totalDebit,
          emphasis: true,
          hint: account == null ? null : accountLabel(account),
        ),
        if (q.totalDebit.amount != q.amount.amount)
          MoneySummaryLine.money('Сумма перевода', q.amount),
        if (q.commission.isPositive)
          MoneySummaryLine.money('Комиссия', q.commission, hint: commissionHint),
        if (q.isCrossCurrency && r != null) MoneySummaryLine.text('Курс', r.label),
        if (q.receiverGetsConverted != null)
          MoneySummaryLine.money(
            'Получатель получит',
            q.receiverGetsConverted!,
            emphasis: true,
            hint: receiver.isEmpty ? null : receiver,
          ),
      ],
      balances: [
        if (q.available != null && q.balanceAfter != null)
          BalanceChange(
            label: account == null ? 'Счёт списания' : accountLabel(account),
            before: q.available!,
            after: q.balanceAfter!,
          ),
      ],
      warnings: warnings,
      footnote: 'Сумма спишется со счёта сразу после подтверждения. '
          'Пока перевод не принят, его можно отменить с возвратом на счёт.',
    );
  }

  /// F4 (AML/KYC) — НЕблокирующий скрин субъекта перевода по телефону.
  /// Возвращает true, если можно продолжать. Любая ошибка/недоступность
  /// скрина => true: AML не должен мешать рабочему денежному потоку.
  /// При срабатывании порога показываем предупреждение; если оператор
  /// подтверждает — фиксируем флаг в журнале (best-effort) и продолжаем.
  Future<bool> _amlPreflight(
    BuildContext context, {
    required double amount,
    required String currency,
  }) async {
    final senderPhone = _senderPhoneCtrl.text.trim();
    final receiverPhone = _receiverPhoneCtrl.text.trim();
    final phone = senderPhone.isNotEmpty ? senderPhone : receiverPhone;
    if (phone.isEmpty) return true;
    final subjectName = senderPhone.isNotEmpty
        ? _senderNameCtrl.text.trim()
        : _receiverNameCtrl.text.trim();

    Map<String, dynamic> res;
    try {
      final raw = await Supabase.instance.client.rpc('aml_screen', params: {
        'p_subject_phone': phone,
        'p_amount': amount,
        'p_currency': currency,
        'p_has_id': false,
      }).timeout(const Duration(seconds: 8));
      if (raw is! Map) return true;
      res = Map<String, dynamic>.from(raw);
    } catch (_) {
      return true;
    }

    if (res['flagged'] != true) return true;
    final warnings = <String>[];
    final w = res['warnings'];
    if (w is List) {
      for (final x in w) {
        warnings.add(x.toString());
      }
    }
    if (warnings.isEmpty) return true;

    if (!context.mounted) return true;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(AppIcons.shield, color: AppColors.warning),
        title: const Text('Предупреждение AML / KYC'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Скрин субъекта выявил срабатывания. Это не блокирует '
              'операцию — решение за вами:',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            for (final wn in warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2, right: 6),
                      child: Icon(AppIcons.error_outline,
                          size: 14, color: AppColors.warning),
                    ),
                    Expanded(
                      child:
                          Text(wn, style: const TextStyle(fontSize: 12.5)),
                    ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Создать и отметить'),
          ),
        ],
      ),
    );

    if (proceed != true) return false;

    // Best-effort фиксация флага. transfer_id ещё нет (перевод не
    // создан) — журнал свяжет по телефону/сумме/времени.
    try {
      final high = res['overDaily'] == true || res['overMonthly'] == true;
      await Supabase.instance.client.rpc('aml_record_flag', params: {
        'p_flag_type': 'screening',
        'p_subject_phone': phone,
        if (subjectName.isNotEmpty) 'p_subject_name': subjectName,
        'p_currency': currency,
        'p_amount': amount,
        'p_severity': high ? 'high' : 'medium',
        'p_details': {'warnings': warnings, 'source': 'create_transfer'},
      }).timeout(const Duration(seconds: 8));
    } catch (_) {
      // Журналирование не критично — не мешаем созданию перевода.
    }
    return true;
  }

  double get _dealerBuyValue {
    if (!_dealerMode) return 0;
    return double.tryParse(_buyRateCtrl.text.replaceAll(',', '.')) ?? 0;
  }

  double get _dealerSellValue {
    if (!_dealerMode) return 0;
    return double.tryParse(_sellRateCtrl.text.replaceAll(',', '.')) ?? 0;
  }

  /// Spread profit preview (= amount − (amount/buy)*sell) в валюте перевода.
  double get _dealerSpreadPreview {
    if (!_dealerMode) return 0;
    final amt = _amountController.decimal?.toDouble() ?? 0;
    if (amt <= 0 || _dealerBuyValue <= 0 || _dealerSellValue <= 0) return 0;
    if (_baseCurrency == _transferCurrency) return 0;
    return amt - (amt / _dealerBuyValue) * _dealerSellValue;
  }
}

class _FormSection extends StatelessWidget {
  const _FormSection({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.primary,
                  ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        ...children,
      ],
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({
    required this.label,
    required this.value,
    required this.icon,
    required this.iconColor,
    this.extra,
  });

  final String label;

  /// Уже отформатированное значение (MoneyFormat / Rate.label).
  final String value;
  final IconData icon;
  final Color iconColor;
  final String? extra;

  @override
  Widget build(BuildContext context) {
    final secondary = FormKitStyle.secondaryText(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 14, color: iconColor),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label, style: TextStyle(fontSize: 12.5, color: secondary)),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                value,
                textAlign: TextAlign.end,
                style: FormKitStyle.amount(context, fontSize: 14, fontWeight: FontWeight.w700),
              ),
              if (extra != null && extra!.isNotEmpty)
                Text(
                  extra!,
                  textAlign: TextAlign.end,
                  style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: secondary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LockedCurrencyField extends StatelessWidget {
  const _LockedCurrencyField({
    required this.label,
    required this.currency,
    required this.helperText,
  });

  final String label;
  final String? currency;
  final String helperText;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        helperText: helperText,
        helperMaxLines: 2,
        prefixIcon: const Icon(AppIcons.lock_outline, size: 18),
      ),
      child: Row(
        children: [
          if (currency != null) ...[
            Text(CurrencyUtils.flag(currency!)),
            const SizedBox(width: 8),
            Text(
              currency!,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ] else
            Text(
              '—',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
        ],
      ),
    );
  }
}

/// Серверное «Insufficient funds. Available: X, required: Y» → по-русски,
/// суммы — с копейками валюты счёта.
String _formatInsufficientFundsError(String msg, String currency) {
  final match = RegExp(r'Available:\s*([\d.]+),\s*required:\s*([\d.]+)', caseSensitive: false).firstMatch(msg);
  if (match != null) {
    final avail = Decimal.tryParse(match.group(1) ?? '0') ?? Decimal.zero;
    final req = Decimal.tryParse(match.group(2) ?? '0') ?? Decimal.zero;
    return 'Недостаточно средств: доступно ${MoneyFormat.format(avail, currency, exact: true)}, '
        'нужно ${MoneyFormat.format(req, currency, exact: true)}';
  }
  if (msg.toLowerCase().contains('insufficient')) {
    return 'Недостаточно средств на счёте';
  }
  return msg;
}

/// Дилерская модель: toggle + поля buy/sell rate + base + live preview
/// spread. Идентичен по UX с partner_transfer_dialog._DealerModeToggle.
class _HeroSectionHeading extends StatelessWidget {
  const _HeroSectionHeading({
    required this.title,
    required this.icon,
    this.subtitle,
  });
  final String title;
  final IconData icon;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: AppColors.darkCard,
            border: Border.all(color: AppColors.darkBorder),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 14, color: AppColors.darkTextSecondary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  color: AppColors.darkTextPrimary,
                ),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    subtitle!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.darkTextTertiary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PartyCard extends StatelessWidget {
  const _PartyCard({
    required this.role,
    required this.accent,
    required this.isSender,
    required this.nameCtrl,
    required this.phoneCtrl,
    required this.infoCtrl,
    this.onCurrencyPicked,
  });
  final String role;
  final Color accent;
  final bool isSender;
  final TextEditingController nameCtrl;
  final TextEditingController phoneCtrl;
  final TextEditingController infoCtrl;
  final ValueChanged<String>? onCurrencyPicked;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.darkCard,
        border: Border.all(color: AppColors.darkBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                alignment: Alignment.center,
                child: Icon(
                  isSender ? AppIcons.arrow_upward : AppIcons.arrow_downward,
                  size: 12,
                  color: accent,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                role.toUpperCase(),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: accent,
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(
                height: 1, thickness: 0.6, color: AppColors.darkDivider),
          ),
          _HeroIconField(
            controller: nameCtrl,
            icon: AppIcons.person_outline,
            hint: 'ФИО или организация',
          ),
          const SizedBox(height: 9),
          ContactAutocompleteField(
            side: isSender ? 'sender' : 'receiver',
            phoneController: phoneCtrl,
            nameController: nameCtrl,
            infoController: infoCtrl,
            label: 'Телефон',
            hintText: isSender ? '+7 900 123 45 67' : '+998 90 123 45 67',
            onCurrencyPicked: onCurrencyPicked,
          ),
          const SizedBox(height: 9),
          _HeroIconField(
            controller: infoCtrl,
            icon: AppIcons.info_outline,
            hint: 'Документ (опционально)',
            mono: true,
          ),
        ],
      ),
    );
  }
}

class _HeroIconField extends StatelessWidget {
  const _HeroIconField({
    required this.controller,
    required this.icon,
    required this.hint,
    this.mono = false,
  });
  final TextEditingController controller;
  final IconData icon;
  final String hint;
  final bool mono;
  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      style: mono
          ? const TextStyle(
              fontSize: 13,
              fontFamily: 'JetBrains Mono',
              color: AppColors.darkTextPrimary,
            )
          : const TextStyle(
              fontSize: 13,
              color: AppColors.darkTextPrimary,
            ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(
          fontSize: 13,
          color: AppColors.darkTextDisabled,
        ),
        prefixIcon: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Icon(icon, size: 14, color: AppColors.darkTextTertiary),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 0),
        isDense: true,
        filled: true,
        fillColor: AppColors.darkSurface,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: AppColors.darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: AppColors.darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
        ),
      ),
    );
  }
}

class _GradientPrimaryButton extends StatelessWidget {
  const _GradientPrimaryButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.enabled = true,
    this.loading = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool enabled;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            gradient: enabled ? AppColors.primaryGradient : null,
            color: enabled ? null : AppColors.darkCardHover,
            borderRadius: BorderRadius.circular(10),
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.5),
                      blurRadius: 22,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: enabled ? onPressed : null,
            child: Center(
              child: loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor:
                            AlwaysStoppedAnimation<Color>(AppColors.darkBg),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          icon,
                          size: 16,
                          color: enabled
                              ? AppColors.darkBg
                              : AppColors.darkTextTertiary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: enabled
                                ? AppColors.darkBg
                                : AppColors.darkTextTertiary,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

