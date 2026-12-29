import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frequenza/app/app.dart';
import 'package:frequenza/features/favorites/application/favorites_providers.dart';
import 'package:frequenza/features/radio/application/radio_providers.dart';
import 'package:frequenza/features/radio/domain/radio_station.dart';
import 'package:frequenza/features/radio/presentation/radio_cabinet.dart';
import 'features/radio/radio_controller_test.dart';
import 'features/favorites/favorites_test.dart';

void expectKeysInsideRadio(WidgetTester tester) {
  final radio = tester.getRect(find.byType(RadioCabinet));
  for (final key in ['radio-key-play', 'radio-key-save']) {
    final rect = tester.getRect(find.byKey(ValueKey(key)));
    expect(
      radio.contains(rect.topLeft) && radio.contains(rect.bottomRight),
      isTrue,
      reason: '$key outside the radio',
    );
    expect(rect.height, greaterThanOrEqualTo(44));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
    'knob tunes; save persists; favorite selection starts the station',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final repository = FakeRadioRepository()..stationToReturn = station;
      final audio = FakeAudioService();
      addTearDown(audio.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            radioRepositoryProvider.overrideWithValue(repository),
            radioAudioServiceProvider.overrideWithValue(audio),
            favoritesRepositoryProvider.overrideWithValue(MemoryFavorites()),
          ],
          child: const StarterApp(locale: Locale('it')),
        ),
      );
      await tester.pumpAndSettle();
      expect(audio.lastPlayedStation, isNull);
      expect(find.text('Dove andiamo?'), findsOneWidget);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpAndSettle();
      final cabinet = find.byType(RadioCabinet);
      final initialSize = tester.getSize(cabinet);
      tester.view.physicalSize = const Size(620, 900);
      await tester.pumpAndSettle();
      // Wider screens widen the radio, up to its maximum.
      expect(tester.getSize(cabinet).width, 420);
      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(cabinet), initialSize);
      expect(find.text('Tocca la manopola per cambiare radio'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tune-knob')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 999));
      expect(audio.landed, isEmpty);
      expect(audio.tuningSoundActive, isTrue);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Radio'), findsOneWidget);
      expect(audio.tuningSoundActive, isFalse);
      expect(tester.getSize(cabinet), initialSize);
      final speaker = tester.getRect(
        find.byKey(const ValueKey('radio-speaker')),
      );
      final dial = tester.getRect(
        find.byKey(const ValueKey('radio-dial-face')),
      );
      expect(dial.size, speaker.size);
      expect(dial.center.dy, speaker.center.dy);
      expect(find.byKey(const ValueKey('route-map')), findsOneWidget);
      audio.trackTitles.add('Artista — Titolo');
      await tester.pumpAndSettle();
      expect(find.text('Artista — Titolo'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tune-knob')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Artista — Titolo'), findsNothing);
      expect(find.byType(Scrollable), findsNothing);
      expect(find.byTooltip('Salva').hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('radio-key-save')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Salvata'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('favorites-open')));
      await tester.pumpAndSettle();
      expect(find.text('Le tue frequenze'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('favorite-play-id')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Le tue frequenze'), findsNothing);
      expect(audio.lastPlayedStation?.id, 'id');
      expect(tester.binding.hasScheduledFrame, isFalse);
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.tap(find.byKey(const ValueKey('radio-key-play')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('route-map')), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.tap(find.byTooltip('Impostazioni'));
      await tester.pumpAndSettle();
      expect(find.byType(DraggableScrollableSheet), findsOneWidget);
      expect(find.text('Aspetto'), findsOneWidget);
      expect(find.text('Aspetto e lingua della radio.'), findsNothing);
      await tester.tap(find.text('Scuro'));
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('Aspetto'))).brightness,
        Brightness.dark,
      );
      // Each language in its own name, marked by its code.
      expect(find.text('Italiano'), findsOneWidget);
      expect(find.text('IT'), findsOneWidget);
      expect(find.text('EN'), findsOneWidget);
      expect(find.byIcon(Icons.language), findsNothing);
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Italiano'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Appearance'), findsNothing);
      expect(find.text('Next stop: anywhere'), findsOneWidget);
      expect(tester.getSize(cabinet), initialSize);
      expect(find.byType(Scrollable), findsNothing);
    },
  );
  testWidgets('travel radio remains usable with narrow screen and 200% text', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(tester.view.resetPadding);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final audio = FakeAudioService();
    addTearDown(audio.dispose);
    final saved = MemoryFavorites()
      ..items = const [
        RadioStation(
          id: 'long',
          name: 'Una stazione dal nome molto lungo da mostrare senza tagli',
          streamUrl: 'https://example.com/live',
          country: 'Italia',
          countryCode: 'IT',
        ),
      ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          radioRepositoryProvider.overrideWithValue(
            FakeRadioRepository()..stationToReturn = saved.items.single,
          ),
          radioAudioServiceProvider.overrideWithValue(audio),
          favoritesRepositoryProvider.overrideWithValue(saved),
        ],
        child: const StarterApp(locale: Locale('it')),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(Scrollable), findsNothing);
    final credits = find.text('WEB RADIO · SENZA CONFINI');
    final nextStop = find.text('Prossima fermata: ovunque');
    expect(nextStop.hitTestable(), findsOneWidget);
    expect(
      tester.getRect(nextStop).bottom,
      lessThan(tester.getRect(find.byType(RadioCabinet)).top),
    );
    expect(
      tester.getRect(credits).top,
      greaterThan(tester.getRect(find.byType(RadioCabinet)).bottom),
    );
    expect(credits.hitTestable(), findsOneWidget);
    expect(
      find.byKey(const ValueKey('tune-knob')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byTooltip('Salva').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Riprendi').hitTestable(), findsOneWidget);
    expectKeysInsideRadio(tester);
    await tester.tap(find.byKey(const ValueKey('tune-knob')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Pausa').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Salvata').hitTestable(), findsOneWidget);
    expectKeysInsideRadio(tester);
    expect(
      // On air, the station's local time takes the bars' place.
      find.byIcon(Icons.schedule).hitTestable(),
      findsOneWidget,
    );
    tester.view.physicalSize = const Size(640, 320);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(credits.hitTestable(), findsOneWidget);
    expect(nextStop.hitTestable(), findsOneWidget);
    expect(
      find.byKey(const ValueKey('tune-knob')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byTooltip('Salvata').hitTestable(), findsOneWidget);
    expectKeysInsideRadio(tester);
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('favorites-open')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('favorite-play-long')),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('favorite-play-long')),
        matching: find.textContaining('Una stazione dal nome'),
      ),
      findsOneWidget,
    );
  });
  testWidgets('the last saved favorite comes first', (tester) async {
    final favorites = MemoryFavorites()
      ..items = [station, station.copyWith(id: 'newer', name: 'Più recente')];
    final audio = FakeAudioService();
    addTearDown(audio.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          radioRepositoryProvider.overrideWithValue(FakeRadioRepository()),
          radioAudioServiceProvider.overrideWithValue(audio),
          favoritesRepositoryProvider.overrideWithValue(favorites),
        ],
        child: const StarterApp(locale: Locale('it')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('favorites-open')));
    await tester.pumpAndSettle();
    final newer = tester.getTopLeft(
      find.byKey(const ValueKey('favorite-play-newer')),
    );
    final older = tester.getTopLeft(
      find.byKey(const ValueKey('favorite-play-id')),
    );
    expect(newer.dy, lessThan(older.dy));
  });
  testWidgets(
    'favorites recover from load failure and can be removed from the sheet',
    (tester) async {
      final favorites = MemoryFavorites()
        ..items = [station]
        ..failLoad = true;
      final audio = FakeAudioService();
      addTearDown(audio.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            radioRepositoryProvider.overrideWithValue(FakeRadioRepository()),
            radioAudioServiceProvider.overrideWithValue(audio),
            favoritesRepositoryProvider.overrideWithValue(favorites),
          ],
          child: const StarterApp(locale: Locale('it')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('favorites-open')));
      await tester.pumpAndSettle();
      expect(find.text('Riprova'), findsOneWidget);
      favorites.failLoad = false;
      await tester.tap(find.text('Riprova'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('favorite-play-id')), findsOneWidget);
      await tester.tap(find.byTooltip('Rimuovi dai preferiti'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('favorite-play-id')), findsNothing);
      expect(
        find.text(
          'Ancora nessun posto in cui tornare. Premi il cuore sulla radio quando ne trovi uno.',
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets('undo puts a removed favorite back in its place', (tester) async {
    final favorites = MemoryFavorites()
      ..items = [
        for (final id in ['a', 'b', 'c'])
          station.copyWith(id: id, name: 'Radio $id'),
      ];
    final audio = FakeAudioService();
    addTearDown(audio.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          radioRepositoryProvider.overrideWithValue(FakeRadioRepository()),
          radioAudioServiceProvider.overrideWithValue(audio),
          favoritesRepositoryProvider.overrideWithValue(favorites),
        ],
        child: const StarterApp(locale: Locale('it')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('favorites-open')));
    await tester.pumpAndSettle();
    final rowOfB = find
        .ancestor(
          of: find.byKey(const ValueKey('favorite-play-b')),
          matching: find.byType(Row),
        )
        .first;

    await tester.tap(
      find.descendant(
        of: rowOfB,
        matching: find.byTooltip('Rimuovi dai preferiti'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('favorite-play-b')), findsNothing);
    expect(find.text('Radio rimossa dai preferiti'), findsOneWidget);
    expect([for (final s in favorites.items) s.id], ['a', 'c']);

    await tester.tap(find.widgetWithText(SnackBarAction, 'Annulla'));
    await tester.pumpAndSettle();

    expect([for (final s in favorites.items) s.id], ['a', 'b', 'c']);
    expect(find.byKey(const ValueKey('favorite-play-b')), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('favorite-play-c'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('favorite-play-b'))).dy,
      ),
    );
  });
  testWidgets(
    'favorites button shows a list and keeps its count in the tooltip',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final audio = FakeAudioService();
      addTearDown(audio.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            radioRepositoryProvider.overrideWithValue(FakeRadioRepository()),
            radioAudioServiceProvider.overrideWithValue(audio),
            favoritesRepositoryProvider.overrideWithValue(
              MemoryFavorites()..items = [station],
            ),
          ],
          child: const StarterApp(locale: Locale('it')),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('favorites-open'));
      // The heart belongs to the save key alone: the list is where it saves.
      expect(
        find.descendant(
          of: button,
          matching: find.byIcon(Icons.queue_music_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: button,
          matching: find.byIcon(Icons.favorite_border),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: button, matching: find.byType(Badge)),
        findsNothing,
      );
      expect(find.text('Preferiti · 1'), findsNothing);
      expect(find.byTooltip('Preferiti · 1'), findsOneWidget);
    },
  );
  testWidgets('saving a station updates the favorites tooltip', (tester) async {
    final audio = FakeAudioService();
    addTearDown(audio.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          radioRepositoryProvider.overrideWithValue(
            FakeRadioRepository()..stationToReturn = station,
          ),
          radioAudioServiceProvider.overrideWithValue(audio),
          favoritesRepositoryProvider.overrideWithValue(MemoryFavorites()),
        ],
        child: const StarterApp(locale: Locale('it')),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Preferiti · 0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tune-knob')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(const ValueKey('radio-key-save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byTooltip('Preferiti · 1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets('radio keys do nothing before the first station', (tester) async {
    final favorites = MemoryFavorites();
    final audio = FakeAudioService();
    addTearDown(audio.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          radioRepositoryProvider.overrideWithValue(FakeRadioRepository()),
          radioAudioServiceProvider.overrideWithValue(audio),
          favoritesRepositoryProvider.overrideWithValue(favorites),
        ],
        child: const StarterApp(locale: Locale('it')),
      ),
    );
    await tester.pumpAndSettle();
    for (final key in ['radio-key-play', 'radio-key-save']) {
      expect(
        tester.getSemantics(find.byKey(ValueKey(key))),
        containsSemantics(
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
        ),
      );
      await tester.tap(find.byKey(ValueKey(key)), warnIfMissed: false);
      await tester.pumpAndSettle();
    }
    expect(favorites.items, isEmpty);
    expect(audio.lastPlayedStation, isNull);
  });
  testWidgets('saved heart uses the primary colour; play key is not a toggle', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'app.themeMode': 'dark'});
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final audio = FakeAudioService();
    addTearDown(audio.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          radioRepositoryProvider.overrideWithValue(
            FakeRadioRepository()..stationToReturn = station,
          ),
          radioAudioServiceProvider.overrideWithValue(audio),
          favoritesRepositoryProvider.overrideWithValue(
            MemoryFavorites()..items = [station],
          ),
        ],
        child: const StarterApp(locale: Locale('it')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tune-knob')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('radio-key-save'));
    final scheme = Theme.of(tester.element(save)).colorScheme;
    expect(Theme.of(tester.element(save)).brightness, Brightness.dark);
    final heart = tester.widget<Icon>(
      find.descendant(of: save, matching: find.byType(Icon)),
    );
    expect(heart.icon, Icons.favorite);
    expect(heart.color, scheme.primary);
    final play = find.byKey(const ValueKey('radio-key-play'));
    expect(
      tester.getSemantics(play),
      isNot(containsSemantics(hasToggledState: true)),
    );
    await tester.tap(play);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(play),
      containsSemantics(label: 'Riprendi', hasToggledState: false),
    );
  });
  for (final (width, expected) in [
    (390.0, 343.0),
    (320.0, 281.0),
    (430.0, 378.0),
  ]) {
    testWidgets('at $width points the radio and the header follow the screen', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final audio = FakeAudioService();
      addTearDown(audio.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            radioRepositoryProvider.overrideWithValue(FakeRadioRepository()),
            radioAudioServiceProvider.overrideWithValue(audio),
            favoritesRepositoryProvider.overrideWithValue(MemoryFavorites()),
          ],
          child: const StarterApp(locale: Locale('it')),
        ),
      );
      await tester.pumpAndSettle();
      final radio = tester.getRect(find.byType(RadioCabinet));
      expect(radio.width, moreOrLessEquals(expected, epsilon: .5));
      expect(radio.center.dx, moreOrLessEquals(width / 2, epsilon: .5));
      final heading = tester.getRect(find.text('frequenza'));
      expect(heading.left, moreOrLessEquals(radio.left, epsilon: .5));
      final favorites = tester.getRect(
        find.byKey(const ValueKey('favorites-open')),
      );
      final diary = tester.getRect(find.byKey(const ValueKey('diary-open')));
      expect(favorites.width, moreOrLessEquals(48, epsilon: .01));
      expect(favorites.height, moreOrLessEquals(48, epsilon: .01));
      expect(diary.left - favorites.right, moreOrLessEquals(4, epsilon: .5));
      final settings = tester.getRect(find.byTooltip('Impostazioni'));
      expect(settings.right, moreOrLessEquals(radio.right, epsilon: .5));
    });
  }
}
