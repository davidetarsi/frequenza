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

/// Call audio that ends when the test says so.
class ManualCallAudio extends Fake implements CallAudio {
  var end = Completer<void>();
  bool headset = false;
  final music = Completer<void>();

  @override
  Future<bool> released() async {
    await end.future;
    return headset;
  }

  int interruptions = 0;

  @override
  void interruptionBegins() => interruptions++;

  @override
  Future<void> musicBack() => music.future;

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

  Future<void> callAudioEnds() async {
    call.end.complete();
    await pumpEventQueue();
  }

  test('the radio resumes only once call audio is over', () async {
    await interruption(begin: true);
    expect(player.playing, isFalse);
    await interruption(begin: false);
    expect(player.playing, isFalse);
    await callAudioEnds();
    expect(player.playing, isTrue);
    expect(player.plays, 1);
  });

  test('a late playing event does not lose the resume', () async {
    service.handleInterruption(
      AudioInterruptionEvent(true, AudioInterruptionType.pause),
    );
    player.states.add(PlayerState(true, ProcessingState.buffering));
    await pumpEventQueue();
    await interruption(begin: false);
    await callAudioEnds();
    expect(player.plays, 1);
  });

  test('a radio that was paused stays paused', () async {
    await service.pause();
    await interruption(begin: true);
    await interruption(begin: false);
    await callAudioEnds();
    expect(player.plays, 0);
  });

  test('another voice message while waiting starts the wait again', () async {
    await interruption(begin: true);
    await interruption(begin: false);
    final first = call.end;
    call.end = Completer<void>();
    await interruption(begin: true);
    first.complete();
    await pumpEventQueue();
    expect(player.plays, 0);
    await interruption(begin: false);
    await callAudioEnds();
    expect(player.plays, 1);
  });

  test('a stop while waiting is respected', () async {
    await interruption(begin: true);
    await interruption(begin: false);
    await service.stop();
    await callAudioEnds();
    expect(player.plays, 0);
  });

  test('play then pause from the notification while waiting wins', () async {
    await interruption(begin: true);
    await interruption(begin: false);
    // The notification's keys reach the player directly.
    await player.play();
    await pumpEventQueue();
    await player.pause();
    await pumpEventQueue();
    await callAudioEnds();
    expect(player.plays, 1);
  });

  test('after headphones in call mode the volume waits, then rises', () async {
    call.headset = true;
    await interruption(begin: true);
    await interruption(begin: false);
    await callAudioEnds();
    expect(player.playing, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(player.volumes, [JustAudioService.callFadeStart]);

    call.music.complete();
    await Future<void>.delayed(
      JustAudioService.callFade + const Duration(milliseconds: 500),
    );
    expect(player.volumes.last, 1);
    expect(player.volumes, orderedEquals([...player.volumes]..sort()));
  });

  test('two messages in a row are one interruption', () async {
    await interruption(begin: true);
    await interruption(begin: false);
    await interruption(begin: true);
    expect(call.interruptions, 1);
  });

  test('a notification while the volume waits keeps it low', () async {
    call.headset = true;
    await interruption(begin: true);
    await interruption(begin: false);
    await callAudioEnds();
    await interruption(begin: true, type: AudioInterruptionType.duck);
    await interruption(begin: false, type: AudioInterruptionType.duck);
    expect(player.volumes.last, JustAudioService.callFadeStart);
  });

  test('without headphones in call mode the volume stays full', () async {
    await interruption(begin: true);
    await interruption(begin: false);
    await callAudioEnds();
    expect(player.playing, isTrue);
    expect(player.volumes, isEmpty);
  });

  test('audio taken for good by another app does not come back', () async {
    await interruption(begin: true, type: AudioInterruptionType.unknown);
    await interruption(begin: false, type: AudioInterruptionType.unknown);
    await callAudioEnds();
    expect(player.plays, 0);
  });
}
