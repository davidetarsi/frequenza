import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/flight_failure.dart';
import '../domain/journey.dart';
import '../domain/radio_audio_service.dart';
import '../domain/radio_repository.dart';
import '../domain/radio_session.dart';
import '../domain/radio_station.dart';
import 'flight_timing.dart';
import 'radio_providers.dart';

part 'radio_controller.g.dart';

/// Runs the radio's effects (static, stream, timers); every change of
/// state is decided by [next].
@Riverpod(keepAlive: true)
class RadioController extends _$RadioController {
  Object? _currentTuneToken;

  /// Completed when the attempt running now ends or is abandoned (a stop,
  /// a new flight): the catalog stops searching for it.
  Completer<void>? _giveUp;

  /// The last title the stream sent, kept through the flight: the session
  /// drops titles until the station lands.
  String? _trackTitle;

  /// Runs while the station on air buffers: a stream that stays silent
  /// is reconnected instead of leaving the radio stuck.
  Timer? _stall;

  /// Runs while the station on air is paused: a long pause closes the
  /// stream, and with it the notification.
  Timer? _pause;

  /// The breaks of the station on air, forgotten once it plays for a while
  /// or the listener starts a flight.
  int _breaks = 0;
  Timer? _breakWindow;

  RadioAudioService get _audioService => ref.read(radioAudioServiceProvider);

  void _apply(RadioEvent event) => state = next(state, event);

  @override
  RadioSession build() {
    final audio = ref.watch(radioAudioServiceProvider);
    var active = true;
    final statusSubscription = audio.playbackStatusStream.listen((status) {
      if (!active) return;
      final before = state;
      // Broken while silent (paused, or already closed): it must not play
      // again by itself.
      if (status == PlaybackStatus.error &&
          before is OnAir &&
          before.playback != OnAirPlayback.playing &&
          before.playback != OnAirPlayback.buffering) {
        unawaited(_audioService.stop());
        return;
      }
      _apply(PlaybackChanged(status));
      _watchStall();
      _watchPause();
      if (status == PlaybackStatus.error && before is OnAir) _onBreak(before);
    });
    final trackSubscription = audio.trackTitleStream.listen((title) {
      if (!active) return;
      _trackTitle = title;
      _apply(TrackChanged(title));
    });
    // A pause from the system ends a flight; on air the player already
    // paused, and the status reports it.
    final pauseSubscription = audio.systemPauses.listen((_) {
      if (active && state is Flying) unawaited(stop());
    });
    ref.onDispose(() {
      active = false;
      _stall?.cancel();
      _pause?.cancel();
      _breakWindow?.cancel();
      unawaited(pauseSubscription.cancel());
      _currentTuneToken = null;
      _abandonSearch();
      unawaited(statusSubscription.cancel());
      unawaited(trackSubscription.cancel());
      unawaited(audio.stopTuningSound());
    });
    return const RadioSession.off(Journey());
  }

  /// Flies to a random station, retrying after a lost signal, away from the
  /// stations just heard. [countries] limits it to the chosen ones.
  Future<void> tuneRandom({Set<String>? countries}) {
    // Landing ends the flight: a station picked before in this flight is
    // one that did not play.
    final tried = <String>{};
    return _fly((cancel) async {
      final station = await ref
          .read(radioRepositoryProvider)
          .getRandomStation(
            countries: countries,
            avoid: {..._justHeard(), ...tried},
            cancel: cancel,
          );
      if (station != null) tried.add(station.id);
      return station;
    }, retries: ref.read(flightTimingProvider).autoRetries);
  }

  /// The stations left behind and the last one that landed.
  Set<String> _justHeard() {
    final journey = state.journey;
    return {
      for (final station in journey.previous) station.id,
      ?journey.landed?.id,
    };
  }

  /// Flies to a chosen station (e.g. a favorite), without retrying.
  Future<void> tuneTo(RadioStation station) async =>
      _fly((_) async => station, retries: 0, target: station);

  /// Flies back to the last station left behind; it leaves the stack only
  /// once landed, so a failed or cancelled return keeps it. With nothing
  /// left behind it reconnects the last station that landed.
  Future<void> tuneBack() async {
    final journey = state.journey;
    if (journey.canGoBack) {
      final station = journey.previous.last;
      return _fly((_) async => station, retries: 0, kind: FlightKind.back);
    }
    final station = journey.landed;
    if (station == null) return;
    await _fly((_) async => station, retries: 0, kind: FlightKind.reconnect);
  }

  void _watchStall() {
    _stall?.cancel();
    final session = state;
    if (session is! OnAir || session.playback != OnAirPlayback.buffering) {
      return;
    }
    final station = session.station;
    _stall = Timer(ref.read(flightTimingProvider).stallTimeout, () {
      final now = state;
      if (now is! OnAir ||
          now.playback != OnAirPlayback.buffering ||
          now.station != station) {
        return;
      }
      unawaited(_reconnect(station, automatic: true));
    });
  }

  /// A stream broke on air: reconnected at once, unless it keeps breaking.
  void _onBreak(OnAir before) {
    final timing = ref.read(flightTimingProvider);
    _breaks++;
    _breakWindow?.cancel();
    if (_breaks > timing.autoRetries) {
      unawaited(_audioService.stop());
    } else {
      unawaited(_reconnect(before.station, automatic: true));
    }
  }

  Future<void> _reconnect(RadioStation station, {bool automatic = false}) =>
      _fly(
        (_) async => station,
        retries: ref.read(flightTimingProvider).autoRetries,
        kind: FlightKind.reconnect,
        automatic: automatic,
      );

