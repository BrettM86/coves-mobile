// Copy shown when a label appeal fails.

import 'api_exceptions.dart';

/// The server error names after which the appeal cannot be retried, so the
/// appeal sheet closes instead of staying open.
const Set<String> finalLabelAppealErrorCodes = {
  'AppealAlreadyOpen',
  'AlreadyAppealed',
  'NoActiveLabel',
};

/// The message shown for an appeal that failed with [error].
String labelAppealErrorMessage(Object error) {
  final errorCode = error is ApiException ? error.errorCode : null;
  return switch (errorCode) {
    'AppealAlreadyOpen' => 'You already have an open appeal for this.',
    'AlreadyAppealed' => 'You already appealed this version.',
    'NoActiveLabel' => 'This no longer has a Coves moderation label.',
    'SubjectChanged' =>
      'This changed after it was labeled. Reload and try again.',
    _ => "Couldn't send your appeal. Try again.",
  };
}

/// Whether [error] ends the appeal, so the appeal sheet should close.
bool isFinalLabelAppealError(Object error) =>
    error is ApiException &&
    finalLabelAppealErrorCodes.contains(error.errorCode);

/// The message shown for a community label appeal that failed with [error].
String communityLabelAppealErrorMessage(Object error) {
  final errorCode = error is ApiException ? error.errorCode : null;
  return switch (errorCode) {
    'NoActiveLabel' =>
      'This no longer has a community NSFW label, so there is nothing to '
          'appeal.',
    'NotSubjectAuthor' => 'Only the author can appeal this label.',
    'NotAppealable' => 'Appeals of this label are not available here.',
    _ => labelAppealErrorMessage(error),
  };
}

/// The server error names after which a community label appeal cannot be
/// retried, so the appeal sheet closes instead of staying open.
const Set<String> finalCommunityLabelAppealErrorCodes = {
  'NoActiveLabel',
  'NotSubjectAuthor',
  'NotAppealable',
  'AppealAlreadyOpen',
  'AlreadyAppealed',
};

/// Whether [error] ends the community label appeal, so the appeal sheet
/// should close.
bool isFinalCommunityLabelAppealError(Object error) =>
    error is ApiException &&
    finalCommunityLabelAppealErrorCodes.contains(error.errorCode);
