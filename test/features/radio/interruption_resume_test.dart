import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frequenza/features/radio/data/call_audio.dart';
import 'package:frequenza/features/radio/data/just_audio_service.dart';
import 'package:just_audio/just_audio.dart';

/// A player that remembers whether it plays.
class SwitchPlayer extends Fake implements AudioPlayer {
  final states = StreamController<PlayerState>.broadcast();
  final volumes = <double>[];
  int plays = 0;

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  bool playing = false;

  void _set(bool value) {
    playing = value;
    states.add(PlayerState(value, ProcessingState.ready));
  }

  @override
  Future<void> play() async {
    plays++;
    _set(true);
  }

  @override
  Future<void> pause() async {
    await Future<void>.delayed(Duration.zero);
    _set(false);
  }

  @override
  Future<void> stop() async => _set(false);

  @override
  Stream<PlayerState> get playerStateStream => states.stream;

  @override
  Stream<PlaybackEvent> get playbackEventStream => const Stream.empty();

  @override
  Stream<IcyMetadata?> get icyMetadataStream => const Stream.empty();

  @override
  Future<void> dispose() async {}
}

/// Call audio that clears when the test says so.
class ManualCallAudio extends Fake implements CallAudio {
  bool lingering = false;
  var answer = Completer<void>()..complete();
  final clean = Completer<void>();

  @override
  Future<bool> lingers() async {
    await answer.future;
    return lingering;
  }

  int interruptions = 0;

  @override
  void interruptionBegins() => interruptions++;

  @override
  Future<void> cleared() => clean.future;

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SwitchPlayer player;
  late ManualCallAudio call;
  late JustAudioService service;

  setUp(() async {
    player = SwitchPlayer();
    call = ManualCallAudio();
    service = JustAudioService(player: player, callAudio: call);
    await player.play();
    await pumpEventQueue();
    player.plays = 0;
  });
  tearDown(() => service.dispose());

  Future<void> interruption({
    required bool begin,
    AudioInterruptionType type = AudioInterruptionType.pause,
  }) async {
    service.handleInterruption(AudioInterruptionEvent(begin, type));
    await pumpEventQueue();
  }

  test('the radio is back at once, low, while call audio lingers', () async {
    call.lingering = true;
    await interruption(begin: true);
    expect(player.playing, isFalse);
    await interruption(begin: false);
    expect(player.playing, isTrue);
    expect(player.plays, 1);
    expect(player.volumes, [JustAudioService.callFadeStart]);
  });

  test('the volume rises at once, but is full only on clean audio', () async {
    call.lingering = true;
    await interruption(begin: true);
    await interruption(begin: false);
    await Future<void>.delayed(JustAudioService.callFade);
    final held = player.volumes.last;
    expect(held, greaterThan(JustAudioService.callFadeStart));
    expect(held, lessThan(0.5));

    call.clean.complete();
    await Future<void>.delayed(JustAudioService.callFade);
    expect(player.volumes.last, 1);
    expect(player.volumes, orderedEquals([...player.volumes]..sort()));
  });

  test('a late playing event does not lose the resume', () async {
    service.handleInterruption(
      AudioInterruptionEvent(true, AudioInterruptionType.pause),
    );
    player.states.add(PlayerState(true, ProcessingState.buffering));
    await pumpEventQueue();
    await interruption(begin: false);
    expect(player.plays, 1);
  });

  test('a radio that was paused stays paused', () async {
    await service.pause();
    await interruption(begin: true);
    await interruption(begin: false);
    expect(player.plays, 0);
  });

  test('another voice message during the rise pauses and resumes', () async {
    call.lingering = true;
    await interruption(begin: true);
    await interruption(begin: false);
    await interruption(begin: true);
    expect(player.playing, isFalse);
    await interruption(begin: false);
    expect(player.plays, 2);
    expect(player.volumes.last, JustAudioService.callFadeStart);
  });

  test('a stop before the resume is respected', () async {
    call.answer = Completer<void>();
    await interruption(begin: true);
    await interruption(begin: false);
    await service.stop();
    call.answer.complete();
    await pumpEventQueue();
    expect(player.plays, 0);
  });

  test(
    'play then pause from the notification before the resume wins',
    () async {
      call.answer = Completer<void>();
      await interruption(begin: true);
      await interruption(begin: false);
      // The notification's keys reach the player directly.
      await player.play();
      await pumpEventQueue();
      await player.pause();
      await pumpEventQueue();
      call.answer.complete();
      await pumpEventQueue();
      expect(player.plays, 1);
    },
  );

  test('a message before the resume is the same interruption', () async {
    call.answer = Completer<void>();
    await interruption(begin: true);
    await interruption(begin: false);
    await interruption(begin: true);
    expect(call.interruptions, 1);
  });

  test('a notification during the rise does not skip it', () async {
    call.lingering = true;
    await interruption(begin: true);
    await interruption(begin: false);
    await interruption(begin: true, type: AudioInterruptionType.duck);
    await interruption(begin: false, type: AudioInterruptionType.duck);
    expect(player.volumes.last, lessThan(0.5));
  });

  test('without call audio the volume stays full', () async {
    await interruption(begin: true);
    await interruption(begin: false);
    expect(player.playing, isTrue);
    expect(player.volumes, isEmpty);
  });

  test('audio taken for good by another app does not come back', () async {
    await interruption(begin: true, type: AudioInterruptionType.unknown);
    await interruption(begin: false, type: AudioInterruptionType.unknown);
    expect(player.plays, 0);
  });
}