  void _watchPause() {
    _pause?.cancel();
    final session = state;
    if (session is! OnAir || session.playback != OnAirPlayback.paused) return;
    final station = session.station;
    _pause = Timer(ref.read(flightTimingProvider).pauseTimeout, () {
      final now = state;
      if (now is OnAir &&
          now.playback == OnAirPlayback.paused &&
          now.station == station) {
        unawaited(_audioService.stop());
      }
    });
  }

  /// One flight: every attempt lasts at least [FlightTiming.minimum] and
  /// lands only once the station really plays. An [automatic] one ignores
  /// [retries] and keeps trying for [FlightTiming.reconnectWindow].
  Future<void> _fly(
    Future<RadioStation?> Function(Future<void> cancel) pick, {
    required int retries,
    FlightKind kind = FlightKind.forward,
    RadioStation? target,
    bool automatic = false,
  }) async {
    final token = Object();
    _currentTuneToken = token;
    _abandonSearch();
    _stall?.cancel();
    _pause?.cancel();
    if (!automatic) _breaks = 0;
    bool current() => _currentTuneToken == token;
    final timing = ref.read(flightTimingProvider);
    final clock = Stopwatch()..start();

    _apply(FlightStarted(kind, target: target));
    await _audioService.startTuningSound();

    for (var attempt = 0; current(); attempt++) {
      if (attempt > 0) _apply(const RetryStarted());
      final (station, reason) = await _attempt(pick, timing, current);
      if (!current()) return;
      if (station != null) return _land(station, current);

      await _audioService.stop();
      if (!current()) return;
      final pause = automatic
          ? timing.reconnectPause(attempt)
          : timing.signalLostPause;
      final retrying = automatic
          ? clock.elapsed + pause < timing.reconnectWindow
          : attempt < retries;
      if (!retrying) {
        await _audioService.stopTuningSound();
        if (current()) _apply(AttemptFailed(reason, retrying: false));
        return;
      }
      _apply(AttemptFailed(reason, retrying: true));
      // No minute of static in the ears while the network is away.
      if (attempt >= timing.autoRetries) await _audioService.stopTuningSound();
      if (!current()) return;
      await Future<void>.delayed(pause);
    }
  }

  void _abandonSearch() {
    final giveUp = _giveUp;
    _giveUp = null;
    if (giveUp != null && !giveUp.isCompleted) giveUp.complete();
  }

  /// The station once it plays, or null and what went wrong.
  Future<(RadioStation?, FlightFailure)> _attempt(
    Future<RadioStation?> Function(Future<void> cancel) pick,
    FlightTiming timing,
    bool Function() current,
  ) async {
    var expired = false;
    final giveUp = Completer<void>();
    _giveUp = giveUp;
    // What to blame if the attempt ends now: a timeout stops it at any step.
    var reason = FlightFailure.network;
    bool alive() => current() && !expired;
    Future<RadioStation> connect() async {
      final RadioStation? station;
      try {
        station = await pick(giveUp.future);
      } catch (e) {
        reason = e is CatalogException ? e.reason : FlightFailure.catalog;
        rethrow;
      }
      if (station == null) {
        reason = FlightFailure.noStation;
        throw StateError('No station found');
      }
      if (!alive()) throw StateError('Flight cancelled');
      reason = FlightFailure.stream;
      await _audioService.playStation(station);
      if (!alive()) throw StateError('Flight cancelled');
      await _untilPlaying();
      return station;
    }

    try {
      final (station, _) = await (
        connect().timeout(timing.attemptTimeout),
        Future<void>.delayed(timing.minimum),
      ).wait;
      return (station, reason);
    } catch (_) {
      return (null, reason);
    } finally {
      expired = true;
      if (!giveUp.isCompleted) giveUp.complete();
      if (identical(_giveUp, giveUp)) _giveUp = null;
    }
  }

  Future<void> _untilPlaying() async {
    final audio = _audioService;
    var status = audio.currentStatus;
    if (status != PlaybackStatus.playing && status != PlaybackStatus.error) {
      status = await audio.playbackStatusStream.firstWhere(
        (s) => s == PlaybackStatus.playing || s == PlaybackStatus.error,
      );
    }
    if (status == PlaybackStatus.error) throw StateError('Stream failed');
  }

  Future<void> _land(RadioStation station, bool Function() current) async {
    await _audioService.stopTuningSound(fade: true);
    if (!current()) return;
    await _audioService.land(station);
    if (!current()) return;
    // A pause may have arrived while the flight ignored audio events.
    _apply(
      Landed(
        station,
        paused: _audioService.currentStatus == PlaybackStatus.paused,
        trackTitle: _trackTitle,
      ),
    );
    // From here, not from the break: reconnecting is not listening.
    _breakWindow?.cancel();
    if (_breaks == 0) return;
    _breakWindow = Timer(
      ref.read(flightTimingProvider).breakWindow,
      () => _breaks = 0,
    );
  }

  /// Resumes the station on air; once its stream has closed (a long pause,
  /// the app swiped away) it reconnects the station instead.
  Future<void> play() async {
    final session = state;
    if (session is! OnAir) return;
    return switch (session.playback) {
      OnAirPlayback.ended ||
      OnAirPlayback.broken => _reconnect(session.station),
      _ => _audioService.play(),
    };
  }

  Future<void> pause() async {
    await _audioService.pause();
  }

  Future<void> stop() async {
    final token = Object();
    _currentTuneToken = token;
    _abandonSearch();
    _stall?.cancel();
    _pause?.cancel();
    await _audioService.stopTuningSound();
    if (_currentTuneToken != token) return;
    await _audioService.stop();
    if (_currentTuneToken == token) _apply(const SwitchedOff());
  }
}
