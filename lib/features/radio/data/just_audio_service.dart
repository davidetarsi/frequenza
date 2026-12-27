import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../domain/radio_audio_service.dart';
import '../domain/radio_station.dart';
import '../domain/station_input.dart';
import '../../../app/platform/data/native_channel.dart';
import '../domain/radio_media_session.dart';

class JustAudioService implements RadioAudioService {
  JustAudioService({AudioPlayer? player, RadioMediaSession? mediaSession})
    : _player = player ?? AudioPlayer(),
      _mediaSession = mediaSession {
    _initAudioSession();
    _subscribeToPlayerState();
    _subscribeToTitles();
  }

  static const _tuningChannel = nativeChannel;

  /// The station rises while the static fades out on the native side.
  static const landingFade = Duration(milliseconds: 400);
  static const landingSteps = 8;
  final AudioPlayer _player;
  final RadioMediaSession? _mediaSession;
  Object? _tuningSoundRequest;
  final _statusController = StreamController<PlaybackStatus>.broadcast();
  final _systemPauses = StreamController<void>.broadcast();
  final _trackTitles = StreamController<String?>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _disposed = false;
  PlaybackStatus _currentStatus = PlaybackStatus.idle;
  bool _muted = false, _ducked = false;

  /// The landing fade in progress; a new flight cancels it.
  Object? _fade;

  double get _volume => _muted
      ? 0
      : _ducked
      ? 0.2
      : 1;

  @override
  Stream<PlaybackStatus> get playbackStatusStream => _statusController.stream;

  @override
  Stream<String?> get trackTitleStream => _trackTitles.stream.distinct();

  void _subscribeToTitles() {
    _subscriptions.add(
      _player.icyMetadataStream.listen((metadata) {
        final raw = metadata?.info?.title;
        final title = raw != null && raw.length <= StationInput.trackTitle
            ? raw.trim()
            : null;
        _trackTitles.add(title == null || title.isEmpty ? null : title);
      }),
    );
  }

  @override
  PlaybackStatus get currentStatus => _currentStatus;

  @override
  Stream<void> get systemPauses => _systemPauses.stream;

  Future<void> _initAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      if (_disposed) return;

      _subscriptions.add(
        session.becomingNoisyEventStream.listen((_) => _systemPause()),
      );

      _subscriptions.add(
        session.interruptionEventStream.listen(handleInterruption),
      );
    } catch (_) {
      // AudioSession may not be available on some platforms/tests
    }
  }

  @visibleForTesting
  void handleInterruption(AudioInterruptionEvent event) {
    switch (event.type) {
      case AudioInterruptionType.duck:
        _ducked = event.begin;
        unawaited(_player.setVolume(_volume));
      case AudioInterruptionType.pause:
      case AudioInterruptionType.unknown:
        if (event.begin) _systemPause();
    }
  }

  void _systemPause() {
    if (!_disposed) _systemPauses.add(null);
    unawaited(pause());
  }

  void _subscribeToPlayerState() {
    _subscriptions.add(
      _player.playerStateStream.listen(
        (state) => _updateStatus(_mapPlayerState(state)),
      ),
    );
    // just_audio drops the errors from playerStateStream: a stream that
    // breaks is reported only here.
    _subscriptions.add(
      _player.playbackEventStream.listen(
        (_) {},
        onError: (Object _) => _updateStatus(PlaybackStatus.error),
      ),
    );
  }

  PlaybackStatus _mapPlayerState(PlayerState state) {
    switch (state.processingState) {
      case ProcessingState.idle:
        return PlaybackStatus.idle;
      case ProcessingState.loading:
        return PlaybackStatus.buffering;
      // A pause while the stream refills is a pause, not a stuck stream.
      case ProcessingState.buffering:
        return state.playing ? PlaybackStatus.buffering : PlaybackStatus.paused;
      case ProcessingState.ready:
        return state.playing ? PlaybackStatus.playing : PlaybackStatus.paused;
      case ProcessingState.completed:
        return PlaybackStatus.idle;
    }
  }

  void _updateStatus(PlaybackStatus status) {
    if (_disposed) return;
    if (_currentStatus != status) {
      _currentStatus = status;
      _statusController.add(status);
    }
  }

  @override
  Future<void> startTuningSound() async {
    if (_disposed) return;
    final request = Object();
    _tuningSoundRequest = request;
    try {
      // Silence the previous station before the speaker plays the static.
      if (_player.playing) await _player.pause();
    } on PlatformException {
      return;
    }
    if (_tuningSoundRequest == request) {
      await _sendTuningSoundCommand('start');
    }
  }

  @override
  Future<void> stopTuningSound({bool fade = false}) async {
    if (_tuningSoundRequest == null) return;
    _tuningSoundRequest = null;
    await _sendTuningSoundCommand(fade ? 'fadeOut' : 'stop');
  }

  Future<void> _sendTuningSoundCommand(String command) async {
    try {
      await _tuningChannel.invokeMethod<void>(command);
    } on MissingPluginException {
      // The optional sound is currently provided by Android.
    } on PlatformException {
      // A sound effect failure must not prevent the station from playing.
    }
  }

  @override
  Future<void> playStation(RadioStation station) async {
    try {
      _updateStatus(PlaybackStatus.buffering);

      final audioSource = AudioSource.uri(Uri.parse(station.streamUrl));

      // The flight first: the stop below must not close the notification.
      _mediaSession?.showFlight();
      await _player.stop();
      // The player keeps the last station's title: forget it here.
      if (!_disposed) _trackTitles.add(null);
      // Silent until land(): the static plays while the stream loads.
      _fade = null;
      _muted = true;
      await _player.setVolume(_volume);
      await _player.setAudioSource(audioSource);
      // play() completes when live playback stops, not when it starts.
      _startPlayback();
    } catch (e) {
      _updateStatus(PlaybackStatus.error);
      rethrow;
    }
  }

  @override
  /// Reveals the station at once; its volume rises over [landingFade].
  Future<void> land(RadioStation station) async {
    _muted = false;
    final fade = Object();
    _fade = fade;
    _mediaSession?.showStation(station);
    await _fadeStep(fade, 1);
    unawaited(_fadeIn(fade));
  }

  Future<void> _fadeIn(Object fade) async {
    for (var step = 2; step <= landingSteps; step++) {
      await Future<void>.delayed(landingFade ~/ landingSteps);
      await _fadeStep(fade, step);
    }
  }

  Future<void> _fadeStep(Object fade, int step) async {
    if (_fade != fade || _disposed) return;
    await _player.setVolume(_volume * step / landingSteps);
  }

  @override
  Future<void> play() async {
    try {
      _startPlayback();
    } catch (_) {
      _updateStatus(PlaybackStatus.error);
    }
  }

  void _startPlayback() {
    if (_disposed) return;
    unawaited(
      _player.play().catchError((Object error, StackTrace stack) {
        _updateStatus(PlaybackStatus.error);
      }),
    );
  }

  @override
  Future<void> pause() async {
    try {
      await stopTuningSound();
      await _player.pause();
    } catch (_) {
      _updateStatus(PlaybackStatus.error);
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _player.stop();
      _updateStatus(PlaybackStatus.idle);
    } catch (_) {
      _updateStatus(PlaybackStatus.error);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopTuningSound();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    await _player.dispose();
    await _statusController.close();
    await _systemPauses.close();
    await _trackTitles.close();
  }
}
