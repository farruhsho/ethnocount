# Form Kit

Тонкий набор полей и каркасов форм поверх Material 3, без `flutter_form_builder`
и `reactive_forms`. Все поля — обычные `FormField`, работают внутри существующего
`Form(key: _formKey)` и проверяются `_formKey.currentState!.validate()`.

```dart
import 'package:ethnocount/presentation/common/forms/form_kit.dart';
// form_kit.dart реэкспортирует ядро денег: Decimal, Money, Rate,
// MoneyParser, MoneyFormat, CurrencyCatalog.
```

## Ядро денег (`lib/core/money`)

| Что | Зачем |
|---|---|
| `CurrencyCatalog.of('UZS').minorUnits` | точность валюты: UZS/KZT/KGS — 0, остальные — 2. AED показывается как «AED» |
| `MoneyParser.parse(text)` / `tryParse` | «1 234,56», «1,234.56», «12 500 сум» → `Decimal`. Минус запрещён (флаг `allowNegative`), предел 1e12, NaN/Inf невозможны |
| `MoneyFormat.format(value, 'USD')` | «1 234.50 USD»: группы через U+202F, точка — десятичный разделитель, минус «−». В сводках копейки не теряются |
| `Money(amount, currency)` | сумма с валютой: `+`, `-`, сравнения, `format()`, `toApiString()` для RPC |
| `Rate` | курс «1 сильная = X слабой» по `CurrencyTier`. `Rate.fromMultiplier(from:, to:, multiplier:)` — из `transfers.exchange_rate`; `rate.multiplier(from, to)` — обратно для RPC; `deviationPercent(ref)` — отклонение от справочника |

Деньги считаем в `Decimal`. В `double` переводим только на границе со старым
кодом (`Money.toDouble()`, `MoneyEditingController.doubleValue`).

## Поля

### MoneyField — сумма

```dart
final _amount = MoneyEditingController();

MoneyField(
  controller: _amount,
  currency: account.currency,          // точность и суффикс
  available: Decimal.parse('${account.balance}'), // «Доступно: …» + кнопка «Макс.»
  onChanged: (v) => context.read<XBloc>().add(AmountChanged(v)),
)
// значение: _amount.decimal (Decimal?) или _amount.doubleValue
```

* Цифровая клавиатура с точкой, группировка на лету, курсор не прыгает.
  «,» превращается в «.», вставка «1 234 567,89 ₽» разбирается.
* Ошибки у поля по-русски: пусто, не число, ноль, минус, лишние копейки
  («Для UZS копейки не используются»), «Недостаточно средств: доступно 99.50 USD».
* Остаток к выдаче: `max: remaining, maxErrorText: 'Не больше остатка к выдаче: …'`.
* Своя проверка: `validator: (Decimal v) => …`. Ошибка от сервера: `errorText:`.
* Без виджета: `MoneyField.validateText(text, currency: 'USD', available: …)`.
* Для старого кода подойдёт и `MoneyInputFormatter(maxFractionDigits: 2)` в
  `inputFormatters` обычного `TextFormField`.

### RateField — курс

```dart
RateField(
  from: fromCurrency, to: toCurrency,
  initialRate: transfer.exchangeRate == null ? null
      : Rate.fromMultiplierDouble(from: fromCurrency, to: toCurrency,
          multiplier: transfer.exchangeRate!),
  reference: marketRate,               // Rate из справочника, любой стороной
  onChanged: (rate) => _rate = rate,   // rate?.multiplier(from, to) — для RPC
)
```

* Подпись всегда «1 USD = [ ] UZS», даже если операция идёт UZS → USD.
  Множитель 0.00724637681 показывается как «1 RUB = 138 UZS».
* Под полем: обратный курс и «справочник 12 790 (−0.1%)», кнопка
  «Подставить из справочника».
