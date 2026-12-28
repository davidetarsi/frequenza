import 'dart:async';

import 'package:audio_session/audio_session.dart';

import '../../../app/platform/data/native_channel.dart';

/// Tells when the phone is out of its call audio. A voice message or a call
/// puts Bluetooth headphones in call mode; they take a moment to go back to
/// music, and what plays meanwhile sounds like a phone call.
class CallAudio {
  /// [headset] emits whether the Bluetooth call channel is open, [inCall]
  /// reads whether another app keeps the phone in a call, [onCallRoute]
  /// whether the system still sends music to the call channel.
  CallAudio({
    required Stream<bool> headset,
    required Future<bool> Function() inCall,
    required Future<bool> Function() onCallRoute,
  }) : _inCall = inCall,
       _onCallRoute = onCallRoute {
    _subscription = headset.listen((open) {
      if (_headsetOpen && !open) _settled = Future<void>.delayed(settle);
      _headsetOpen = open;
      if (open) _headsetUsed = true;
    });
  }

  factory CallAudio.android() {
    final manager = AndroidAudioManager();
    return CallAudio(
      headset: manager.scoAudioEventStream.map(
        (event) =>
            event.currentState == AndroidScoAudioState.connected ||
            event.currentState == AndroidScoAudioState.connecting,
      ),
      inCall: () async {
        final mode = await manager.getMode();
        return mode == AndroidAudioHardwareMode.inCall ||
            mode == AndroidAudioHardwareMode.inCommunication;
      },
      onCallRoute: () async =>
          await nativeChannel.invokeMethod<bool>('musicOnCallRoute') ?? false,
    );
  }

  static const checkEvery = Duration(milliseconds: 200);

  /// From the end of call mode to clean music in the headphones.
  static const settle = Duration(milliseconds: 500);

  /// An app that never leaves call mode must not keep the radio silent.
  static const longestWait = Duration(seconds: 5);

  final Future<bool> Function() _inCall;
  final Future<bool> Function() _onCallRoute;
  late final StreamSubscription<bool> _subscription;
  bool _headsetOpen = false;
  bool _headsetUsed = false;
  Future<void> _settled = Future.value();

  /// Call mode from before an interruption does not count for its end.
  void interruptionBegins() => _headsetUsed = _headsetOpen;

  /// Completes once the call is over, or after [longestWait]: true when
  /// Bluetooth headphones were in call mode.
  Future<bool> released() async {
    final over = await _waitWhile(_inCall);
    if (over) await _settled;
    final used = _headsetUsed;
    _headsetUsed = _headsetOpen;
    return used;
  }

  /// Completes once the system sends music to the music channel again, or
  /// after [longestWait].
  Future<void> musicBack() => _waitWhile(_onCallRoute);

  /// Waits for the headphones to close the call channel and for [busy] to
  /// end; false when [longestWait] ran out.
  Future<bool> _waitWhile(Future<bool> Function() busy) async {
    for (var waited = Duration.zero; waited < longestWait;) {
      if (!_headsetOpen && !await _ask(busy)) return true;
      await Future<void>.delayed(checkEvery);
      waited += checkEvery;
    }
    return false;
  }

  Future<bool> _ask(Future<bool> Function() question) async {
    try {
      return await question();
    } catch (_) {
      // Without an answer the radio plays, as it would without waiting.
      return false;
    }
  }

  Future<void> dispose() => _subscription.cancel();
}
