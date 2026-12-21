import 'package:flutter/painting.dart';

import 'package:ethnocount/core/theme/app_text_theme.dart';

/// Удобные модификаторы `TextStyle`.
extension TextStyleX on TextStyle {
  /// Табличные цифры (`tnum`) — для сумм, курсов, колонок таблиц.
  /// Уже заданные OpenType-фичи сохраняются.
  TextStyle get tabular => withTabularFigures(this);
}
