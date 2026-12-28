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

  /// Whether [CallAudio.released], asked now, has completed.
  bool Function() ask(FakeAsync async) {
    var done = false;
    unawaited(audio.released().then((_) => done = true));
    async.flushMicrotasks();
    return () => done;
  }

  test('without a call there is nothing to wait for', () {
    withCallAudio((async) => expect(ask(async)(), isTrue));
  });

  test('waits for the headphones to leave call mode and settle', () {
    withCallAudio((async) {
      headset.add(true);
      final released = ask(async);
      async.elapse(const Duration(seconds: 2));
      expect(released(), isFalse);

      headset.add(false);
      async.elapse(const Duration(milliseconds: 400));
      expect(released(), isFalse);
      async.elapse(const Duration(milliseconds: 100));
      expect(released(), isTrue);
    });
  });

  test('settles also when call mode ended just before', () {
    withCallAudio((async) {
      headset
        ..add(true)
        ..add(false);
      final released = ask(async);
      expect(released(), isFalse);
      async.elapse(CallAudio.settle);
      expect(released(), isTrue);
    });
  });

  test('waits for the phone to leave the call', () {
    withCallAudio((async) {
      inCall = true;
      final released = ask(async);
      async.elapse(const Duration(seconds: 1));
      expect(released(), isFalse);
      inCall = false;
      async.elapse(CallAudio.checkEvery);
      expect(released(), isTrue);
    });
  });

  test('gives up on an app that never leaves the call', () {
    withCallAudio((async) {
      inCall = true;
      final released = ask(async);
      async.elapse(CallAudio.longestWait);
      expect(released(), isTrue);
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

  test('tells whether headphones were in call mode, once', () {
    withCallAudio((async) {
      final answers = <bool>[];
      void ask() {
        unawaited(audio.released().then(answers.add));
        async.elapse(CallAudio.settle);
      }

      inCall = true;
      ask();
      inCall = false;
      async.elapse(CallAudio.checkEvery);
      expect(answers, [false]);

      headset
        ..add(true)
        ..add(false);
      ask();
      ask();
      expect(answers, [false, true, false]);
    });
  });

  test('forgets a call from before the interruption', () {
    withCallAudio((async) {
      headset
        ..add(true)
        ..add(false);
      async.elapse(CallAudio.settle);
      audio.interruptionBegins();
      bool? used;
      unawaited(audio.released().then((value) => used = value));
      async.flushMicrotasks();
      expect(used, isFalse);
    });
  });

  test('remembers headphones already in call mode as it begins', () {
    withCallAudio((async) {
      headset.add(true);
      audio.interruptionBegins();
      headset.add(false);
      bool? used;
      unawaited(audio.released().then((value) => used = value));
      async.elapse(CallAudio.settle);
      expect(used, isTrue);
    });
  });

  test('music is back only when it leaves the call channel', () {
    withCallAudio((async) {
      onCallRoute = true;
      var back = false;
      unawaited(audio.musicBack().then((_) => back = true));
      async.elapse(const Duration(seconds: 1));
      expect(back, isFalse);
      onCallRoute = false;
      async.elapse(CallAudio.checkEvery);
      expect(back, isTrue);
    });
  });

  test('a route stuck on the call channel does not hold forever', () {
    withCallAudio((async) {
      onCallRoute = true;
      var back = false;
      unawaited(audio.musicBack().then((_) => back = true));
      async.elapse(CallAudio.longestWait);
      expect(back, isTrue);
    });
  });
}
