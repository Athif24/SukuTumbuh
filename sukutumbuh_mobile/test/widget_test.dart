import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sukutumbuh_mobile/main.dart';

void main() {
  testWidgets('Beranda menampilkan judul SukuTumbuh',
      (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: SukuTumbuhApp()));

    expect(find.text('SukuTumbuh'), findsOneWidget);
  });
}
