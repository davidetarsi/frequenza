import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frequenza/features/radio/data/radio_audio_handler.dart';
import 'package:frequenza/features/radio/domain/radio_media_session.dart';
import 'package:frequenza/features/radio/domain/radio_station.dart';
import 'package:just_audio/just_audio.dart';

class EventPlayer extends Fake implements AudioPlayer {
  final events = StreamController<PlaybackEvent>.broadcast();
  final playback = Completer<void>();
  @override
  bool playing = false;
  int pauses = 0;
  int plays = 0;
  int stops = 0;
  final seeks = <Duration?>[];
  @override
  ProcessingState processingState = ProcessingState.idle;

  @override
  Future<void> seek(Duration? position, {int? index}) async =>
      seeks.add(position);

  @override
  Stream<PlaybackEvent> get playbackEventStream => events.stream;

  @override
  Future<void> play() {
    plays++;
    return playback.future;
  }

  @override
  Future<void> pause() async => pauses++;

  @override
  Future<void> stop() async => stops++;
}

final fallbackArt = Uri.file('/cache/notification_art.png');

MediaControl playPause(PlaybackState state) => state.controls.singleWhere(
  (c) => c == MediaControl.play || c == MediaControl.pause,
);

void main() {
  late EventPlayer player;
  late RadioAudioHandler handler;

  setUp(() {
    player = EventPlayer();
    handler = RadioAudioHandler(
      player,
      flightTitle: 'Frequenza',
      flightSubtitle: 'In volo…',
      saveLabel: 'Salva',
      removeLabel: 'Togli',
      fallbackArt: fallbackArt,
    );
  });
  tearDown(() => handler.dispose());

  Future<PlaybackState> emit(ProcessingState state, {required bool playing}) {
    player.playing = playing;
    player.processingState = state;
    final next = handler.playbackState.skip(1).first;
    player.events.add(PlaybackEvent(processingState: state));
    return next;
  }

  test('publishes pause control and ready state while playing', () async {
    final state = await emit(ProcessingState.ready, playing: true);
    expect(state.playing, isTrue);
    expect(state.processingState, AudioProcessingState.ready);
    expect(playPause(state), MediaControl.pause);
  });

  test('publishes play control while paused', () async {
    final state = await emit(ProcessingState.ready, playing: false);
    expect(playPause(state), MediaControl.play);
  });

  test('an idle player is shown as idle', () async {
    expect(
      (await emit(ProcessingState.idle, playing: false)).processingState,
      AudioProcessingState.idle,
    );
  });

  // Android replaces pause with a spinner while buffering or loading.
  test('pause stays available while the station stalls', () async {
    final state = await emit(ProcessingState.buffering, playing: true);
    expect(state.processingState, AudioProcessingState.ready);
    expect(state.playing, isTrue);
    expect(playPause(state), MediaControl.pause);
  });

  test('pause stays available during a reconnection', () async {
    handler.showControls(flying: true, reconnecting: true, saved: false);
    for (final player in [ProcessingState.idle, ProcessingState.loading]) {
      final state = await emit(player, playing: false);
      expect(state.processingState, AudioProcessingState.ready);
      expect(state.playing, isTrue);
      expect(playPause(state), MediaControl.pause);
    }
  });

  test('play returns without waiting for live playback', () async {
    player.processingState = ProcessingState.ready;
    await handler.play().timeout(const Duration(seconds: 1));
    expect(player.plays, 1);
  });

  test('pause and stop reach the player', () async {
    await handler.pause();
    await handler.stop();
    expect(player.pauses, 1);
    expect(player.stops, 1);
  });

  test('click toggles playback', () async {
    await emit(ProcessingState.ready, playing: true);
    await handler.click();
    expect(player.pauses, 1);
    await emit(ProcessingState.ready, playing: false);
    await handler.click();
    expect(player.plays, 1);
  });

  test('showStation publishes station metadata', () {
    handler.showStation(
      const RadioStation(
        id: 'fip',
        name: 'FIP',
        streamUrl: 'https://example.com/fip',
        country: 'France',
        countryCode: 'FR',
        faviconUrl: 'https://example.com/i.png',
      ),
    );
    final item = handler.mediaItem.value!;
    expect(item.id, 'fip');
    expect(item.title, 'FIP');
    expect(item.artist, 'France');
    expect(item.artUri, Uri.parse('https://example.com/i.png'));

    handler.showStation(
      const RadioStation(
        id: 'kexp',
        name: 'KEXP',
        streamUrl: 'https://example.com/kexp',
        country: 'United States',
        countryCode: 'US',
      ),
    );
    expect(handler.mediaItem.value!.artUri, fallbackArt);
  });

  test('a stream error does not touch the notification', () async {
    await emit(ProcessingState.ready, playing: true);
    player.events.addError(StateError('Disconnected'));
    await pumpEventQueue();
    final state = handler.playbackState.value;
    expect(state.processingState, AudioProcessingState.ready);
    expect(state.playing, isTrue);
  });

  test('a completed live stream is published as not playing', () async {
    final state = await emit(ProcessingState.completed, playing: true);
    expect(state.playing, isFalse);
    expect(playPause(state), MediaControl.play);
  });

  test('play after a completed stream restarts it', () async {
    await emit(ProcessingState.completed, playing: true);
    await handler.play().timeout(const Duration(seconds: 1));
    expect(player.seeks, [Duration.zero]);
    expect(player.plays, 1);
  });

  test('showFlight hides the destination', () {
    handler.showFlight();
    final item = handler.mediaItem.value!;
    expect(item.title, 'Frequenza');
    expect(item.artist, 'In volo…');
    expect(item.artUri, isNull);
  });

  const station = RadioStation(
    id: 'fip',
    name: 'FIP',
    streamUrl: 'https://example.com/fip',
    country: 'France',
    countryCode: 'FR',
  );

  List<MediaControl> controls() => handler.playbackState.value.controls;
  List<int> compact() =>
      handler.playbackState.value.androidCompactActionIndices ?? const [];
  MediaControl heart() =>
      controls().singleWhere((c) => c.action == MediaAction.custom);

  test('a flight keeps the notification up, connecting', () async {
    handler.showControls(flying: true, saved: false);
    final state = await emit(ProcessingState.idle, playing: false);
    expect(state.processingState, AudioProcessingState.loading);
    expect(state.playing, isTrue);
    expect(controls().map((c) => c.action), [
      MediaAction.skipToPrevious,
      MediaAction.pause,
      MediaAction.skipToNext,
      MediaAction.custom,
    ]);
    expect(heart().androidIcon, 'drawable/ic_favorite_border');
  });

  test(
    'showFlight only names the flight: the flag comes from showControls',
    () async {
      handler.showFlight();
      final state = await emit(ProcessingState.idle, playing: false);
      expect(state.processingState, AudioProcessingState.idle);
      expect(handler.mediaItem.value?.id, 'flight');
    },
  );

  test('keys do nothing during the flight', () async {
    handler.showControls(flying: true, saved: false);
    final commands = <RadioMediaCommand>[];
    final listening = handler.commands.listen(commands.add);
    await handler.skipToNext();
    await handler.skipToPrevious();
    await handler.customAction('favorite');
    await handler.pause();
    await handler.play();
    await handler.click();
    await Future<void>.delayed(Duration.zero);
    await listening.cancel();
    expect(commands, isEmpty);
    expect(player.pauses, 0);
    expect(player.plays, 0);
  });

  test('pause gives up a reconnection', () async {
    var stops = 0;
    handler.setStopHandler(() async => stops++);
    handler.showControls(flying: true, reconnecting: true, saved: false);

    await handler.pause();

    expect(stops, 1);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
  });

  test('after the flight an idle player closes the notification', () async {
    handler.showControls(flying: true, saved: false);
    await emit(ProcessingState.idle, playing: false);
    handler.showControls(flying: false, saved: false);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
  });

  test('grounded shows previous, play/pause, next and heart', () async {
    await emit(ProcessingState.ready, playing: true);
    handler.showStation(station);
    handler.showControls(flying: false, saved: false);
    expect(controls().map((c) => c.action), [
      MediaAction.skipToPrevious,
      MediaAction.pause,
      MediaAction.skipToNext,
      MediaAction.custom,
    ]);
    expect(compact(), [0, 1, 2]);
    expect(heart().androidIcon, 'drawable/ic_favorite_border');
    expect(heart().label, 'Salva');
    expect(heart().customAction?.name, 'favorite');
  });

  test('saved station fills the heart', () async {
    handler.showStation(station);
    handler.showControls(flying: false, saved: true);
    expect(heart().androidIcon, 'drawable/ic_favorite');
    expect(heart().label, 'Togli');
  });

  test(
    'landing keeps the flight look until the journey state arrives',
    () async {
      await emit(ProcessingState.ready, playing: true);
      handler.showControls(flying: true, saved: false);
      handler.showFlight();
      handler.showStation(station);
      // No stale heart, no early keys: the landed state comes with the bridge.
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.loading,
      );
      handler.showControls(flying: false, saved: true);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );
      expect(heart().androidIcon, 'drawable/ic_favorite');
    },
  );

  test('notification buttons become commands', () async {
    final commands = handler.commands.take(3).toList();
    await handler.skipToNext();
    await handler.skipToPrevious();
    await handler.customAction('favorite');
    expect(await commands, [
      RadioMediaCommand.next,
      RadioMediaCommand.previous,
      RadioMediaCommand.toggleFavorite,
    ]);
  });

  test('removing the app while paused closes the service', () async {
    await emit(ProcessingState.ready, playing: false);
    await handler.onTaskRemoved();
    expect(player.stops, 1);
  });

  test(
    'removing the app after the stream ended on its own closes it',
    () async {
      await emit(ProcessingState.completed, playing: true);
      await handler.onTaskRemoved();
      expect(player.stops, 1);
    },
  );

  test('removing the app while playing closes it', () async {
    await emit(ProcessingState.ready, playing: true);
    await handler.onTaskRemoved();
    expect(player.stops, 1);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
    expect(handler.playbackState.value.playing, false);
  });

  test('removing the app during a flight closes it', () async {
    handler.showControls(flying: true, saved: false);
    await emit(ProcessingState.idle, playing: false);
    await handler.onTaskRemoved();
    expect(player.stops, 1);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
    expect(handler.playbackState.value.playing, false);
  });

  test('play on a closed stream asks the radio', () async {
    final commands = handler.commands.take(1).toList();
    player.processingState = ProcessingState.idle;
    await handler.play();
    expect(await commands, [RadioMediaCommand.resume]);
    expect(player.plays, 0);
  });

  test('play on a paused stream resumes it', () async {
    final commands = <RadioMediaCommand>[];
    final listening = handler.commands.listen(commands.add);
    await emit(ProcessingState.ready, playing: false);
    await handler.play();
    await Future<void>.delayed(Duration.zero);
    await listening.cancel();
    expect(player.plays, 1);
    expect(commands, isEmpty);
  });

  test('stop is never offered', () async {
    for (final playing in [true, false]) {
      await emit(ProcessingState.ready, playing: playing);
      handler.showStation(station);
      handler.showControls(flying: false, saved: true);
      expect(
        controls().map((c) => c.action),
        isNot(contains(MediaAction.stop)),
      );
      handler.showFlight();
      expect(
        controls().map((c) => c.action),
        isNot(contains(MediaAction.stop)),
      );
    }
  });

  group('foreground service', () {
    late List<AudioProcessingState> leftAt;

    setUp(() async {
      leftAt = [];
      await handler.dispose();
      handler = RadioAudioHandler(
        player,
        flightTitle: 'Frequenza',
        flightSubtitle: 'In volo…',
        saveLabel: 'Salva',
        removeLabel: 'Togli',
        leaveForeground: () async =>
            leftAt.add(handler.playbackState.value.processingState),
      );
    });

    test('a pause keeps the service in the foreground', () async {
      await emit(ProcessingState.ready, playing: true);
      await emit(ProcessingState.ready, playing: false);
      expect(leftAt, isEmpty);
    });

    test('a stop leaves the foreground before the service closes', () async {
      await emit(ProcessingState.ready, playing: true);
      await emit(ProcessingState.idle, playing: false);
      // Still ready when asked: the plugin closes the service on idle.
      expect(leftAt, [AudioProcessingState.ready]);
    });

    test('a stream that ends leaves the foreground once', () async {
      await emit(ProcessingState.ready, playing: true);
      await emit(ProcessingState.completed, playing: true);
      await emit(ProcessingState.completed, playing: false);
      expect(leftAt, hasLength(1));
    });

    test('a stream error keeps the foreground for the reconnection', () async {
      await emit(ProcessingState.ready, playing: true);
      player.events.addError(StateError('Disconnected'));
      await pumpEventQueue();
      handler.showControls(flying: true, saved: false);
      expect(leftAt, isEmpty);
    });

    test('a failed reconnection leaves the foreground', () async {
      await emit(ProcessingState.ready, playing: true);
      player.events.addError(StateError('Disconnected'));
      handler.showControls(flying: true, saved: false);
      await emit(ProcessingState.idle, playing: false);
      handler.showControls(flying: false, saved: false);
      expect(leftAt, hasLength(1));
    });

    test('a flight never leaves the foreground', () async {
      await emit(ProcessingState.ready, playing: true);
      handler.showControls(flying: true, saved: false);
      await emit(ProcessingState.idle, playing: false);
      expect(leftAt, isEmpty);
    });
  });
}
