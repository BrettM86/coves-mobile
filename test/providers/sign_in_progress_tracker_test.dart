import 'dart:async';

import 'package:coves_flutter/providers/sign_in_progress_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

// The tracker reports a sign-in in progress exactly while at least one
// tracked future is unfinished, and notifies only when that changes.

void main() {
  late SignInProgressTracker tracker;
  late List<bool> notified;

  setUp(() {
    tracker = SignInProgressTracker();
    notified = [];
    tracker.addListener(() => notified.add(tracker.isInProgress));
  });

  tearDown(() => tracker.dispose());

  test('one tracked future: in progress until it completes', () async {
    final signIn = Completer<String>();

    final tracked = tracker.track(signIn.future);

    expect(tracker.isInProgress, isTrue);
    expect(notified, [true]);

    signIn.complete('did:plc:alice');

    expect(await tracked, 'did:plc:alice');
    expect(tracker.isInProgress, isFalse);
    expect(notified, [true, false]);
  });

  test('a failing future: the same error is rethrown and the tracker '
      'finishes', () async {
    final signIn = Completer<void>();
    final error = StateError('sign-in failed');

    final tracked = tracker.track(signIn.future);
    expect(tracker.isInProgress, isTrue);

    signIn.completeError(error);

    await expectLater(tracked, throwsA(same(error)));
    expect(tracker.isInProgress, isFalse);
    expect(notified, [true, false]);
  });

  test('two overlapping futures: in progress until the last one finishes, '
      'whichever finishes first', () async {
    final first = Completer<void>();
    final second = Completer<void>();

    final trackedFirst = tracker.track(first.future);
    final trackedSecond = tracker.track(second.future);

    expect(tracker.isInProgress, isTrue);
    expect(notified, [true]);

    second.complete();
    await trackedSecond;

    expect(tracker.isInProgress, isTrue);
    expect(notified, [true]);

    first.complete();
    await trackedFirst;

    expect(tracker.isInProgress, isFalse);
    expect(notified, [true, false]);
  });
}
