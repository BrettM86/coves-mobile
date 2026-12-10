import 'package:flutter/foundation.dart';

/// Waits between re-reads of a post whose community removal record may lag
/// behind a restore.
const communityRecordCatchUpDelays = <Duration>[
  Duration(milliseconds: 300),
  Duration(milliseconds: 700),
  Duration(milliseconds: 1500),
];

/// Reads with [read] and, while [stillRemovedByCommunity] holds, waits each
/// of [communityRecordCatchUpDelays] and reads again.
///
/// Any failed read throws: a follow-up failure says nothing about the
/// community record, so the earlier, stale read is not returned in its
/// place. Once [shouldContinue] answers false after a wait (the caller's
/// surface is gone, superseded, or the session changed), no further read
/// is made and null is returned: the earlier read is stale and must not be
/// published. After the last follow-up its read is returned unchecked.
Future<T?> rereadWhileCommunityRecordLags<T>({
  required Future<T> Function() read,
  required bool Function(T result) stillRemovedByCommunity,
  Future<void> Function(Duration delay)? sleep,
  bool Function()? shouldContinue,
}) async {
  final wait = sleep ?? Future<void>.delayed;
  var result = await read();
  for (final delay in communityRecordCatchUpDelays) {
    if (!stillRemovedByCommunity(result)) {
      return result;
    }
    await wait(delay);
    if (!(shouldContinue?.call() ?? true)) {
      return null;
    }
    try {
      result = await read();
    } on Exception catch (error) {
      if (kDebugMode) {
        debugPrint(
          'Community record catch-up re-read failed: ${error.runtimeType}',
        );
      }
      rethrow;
    }
  }
  return result;
}
