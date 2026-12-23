import 'package:flutter_test/flutter_test.dart';

import 'package:ethnocount/presentation/clients/widgets/create_client_form.dart';

void main() {
  group('displayClientPhone', () {
    test('E.164 показывается сгруппированным', () {
      final shown = displayClientPhone('+998901234567');
      expect(shown, startsWith('+998'));
      expect(shown, contains(' '));
      expect(shown.replaceAll(RegExp(r'\D'), ''), '998901234567');
    });

    test('старые записи в произвольном виде — как есть', () {
      expect(displayClientPhone('звонить через офис'), 'звонить через офис');
      expect(displayClientPhone(''), '');
    });
  });
}
