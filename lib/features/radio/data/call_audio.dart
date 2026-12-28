import 'dart:async';

import 'package:audio_session/audio_session.dart';

/// Tells when the phone is out of its call audio. A voice message or a call
/// puts Bluetooth headphones in call mode; they take a moment to go back to
/// music, and what plays meanwhile sounds like a phone call.
class CallAudio {
  /// [headset] emits whether the Bluetooth call channel is open, [inCall]
  /// reads whether another app keeps the phone in a call.
  CallAudio({
    required Stream<bool> headset,
    required Future<bool> Function() inCall,
  }) : _inCall = inCall {
    _subscription = headset.listen((open) {
      if (_headsetOpen && !open) _settled = Future<void>.delayed(settle);
      _headsetOpen = open;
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
    );
  }

  static const checkEvery = Duration(milliseconds: 200);

  /// From the end of call mode to clean music in the headphones.
  static const settle = Duration(milliseconds: 500);

  /// An app that never leaves call mode must not keep the radio silent.
  static const longestWait = Duration(seconds: 5);

  final Future<bool> Function() _inCall;
  late final StreamSubscription<bool> _subscription;
  bool _headsetOpen = false;
  Future<void> _settled = Future.value();

  /// Completes once music sounds like music again, or after [longestWait].
  Future<void> released() async {
    for (var waited = Duration.zero; waited < longestWait;) {
      if (!_headsetOpen && !await _phoneInCall()) return _settled;
      await Future<void>.delayed(checkEvery);
      waited += checkEvery;
    }
  }

  Future<bool> _phoneInCall() async {
    try {
      return await _inCall();
    } catch (_) {
      // Without an answer the radio plays, as it would without waiting.
      return false;
    }
  }

  Future<void> dispose() => _subscription.cancel();
}
