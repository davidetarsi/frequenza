import 'dart:math';

/// How long a flight may take: see the "Segnale perso" rules in the design.
class FlightTiming {
  const FlightTiming({
    this.minimum = const Duration(seconds: 1),
    this.attemptTimeout = const Duration(seconds: 12),
    this.autoRetries = 2,
    this.signalLostPause = const Duration(milliseconds: 900),
    this.stallTimeout = const Duration(seconds: 10),
    this.pauseTimeout = const Duration(minutes: 10),
    this.breakWindow = const Duration(minutes: 1),
    this.reconnectWindow = const Duration(minutes: 1),
  });

  final Duration minimum, attemptTimeout, signalLostPause;

  /// How long a station on air may stay silent before reconnecting.
  final Duration stallTimeout;

  /// How long a pause may last before the stream and its notification
  /// close: a live radio would resume from now anyway.
  final Duration pauseTimeout;

  /// How long a station must play after a break before the breaks are
  /// forgotten: one that keeps breaking is not reconnected forever.
  final Duration breakWindow;

  /// How long a station that broke by itself is tried again, for a network
  /// that comes back (a tunnel, a lift).
  final Duration reconnectWindow;

  /// The wait before trying that station again: it doubles each time, up to
  /// ten seconds.
  Duration reconnectPause(int attempt) {
    final pause = signalLostPause * (1 << min(attempt, 10));
    return pause < _longestPause ? pause : _longestPause;
  }

  static const _longestPause = Duration(seconds: 10);

  /// Extra random stations tried by Tune after a lost signal.
  final int autoRetries;
}
