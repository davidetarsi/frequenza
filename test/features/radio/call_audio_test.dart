import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frequenza/features/radio/data/call_audio.dart';

void main() {
  late StreamController<bool> headset;
  late bool inCall;
  late bool onCallRoute;
  late CallAudio audio;

  setUp(() {
    headset = StreamController<bool>.broadcast(sync: true);
    inCall = false;
    onCallRoute = false;
  });

  /// Runs [body] with a [CallAudio] born inside the simulated time.
  void withCallAudio(void Function(FakeAsync async) body) {
    fakeAsync((async) {
      audio = CallAudio(
        headset: headset.stream,
        inCall: () async => inCall,
        onCallRoute: () async => onCallRoute,
      );
      body(async);
      unawaited(audio.dispose());
    });
  }

  /// Whether [CallAudio.cleared], asked now, has completed.
  bool Function() ask(FakeAsync async) {
    var done = false;
    unawaited(audio.cleared().then((_) => done = true));
    async.flushMicrotasks();
    return () => done;
  }

  /// What [CallAudio.lingers] answers now.
  bool? lingers(FakeAsync async) {
    bool? answer;
    unawaited(audio.lingers().then((value) => answer = value));
    async.flushMicrotasks();
    return answer;
  }

  test('without a call there is nothing to wait for', () {
    withCallAudio((async) => expect(ask(async)(), isTrue));
  });

  test('waits for the headphones to leave call mode and settle', () {
    withCallAudio((async) {
      headset.add(true);
      final cleared = ask(async);
      async.elapse(const Duration(seconds: 2));
      expect(cleared(), isFalse);

      headset.add(false);
      async.elapse(const Duration(milliseconds: 400));
      expect(cleared(), isFalse);
      async.elapse(const Duration(milliseconds: 100));
      expect(cleared(), isTrue);
    });
  });

  test('settles also when call mode ended just before', () {
    withCallAudio((async) {
      headset
        ..add(true)
        ..add(false);
      final cleared = ask(async);
      expect(cleared(), isFalse);
      async.elapse(CallAudio.settle);
      expect(cleared(), isTrue);
    });
  });

  test('waits for the phone to leave the call', () {
    withCallAudio((async) {
      inCall = true;
      final cleared = ask(async);
      async.elapse(const Duration(seconds: 1));
      expect(cleared(), isFalse);
      inCall = false;
      async.elapse(CallAudio.checkEvery);
      expect(cleared(), isTrue);
    });
  });

  test('gives up on an app that never leaves the call', () {
    withCallAudio((async) {
      inCall = true;
      final cleared = ask(async);
      async.elapse(CallAudio.longestWait);
      expect(cleared(), isTrue);
    });
  });

  test('an unreadable phone state does not hold the radio', () {
    withCallAudio((async) {
      unawaited(audio.dispose());
      audio = CallAudio(
        headset: headset.stream,
        inCall: () async => throw StateError('No answer'),
        onCallRoute: () async => throw StateError('No answer'),
      );
      expect(ask(async)(), isTrue);
    });
  });

  test('call audio lingers after headphones in call mode', () {
    withCallAudio((async) {
      audio.interruptionBegins();
      expect(lingers(async), isFalse);
      headset
        ..add(true)
        ..add(false);
      expect(lingers(async), isTrue);
    });
  });

  test('call audio lingers while the phone is in a call', () {
    withCallAudio((async) {
      inCall = true;
      expect(lingers(async), isTrue);
    });
  });

  test('forgets a call from before the interruption', () {
    withCallAudio((async) {
      headset
        ..add(true)
        ..add(false);
      audio.interruptionBegins();
      expect(lingers(async), isFalse);
    });
  });

  test('remembers headphones already in call mode as it begins', () {
    withCallAudio((async) {
      headset.add(true);
      audio.interruptionBegins();
      headset.add(false);
      expect(lingers(async), isTrue);
    });
  });

  test('music is back only when it leaves the call channel', () {
    withCallAudio((async) {
      onCallRoute = true;
      final cleared = ask(async);
      async.elapse(const Duration(seconds: 1));
      expect(cleared(), isFalse);
      onCallRoute = false;
      async.elapse(CallAudio.checkEvery);
      expect(cleared(), isTrue);
    });
  });

  test('a route stuck on the call channel does not hold forever', () {
    withCallAudio((async) {
      onCallRoute = true;
      final cleared = ask(async);
      async.elapse(CallAudio.longestWait);
      expect(cleared(), isTrue);
    });
  });
}
