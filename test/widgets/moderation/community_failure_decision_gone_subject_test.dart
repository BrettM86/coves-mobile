// A community mutation refused because its subject is gone (deleted post or
// comment, or a removed subject for a label) reloads the subject, says why
// and closes the sheet, so nothing stays open against deleted content and a
// Reports queue entry is refreshed away.
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/community_moderation_flow.dart';
import 'package:coves_flutter/services/moderation_errors.dart';
import 'package:coves_flutter/widgets/moderation/community_failure_decision.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final row in [
    (errorCode: 'PostNotFound', message: 'This post no longer exists.'),
    (errorCode: 'CommentNotFound', message: 'This comment no longer exists.'),
    (errorCode: 'SubjectRemoved', message: "Couldn't complete this action."),
  ]) {
    test('${row.errorCode} reloads the subject and closes the sheet', () async {
      final error = ModerationError.fromException(
        ApiException('gone', statusCode: 400, errorCode: row.errorCode),
        authority: ModerationAuthorityKind.community,
      );
      expect(error.recovery, ModerationRecovery.reloadSubject);

      var reloads = 0;
      final messages = <String>[];
      final decision = await communityFailureDecision(
        CommunityFlowMutationFailed(error),
        showMessage: messages.add,
        reloadPost: () async => reloads++,
      );

      expect(decision.close, isTrue);
      expect(decision.failureMessage, isNull);
      expect(reloads, 1);
      expect(messages, [row.message]);
    });
  }
}
