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
import 'call_audio.dart';

class JustAudioService implements RadioAudioService {
  JustAudioService({
    AudioPlayer? player,
    RadioMediaSession? mediaSession,
    CallAudio? callAudio,
  }) : _player = player ?? createPlayer(),
       _mediaSession = mediaSession,
       _callAudio =
           callAudio ??
           (defaultTargetPlatform == TargetPlatform.android
               ? CallAudio.android()
               : null) {
    _initAudioSession();
    _subscribeToPlayerState();
    _subscribeToTitles();
  }

  /// Interruptions are handled here: just_audio would resume at full volume,
  /// while Bluetooth headphones are still in call mode.
  static AudioPlayer createPlayer() => AudioPlayer(handleInterruptions: false);

  static const _tuningChannel = nativeChannel;

  /// The station rises while the static fades out on the native side.
  static const landingFade = Duration(milliseconds: 400);
  static const landingSteps = 8;

  /// After a call the radio is back at once but softly: headphones may still
  /// sound like a phone for a moment.
  static const callFade = Duration(milliseconds: 2500);
  static const callFadeSteps = 25;
  static const callFadeStart = 0.2;
  final AudioPlayer _player;
  final RadioMediaSession? _mediaSession;
  final CallAudio? _callAudio;

  /// Paused by an interruption, so to be resumed when it ends.
  bool _interrupted = false;

  /// The resume in progress.
  Object? _resume;
  Object? _tuningSoundRequest;
  final _statusController = StreamController<PlaybackStatus>.broadcast();
  final _systemPauses = StreamController<void>.broadcast();
  final _trackTitles = StreamController<String?>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _disposed = false;
  PlaybackStatus _currentStatus = PlaybackStatus.idle;
  bool _muted = false, _ducked = false;

  /// The rise in progress, at [_level]; a new flight cancels it.
  Object? _fade;
  double _level = 1;

  double get _volume => _muted ? 0 : (_ducked ? 0.2 : 1) * _level;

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
        if (event.begin) {
          if (!_interrupted) _callAudio?.interruptionBegins();
          final resumable = _interrupted || _player.playing;
          _systemPause();
          _interrupted = resumable;
        } else if (event.type == AudioInterruptionType.pause) {
          unawaited(_resumeAfterCall());
        } else {
          _forgetInterruption();
        }
    }
  }

  Future<void> _resumeAfterCall() async {
    if (!_interrupted) return;
    final resume = Object();
    _resume = resume;
    final lingers = await _callAudio?.lingers() ?? false;
    if (_resume != resume || _disposed) return;
    _forgetInterruption();
    if (lingers) unawaited(_riseAfterCall());
    _startPlayback();
  }

  /// Up over [callFade]; the second half waits for clean audio.
  Future<void> _riseAfterCall() async {
    final fade = Object();
    _fade = fade;
    await _fadeTo(fade, callFadeStart);
    for (var step = 1; step <= callFadeSteps; step++) {
      if (step == callFadeSteps ~/ 2 + 1) await _callAudio?.cleared();
      await Future<void>.delayed(callFade ~/ callFadeSteps);
      final progress = step / callFadeSteps;
      await _fadeTo(
        fade,
        callFadeStart + (1 - callFadeStart) * progress * progress,
      );
    }
  }

  /// Whoever plays, pauses or stops in the meantime has decided.
  void _forgetInterruption() {
    _interrupted = false;
    _resume = null;
  }

  void _systemPause() {
    if (!_disposed) _systemPauses.add(null);
    unawaited(pause());
  }

  void _subscribeToPlayerState() {
    var wasPlaying = false;
    _subscriptions.add(
      _player.playerStateStream.listen((state) {
        // The notification's keys reach the player directly.
        if (state.playing && !wasPlaying) _forgetInterruption();
        wasPlaying = state.playing;
        _updateStatus(_mapPlayerState(state));
      }),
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
    _forgetInterruption();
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
    await _fadeTo(fade, 1 / landingSteps);
    unawaited(_fadeIn(fade));
  }

  Future<void> _fadeIn(Object fade) async {
    for (var step = 2; step <= landingSteps; step++) {
      await Future<void>.delayed(landingFade ~/ landingSteps);
      await _fadeTo(fade, step / landingSteps);
    }
  }

  Future<void> _fadeTo(Object fade, double level) async {
    if (_fade != fade || _disposed) return;
    _level = level;
    await _player.setVolume(_volume);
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
    _forgetInterruption();
    try {
      await stopTuningSound();
      await _player.pause();
    } catch (_) {
      _updateStatus(PlaybackStatus.error);
    }
  }

  @override
  Future<void> stop() async {
    _forgetInterruption();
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
    await _callAudio?.dispose();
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
