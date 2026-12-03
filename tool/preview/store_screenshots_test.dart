// Explicit Play Store screenshot generator, not part of the test suite.
// Run: flutter test tool/preview/store_screenshots_test.dart
//
// Renders the real app with demo data at 390×844, then frames each page with
// a headline on a 1080×1920 canvas in fastlane/metadata/android/*/images.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frequenza/app/app.dart';
import 'package:frequenza/features/analytics/application/analytics_providers.dart';
import 'package:frequenza/features/diary/application/diary_providers.dart';
import 'package:frequenza/features/favorites/application/favorites_providers.dart';
import 'package:frequenza/features/radio/application/radio_controller.dart';
import 'package:frequenza/features/radio/application/radio_providers.dart';
import 'package:frequenza/features/radio/domain/journey.dart';
import 'package:frequenza/features/radio/domain/radio_session.dart';
import 'package:frequenza/features/songs/application/saved_songs.dart';
import 'package:frequenza/features/songs/domain/saved_song.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../test/features/analytics/recording_analytics.dart';
import '../../test/features/diary/listen_recorder_test.dart' show MemoryDiary;
import '../../test/features/favorites/favorites_test.dart' show MemoryFavorites;
import '../../test/features/radio/radio_bar_test.dart' show BarRadio;
import '../../test/features/radio/radio_controller_test.dart';
import '../../test/features/songs/saved_songs_test.dart' show MemorySongs;
import 'capture_test.dart' show examples, fip;

const _app = Size(390, 844);
const _canvas = Size(540, 960);
const _background = Color(0xFF212A26);
const _kicker = Color(0xFFE8957A);
const _headline = Color(0xFFEFEDDF);
const _subtitle = Color(0xFFB7BCB1);
const _bezel = Color(0xFF3B4A40);

/// Headline and subtitle of each screenshot, per language.
const _copy = {
  'it': {
    'radio': (
      'Gira la manopola.\nAtterri in un altro paese.',
      'Una radio in diretta, ovunque nel mondo:\nla rotta, i chilometri e l\'ora locale.',
    ),
    'diary': (
      'Il tuo diario\ndi viaggio.',
      'La mappa si accende dei paesi\nche hai ascoltato, e per quanto.',
    ),
    'favorites': (
      'Le radio che ami,\na portata di cuore.',
      'Un tocco sul cuore e la stazione\nfinisce tra i preferiti.',
    ),
    'songs': (
      'Le canzoni che senti,\nsalvate con un tocco.',
      'Poi le ritrovi su Spotify,\nYouTube o Amazon Music.',
    ),
    'light': (
      'Di giorno o di notte,\nla radio è con te.',
      'Tema chiaro o scuro, e la musica\ncontinua a schermo spento.',
    ),
  },
  'en': {
    'radio': (
      'Turn the dial.\nLand in another country.',
      'A live station anywhere in the world:\nthe route, the distance and the local time.',
    ),
    'diary': (
      'Your travel\ndiary.',
      'The map lights up with the countries\nyou have listened to, and for how long.',
    ),
    'favorites': (
      'The stations you love,\none heart away.',
      'One tap on the heart saves\nthe station to your favourites.',
    ),
    'songs': (
      'The songs you hear,\nsaved with one tap.',
      'Find them later on Spotify,\nYouTube or Amazon Music.',
    ),
    'light': (
      'Day or night,\nthe radio comes along.',
      'Light or dark theme, and the music\nkeeps playing with the screen off.',
    ),
  },
};

const _order = ['radio', 'diary', 'favorites', 'songs', 'light'];

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT']!;
  ByteData font(String path) =>
      ByteData.sublistView(File('$flutterRoot/$path').readAsBytesSync());
  final roboto = FontLoader('Roboto');
  for (final weight in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(
      Future.value(
        font('bin/cache/artifacts/material_fonts/Roboto-$weight.ttf'),
      ),
    );
  }
  await roboto.load();
  await (FontLoader('monospace')..addFont(
        Future.value(
          font(
            'bin/cache/dart-sdk/bin/resources/devtools/assets/fonts/Roboto_Mono/RobotoMono-Regular.ttf',
          ),
        ),
      ))
      .load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

class _Frame extends StatelessWidget {
  const _Frame({required this.shot, required this.copy});

  final ui.Image shot;
  final (String, String) copy;

