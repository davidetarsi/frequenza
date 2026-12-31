import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frequenza/features/analytics/application/analytics_consent.dart';
import 'package:frequenza/features/analytics/application/analytics_providers.dart';
import 'package:frequenza/features/analytics/data/tgram_analytics.dart';
import 'package:frequenza/features/analytics/domain/analytics.dart';
import 'package:frequenza/features/analytics/domain/app_event.dart';
import 'package:frequenza/features/radio/domain/flight_failure.dart';
import 'package:frequenza/features/radio/domain/journey.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:tgram_analytics/tgram_analytics.dart';

import '../radio/radio_notification_test.dart' show numbered;
import '../welcome/welcome_seen_test.dart' show BrokenStore;

/// Preferences in memory whose writes fail while [failWrites] is true.
class FlakyStore extends SharedPreferencesStorePlatform {
  final values = <String, Object>{};
  var failWrites = true;

  @override
  Future<Map<String, Object>> getAll() async => Map.of(values);

  @override
  Future<bool> clear() async => false;

  @override
  Future<bool> remove(String key) async => false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (failWrites) return false;
    values[key] = value;
    return true;
  }
}

const complete = (apiKey: 'proj_test', serverUrl: 'https://analytics.test');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(TGA.reset);

  var requests = <http.Request>[];
  http.Client server({bool fails = false}) {
    requests = [];
    return MockClient((request) async {
      requests.add(request);
      if (fails) throw const SocketException('No route to host');
      return http.Response('{}', 202);
    });
  }

  ProviderContainer container({
    AnalyticsKeys keys = complete,
    http.Client? client,
    String phoneLocale = 'de-AT',
  }) {
    final container = ProviderContainer(
      overrides: [
        phoneLocaleProvider.overrideWithValue(phoneLocale),
        analyticsKeysProvider.overrideWithValue(keys),
        analyticsHttpClientProvider.overrideWithValue(client ?? server()),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<Analytics> loaded(ProviderContainer container) async {
    await container.read(analyticsConsentProvider.future);
    return container.read(analyticsProvider);
  }

  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('no key, no analytics', () async {
    for (final keys in [
      (apiKey: '', serverUrl: 'https://analytics.test'),
      (apiKey: 'abc', serverUrl: 'https://analytics.test'),
      (apiKey: 'proj_test', serverUrl: 'http://analytics.test'),
      (apiKey: 'proj_test', serverUrl: ''),
    ]) {
      expect(await loaded(container(keys: keys)), isA<NoAnalytics>());
    }
  });

  test('default is on', () async {
    final c = container();
    expect(await c.read(analyticsConsentProvider.future), isTrue);
    expect(c.read(analyticsProvider), isA<TgramAnalytics>());
  });

  test('consent off, no analytics; on again, analytics', () async {
    SharedPreferences.setMockInitialValues({'app.analyticsOn': false});
    final c = container();
    expect(await loaded(c), isA<NoAnalytics>());
    expect(
      await c.read(analyticsConsentProvider.notifier).select(true),
      isTrue,
    );
    expect(c.read(analyticsProvider), isA<TgramAnalytics>());
  });

  test('switched off mid-session stops events', () async {
    final c = container(client: server());
    (await loaded(c)).track(AppEvent.songCopied());
    await settle();
    expect(requests, hasLength(1));
    expect(requests.single.body, contains('song_copied'));

    await c.read(analyticsConsentProvider.notifier).select(false);
    c.read(analyticsProvider).track(AppEvent.songCopied());
    await settle();
    expect(requests, hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('app.analyticsOn'), isFalse);
  });

  test('unreadable preferences mean off', () async {
    final previous = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance = BrokenStore();
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferencesStorePlatform.instance = previous;
      SharedPreferences.resetStatic();
    });
    final c = container();
    expect(await c.read(analyticsConsentProvider.future), isFalse);
    expect(c.read(analyticsProvider), isA<NoAnalytics>());
  });

  test('a failing server never throws', () async {
    final c = container(client: server(fails: true));
    c.read(analyticsSessionDetailsProvider.notifier).describe({'locale': 'it'});
    (await loaded(c)).track(AppEvent.welcomeCompleted());
    await settle();
    expect(requests, isNotEmpty);
  });

  test('a server that never answers does not hold anything up', () async {
    var asked = 0;
    final silent = MockClient((request) {
      asked++;
      return Completer<http.Response>().future;
    });
    final analytics = await loaded(container(client: silent));
    final watch = Stopwatch()..start();
    analytics.track(AppEvent.songCopied());
    analytics.track(AppEvent.songCopied());
    // Loose bound: waiting for this server would never end, while a busy CI
    // runner can take a few tens of ms for two calls.
    expect(watch.elapsedMilliseconds, lessThan(500));
    await settle();
    expect(asked, 2);
  });

  test('a launch code is 32 hex chars, new every time', () {
    final a = newAnalyticsSessionId(), b = newAnalyticsSessionId();
    expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(b, isNot(a));
  });

  Map<String, Object?> sent(http.Request request) =>
      jsonDecode(request.body) as Map<String, Object?>;

  test('every event carries the launch details', () async {
    final c = container(client: server());
    c.read(analyticsSessionDetailsProvider.notifier).describe({
      'app_version': '0.4.0+5',
      'locale': 'it',
    });
    (await loaded(c)).track(AppEvent.songCopied());
    await settle();
    final properties = sent(requests.single)['properties'] as Map;
    expect(properties['app_version'], '0.4.0+5');
    expect(properties['locale'], 'it');
  });

  test('only the welcome and the failures carry the phone language', () async {
    final c = container(client: server());
    final analytics = await loaded(c);
    final events = {
      AppEvent.welcomeCompleted(): 'de-AT',
      AppEvent.flightFailed(
        kind: FlightKind.forward,
        attempts: 3,
        reason: FlightFailure.network,
      ): 'de-AT',
      AppEvent.playbackBroken(numbered(1)): 'de-AT',
      AppEvent.appOpened(firstOpen: true): null,
      AppEvent.flightStarted(FlightKind.forward): null,
      AppEvent.favoriteAdded(numbered(1)): null,
      AppEvent.songCopied(): null,
    };
    events.keys.forEach(analytics.track);
    await settle();
    expect(
      {
        for (final request in requests)
          sent(request)['event_name']: switch (sent(request)['properties']) {
            final Map<String, Object?> properties =>
              properties['device_locale'],
            _ => null,
          },
      },
      {for (final MapEntry(:key, :value) in events.entries) key.name: value},
    );
  });

  test('no property name is one the server drops as personal data', () async {
    // Silently, whole words only: phone_locale never arrived.
    final dropped = RegExp(
      r'(^|_)(email|phone|ssn|password|token|credit_card|card_number|cvv|iban|tax_id)(_|$)',
    );
    final c = container(client: server());
    final analytics = await loaded(c);
    [
      AppEvent.appOpened(firstOpen: true),
      AppEvent.welcomeCompleted(),
      AppEvent.flightLanded(numbered(1), kind: FlightKind.forward, attempts: 1),
      AppEvent.flightFailed(
        kind: FlightKind.forward,
        attempts: 3,
        reason: FlightFailure.network,
      ),
      AppEvent.playbackBroken(numbered(1)),
    ].forEach(analytics.track);
    await settle();
    expect(requests, hasLength(5));
    for (final request in requests) {
      final names = (sent(request)['properties'] as Map).keys.cast<String>();
      expect(names.where(dropped.hasMatch), isEmpty);
    }
  });

  test('an unknown phone language is not sent', () async {
    final c = container(client: server(), phoneLocale: '');
    (await loaded(c)).track(AppEvent.welcomeCompleted());
    await settle();
    expect(requests.single.body, isNot(contains('device_locale')));
  });

  test('the phone language keeps only language and region', () {
    expect(phoneLocaleTag(const Locale('de', 'AT')), 'de-AT');
    expect(phoneLocaleTag(const Locale('eo')), 'eo');
    expect(
      phoneLocaleTag(
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
          countryCode: 'TW',
        ),
      ),
      'zh-TW',
    );
    expect(phoneLocaleTag(const Locale('und')), '');
  });

  test('statistics turned on later still carry the launch details', () async {
    SharedPreferences.setMockInitialValues({'app.analyticsOn': false});
    final c = container(client: server());
    await loaded(c);
    c.read(analyticsSessionDetailsProvider.notifier).describe({'locale': 'en'});
    await c.read(analyticsConsentProvider.notifier).select(true);
    c.read(analyticsProvider).track(AppEvent.songCopied());
    await settle();
    final properties = sent(requests.single)['properties'] as Map;
    expect(properties['locale'], 'en');
  });

  test('turning statistics back on starts a new launch code', () async {
    final c = container(client: server());
    (await loaded(c)).track(AppEvent.songCopied());
    final notifier = c.read(analyticsConsentProvider.notifier);
    await notifier.select(false);
    await notifier.select(true);
    c.read(analyticsProvider).track(AppEvent.songCopied());
    await settle();
    expect(requests, hasLength(2));
    expect(
      sent(requests.first)['session_id'],
      isNot(sent(requests.last)['session_id']),
    );
  });

  test('after an off that could not be saved, on can be saved', () async {
    final store = FlakyStore()..values['flutter.app.analyticsOn'] = true;
    final previous = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferencesStorePlatform.instance = previous;
      SharedPreferences.resetStatic();
    });
    final c = container();
    await loaded(c);
    final notifier = c.read(analyticsConsentProvider.notifier);
    expect(await notifier.select(false), isFalse);
    expect(analyticsOn(c.read(analyticsConsentProvider)), isFalse);

    store.failWrites = false;
    expect(await notifier.select(true), isTrue);
    expect(store.values['flutter.app.analyticsOn'], isTrue);
    expect(analyticsOn(c.read(analyticsConsentProvider)), isTrue);
  });

  test('keys come complete only with proj_ and https', () {
    expect(analyticsKeysComplete(complete), isTrue);
    expect(
      analyticsKeysComplete((apiKey: 'proj_', serverUrl: 'https://x')),
      isFalse,
    );
  });

  test('an off that cannot be saved still stops events', () async {
    final previous = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance = FlakyStore();
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferencesStorePlatform.instance = previous;
      SharedPreferences.resetStatic();
    });
    final c = container(client: server());
    expect(await loaded(c), isA<TgramAnalytics>());

    final saved = c.read(analyticsConsentProvider.notifier).select(false);
    expect(c.read(analyticsProvider), isA<NoAnalytics>());
    expect(await saved, isFalse);

    c.read(analyticsProvider).track(AppEvent.songCopied());
    await settle();
    expect(requests, isEmpty);
    expect(c.read(analyticsProvider), isA<NoAnalytics>());
    expect(analyticsOn(c.read(analyticsConsentProvider)), isFalse);
  });
}
