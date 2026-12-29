import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app_test.dart' show expectKeysInsideRadio;
import 'radio_journey_page_test.dart' show fip, landFlight, openRadio;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({'app.welcomeRevision': 2});
    await EasyLocalization.ensureInitialized();
  });

  Finder hours24() => find.bySemanticsLabel(RegExp(r'^\d\d:\d\d ora locale$'));
  Finder hours12() =>
      find.bySemanticsLabel(RegExp(r'^\d{1,2}:\d\d [AP]M ora locale$'));

  Future<void> onAir(WidgetTester tester) async {
    final audio = await openRadio(tester, fip);
    await tester.tap(find.byKey(const ValueKey('tune-knob')));
    await tester.pump();
    await landFlight(tester, audio);
  }

  Future<void> choose(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip('Impostazioni'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text(label),
      find.byType(Scrollable).last,
      const Offset(0, -100),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(195, 10));
    await tester.pumpAndSettle();
  }

  testWidgets('the settings switch the local time to 12 hours and back', (
    tester,
  ) async {
    await onAir(tester);
    expect(hours24(), findsOneWidget);
    await choose(tester, '12 ore (AM/PM)');
    expect(hours12(), findsOneWidget);
    expect(hours24(), findsNothing);
    await choose(tester, '24 ore');
    expect(hours24(), findsOneWidget);
    expect(hours12(), findsNothing);
  });

  testWidgets('the 12-hour time fits the small radio with large text', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'app.welcomeRevision': 2,
      'app.hourFormat': 'h12',
    });
    await onAir(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final size in const [Size(360, 640), Size(320, 720), Size(800, 420)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
      expect(hours12(), findsOneWidget, reason: '$size');
      expectKeysInsideRadio(tester);
    }
  });
}