* Отклонение больше 5% (`deviationThreshold:`) — жёлтое предупреждение с
  галочкой «Курс подтверждаю». Это мягкая проверка: сохранить нельзя, пока
  галочка не стоит, но курс не блокируется. `requireConfirmation: false` —
  только предупреждение, без галочки.
* Одна валюта — поле неактивно и показывает «1».

### PhoneField — телефон

```dart
PhoneField(
  controller: _phone,
  defaultCountry: PhoneCountry.forCurrency(branch.baseCurrency) ?? PhoneCountry.uz,
  isRequired: true,
  onChanged: (e164) => _phoneE164 = e164, // '+998901234567' или null
)
// при сохранении: PhoneField.e164Of(_phone.text, defaultCountry: …)
```

* Страны: UZ RU KZ KG TJ TR AE CN, выбор кнопкой-флагом слева. Если номер
  начинается с «+», страна определяется сама.
* Местные форматы: «8 900 …» → +7; 9 цифр при UZ → +998, при KG → +996;
  «0555 …» (KG), «0532 …» (TR), «050 …» (AE) — со снятием «0».
* Длина проверяется через `phone_numbers_parser`; ошибка:
  «Номер для Узбекистана: +998 XX XXX XX XX».
* При потере фокуса номер переформатируется в «+998 90 123 45 67».
  Хранить в БД — E.164 (`onChanged` / `e164Of`).
* Без виджета: `PhoneNormalizer.normalize(raw, defaultCountry: …)`.

### SearchSelect<T> — выбор из списка

```dart
SearchSelect<Branch>(
  label: 'Филиал',
  items: branches,
  value: _branch,
  itemLabel: (b) => b.name,
  itemSubtitle: (b) => b.city,
  itemKey: (b) => b.id,
  recentKey: 'transfer.to_branch',       // «Недавние» в SharedPreferences
  requiredMessage: 'Выберите филиал',
  onChanged: (b) => setState(() => _branch = b),
)
```

* На телефоне — нижний лист с поиском, на ПК — диалог с поиском.
* Клавиатура: фокус на поле + Enter / пробел / ↓ / Alt+↓ открывают список;
  начатый ввод сразу уходит в поиск; ↑/↓ — выбор; Enter — подтвердить; Esc — закрыть.
* «Недавние» (до 5 штук) — сверху. Работает по `recentKey` или по готовому
  списку `recentItems`.
* `onCreateNew: (query) async => …` добавляет пункт «+ Создать «запрос»».
* Поиск без учёта регистра и «ё/е»; свой — `matcher: (item, query) => …`.

### DateRangeField — период

```dart
DateRangeField(
  value: _range,
  onChanged: (r) => setState(() => _range = r),
)
// запрос: final p = _range!.toUtcHalfOpen();
//   .gte('created_at', p.from.toIso8601String())
//   .lt('created_at', p.toExclusive.toIso8601String())
```

* Пресеты: Сегодня, Вчера, 7 дней, Месяц, Прошлый месяц.
* Календарь на русском, неделя с понедельника — даже если в `MaterialApp`
  не подключены `localizationsDelegates`.
* Конец периода всегда полуинтервалом `[start, end + 1 день)`: последний день
  входит целиком, без `23:59:59`.

### ReasonField — причина

```dart
ReasonField(
  controller: _reason,
  minLength: 3,
  quickReasons: const ['Ошибка в сумме', 'Дубль', 'Клиент отказался'],
)
```

Обязательная причина: «Укажите причину (минимум 3 символа) — она попадёт в журнал».
Шаблоны-чипы подставляют текст.

## Каркас формы

### showAppForm + AppFormLayout + FormActionBar