  @override
  Widget build(BuildContext context) {
    const phoneWidth = 360.0;
    final phoneHeight = phoneWidth * _app.height / _app.width;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: _background,
        child: Stack(
          children: [
            Positioned(
              left: 40,
              right: 40,
              top: 48,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'FREQUENZA',
                    style: TextStyle(
                      fontFamily: 'Roboto',
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.6,
                      color: _kicker,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    copy.$1,
                    style: const TextStyle(
                      fontFamily: 'Roboto',
                      fontSize: 36,
                      height: 1.15,
                      fontWeight: FontWeight.bold,
                      color: _headline,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    copy.$2,
                    style: const TextStyle(
                      fontFamily: 'Roboto',
                      fontSize: 18,
                      height: 1.35,
                      color: _subtitle,
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: (_canvas.width - phoneWidth) / 2 - 6,
              top: 250,
              width: phoneWidth + 12,
              height: phoneHeight + 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(40),
                  border: Border.all(color: _bezel, width: 2),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(34),
                    child: RawImage(image: shot, fit: BoxFit.fill),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('render the Play Store screenshots', (tester) async {
    await _loadFonts();
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final boundary = GlobalKey();

    Future<ui.Image> grab(double pixelRatio) async {
      expect(tester.takeException(), isNull);
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      return (await tester.runAsync(
        () => render.toImage(pixelRatio: pixelRatio),
      ))!;
    }

    for (final lang in ['it', 'en']) {
      final shots = <String, ui.Image>{};
      for (final theme in ['dark', 'light']) {
        tester.view.physicalSize = _app;
        // "system" follows this brightness: the saved choice is not read
        // back reliably by the in-memory preferences between pumps.
        tester.platformDispatcher.platformBrightnessTestValue = theme == 'dark'
            ? Brightness.dark
            : Brightness.light;
        SharedPreferencesStorePlatform.instance =
            InMemorySharedPreferencesStore.withData({
              'app.themeMode': 'system',
              'app.welcomeRevision': 2,
            });
        await EasyLocalization.ensureInitialized();
        final diary = MemoryDiary();
        final now = DateTime.now().toUtc();
        const minutes = [48, 34, 27, 19, 12, 8];
        for (var i = 0; i < examples.length; i++) {
          await diary.startListen(
            examples[i],
            startedAt: now.subtract(Duration(days: i + 1)),
            seconds: minutes[i] * 60,
          );
        }
        final audio = FakeAudioService();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: ProviderScope(
              overrides: [
                radioControllerProvider.overrideWith(
                  () => BarRadio(
                    RadioSession.onAir(
                      const Journey()
                          .arrive(fip, FlightKind.forward)
                          .copyWith(trips: 23),
                      fip,
                      playback: OnAirPlayback.playing,
                      trackTitle: 'Stevie Wonder - Superstition',
                    ),
                  ),
                ),
                radioRepositoryProvider.overrideWithValue(
                  FakeRadioRepository(),
                ),
                radioAudioServiceProvider.overrideWithValue(audio),
                favoritesRepositoryProvider.overrideWithValue(
                  // The newest favourite is listed first.
                  MemoryFavorites()..items = examples.reversed.toList(),
                ),
                songsRepositoryProvider.overrideWithValue(
                  MemorySongs()
                    ..items = [
                      for (final (i, (artist, title)) in const [
                        ('Stevie Wonder', 'Superstition'),
                        ('Lisa Ono', 'Garota de Ipanema'),
                        ('Caetano Veloso', 'Leãozinho'),
                        ('Lucio Dalla', 'Come è profondo il mare'),
                        ('Khruangbin', 'Maria También'),
                      ].indexed)
                        SavedSong(
                          artist: artist,
                          title: title,
                          station: examples[i],
                          savedAt: now.subtract(Duration(hours: i * 7)),
                        ),
                    ],
                ),
                diaryRepositoryProvider.overrideWithValue(diary),
                analyticsProvider.overrideWithValue(RecordingAnalytics()),
              ],
              child: StarterApp(locale: Locale(lang)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (theme == 'light') {
          shots['light'] = await grab(2);
        } else {
          shots['radio'] = await grab(2);
          await tester.tap(find.byKey(const ValueKey('favorites-open')));
          await tester.pumpAndSettle();
          shots['favorites'] = await grab(2);
          await tester.tap(find.text(lang == 'it' ? 'Canzoni' : 'Songs'));
          await tester.pumpAndSettle();
          shots['songs'] = await grab(2);
          Navigator.of(
            tester.element(find.text(lang == 'it' ? 'Canzoni' : 'Songs')),
          ).pop();
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('diary-open')));
          await tester.pumpAndSettle();
          shots['diary'] = await grab(2);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await audio.dispose();
      }

      tester.view.physicalSize = _canvas;
      final locale = lang == 'it' ? 'it-IT' : 'en-US';
      final folder = Directory(
        'fastlane/metadata/android/$locale/images/phoneScreenshots',
      );
      for (final f in folder.listSync()) {
        f.deleteSync();
      }
      for (final (i, name) in _order.indexed) {
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: _Frame(shot: shots[name]!, copy: _copy[lang]![name]!),
          ),
        );
        await tester.pump();
        final image = await grab(2);
        await tester.runAsync(() async {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '${folder.path}/${i + 1}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      for (final shot in shots.values) {
        shot.dispose();
      }
    }
  });
}