```dart
final ok = await showAppForm<bool>(
  context: context,
  title: 'Пополнение клиента',
  size: AppFormSize.medium,
  builder: (_) => BlocProvider.value(value: bloc, child: const _TopUpForm()),
);

// внутри _TopUpForm.build:
return AppFormLayout(
  isDirty: _dirty,                              // спросит перед закрытием
  banner: _error == null ? null : FormErrorBanner(error: _error, onRetry: _submit),
  actionBar: FormActionBar(
    primaryLabel: 'Провести',
    onPrimary: _canSubmit ? _submit : null,
    disabledReason: _canSubmit ? null : 'Выберите счёт списания',
    loading: _submitting,
  ),
  child: Form(key: _formKey, child: Column(children: [...])),
);
```

* Ширина окна < 600 — полноэкранная страница, панель действий внизу над
  клавиатурой. 600–1199 — диалог. ≥ 1200 — правая боковая панель.
  `sidePanelOnDesktop: false` — диалог и на ПК. Текущий режим — `AppFormScope.of(context)`.
* Клавиши: Ctrl/⌘+Enter — основное действие, Esc — «Отмена». Если есть
  несохранённые изменения (`isDirty`), появится вопрос «Отменить изменения?».
  Во время `loading` клавиши не срабатывают — двойной отправки нет.
* Основная кнопка справа, «Отмена» слева. На телефоне кнопки высотой 52.
* Для формы на отдельной странице (go_router) — тот же `AppFormLayout` в `body`.
* В обработчике кнопки вместо `_formKey.currentState!.validate()` — `validateAppForm(_formKey)`:
  та же проверка плюс прокрутка и фокус к верхнему полю с ошибкой.

### confirmMoneyOp + MoneyOpSummary — подтверждение денежной операции

```dart
final done = await confirmMoneyOp(
  context,
  title: 'Провести пополнение?',
  summary: MoneyOpSummary(
    lines: [
      MoneySummaryLine.money('Зачислим', Money(amount, 'USD'), emphasis: true),
      MoneySummaryLine.text('Курс', rate.label),
    ],
    balances: [
      BalanceChange(label: 'Кошелёк USD', before: Money(before, 'USD'), after: Money(after, 'USD')),
    ],
    warnings: [if (big) 'Крупная сумма — проверьте документы'],
  ),
  onConfirm: () => repo.topUp(...),   // бросает исключение при ошибке
);
if (done && context.mounted) Navigator.of(context).pop(true);
```

* Суммы — полностью, с копейками. Строка «было → станет» с цветной разницей.
* С `onConfirm` окно не закроется, пока операция не прошла: идёт индикатор,
  при ошибке видна `FormErrorBanner` («Операция не проведена») и можно повторить.
  Результат `true` — только при успехе. Без `onConfirm` — просто «Провести / Назад».
* На ПК — диалог, на телефоне — нижний лист. Фокус на кнопке «Провести».

### FormErrorBanner + humanizeError — ошибки

```dart
try { ... } catch (e) { setState(() => _error = e); }
FormErrorBanner(error: _error, onRetry: _submit, onDismiss: () => setState(() => _error = null))
// для SnackBar: context.showSnackBar(humanizeError(e), isError: true);
```

* Никаких имён RPC, миграций и сырых исключений в тексте. Технические подробности
  спрятаны под «Подробнее» (их можно скопировать для поддержки).
* Сетевые ошибки — понятным языком: «Нет связи с сервером… попробуйте другую сеть
  (Wi-Fi / мобильная)», плюс «Введённые данные не потеряны — можно повторить».
* Таймаут: «Операция могла пройти — проверьте журнал, прежде чем повторять».
* Понимает `PostgrestException`, `AuthException`, `FunctionException`,
  `ClientException`, `TimeoutException` и `Failure` из `core/errors/failures.dart`.
  Понятный русский текст из `RAISE EXCEPTION` показывается как есть.
* `describeError(e)` возвращает `HumanError` с `kind`, `isNetwork`, `mayHaveSucceeded`.

## Стиль

Цвета и шрифты берутся из `AppColors` / `AppTypography` (dark-fintech). Суммы —
JetBrains Mono с табличными цифрами (`FormKitStyle.amount(context)`). Иконки —
только `AppIcons`.
