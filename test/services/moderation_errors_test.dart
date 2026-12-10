import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/moderation_errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('U1 maps moderation errors to their recovery and user-visible copy', () {
    final cases =
        <
          ({
            Object exception,
            ModerationErrorCode code,
            ModerationRecovery recovery,
            String message,
          })
        >[
          (
            exception: ApiException(
              'conflict',
              statusCode: 400,
              errorCode: 'StateConflict',
            ),
            code: ModerationErrorCode.stateConflict,
            recovery: ModerationRecovery.reloadAndConfirm,
            message: 'Someone else acted on this first. Confirm again.',
          ),
          (
            exception: ApiException(
              'edited',
              statusCode: 400,
              errorCode: 'ContentChanged',
            ),
            code: ModerationErrorCode.contentChanged,
            recovery: ModerationRecovery.showNewVersion,
            message:
                'The author edited this post. '
                'Review the new version before acting.',
          ),
          (
            exception: ApiException(
              'conflict',
              statusCode: 400,
              errorCode: 'IdempotencyConflict',
            ),
            code: ModerationErrorCode.idempotencyConflict,
            recovery: ModerationRecovery.reloadAndConfirm,
            message: 'Something went wrong. Confirm again.',
          ),
          for (final (code, mapped) in [
            ('DecisionNotFound', ModerationErrorCode.decisionNotFound),
            ('InvalidDecision', ModerationErrorCode.invalidDecision),
            ('SubjectNotFound', ModerationErrorCode.subjectNotFound),
            ('InvalidSubject', ModerationErrorCode.invalidSubject),
          ])
            (
              exception: ApiException('gone', statusCode: 400, errorCode: code),
              code: mapped,
              recovery: ModerationRecovery.reloadSubject,
              message: 'This item changed. Showing the latest version.',
            ),
          (
            exception: ServerException(
              'down',
              statusCode: 503,
              errorCode: 'ModerationUnavailable',
            ),
            code: ModerationErrorCode.moderationUnavailable,
            recovery: ModerationRecovery.ambiguousRetry,
            message: 'Moderation is temporarily unavailable. Try again.',
          ),
          (
            exception: ApiException(
              'forbidden',
              statusCode: 403,
              errorCode: 'Forbidden',
            ),
            code: ModerationErrorCode.forbidden,
            recovery: ModerationRecovery.revokeAuthority,
            message: 'You no longer have admin access.',
          ),
          for (final (code, mapped) in [
            ('UnsupportedReason', ModerationErrorCode.unsupportedReason),
            ('UnsupportedLabel', ModerationErrorCode.unsupportedLabel),
            ('InvalidRequest', ModerationErrorCode.invalidRequest),
          ])
            (
              exception: ApiException(
                'invalid',
                statusCode: 400,
                errorCode: code,
              ),
              code: mapped,
              recovery: ModerationRecovery.clientBug,
              message: "Couldn't complete this action.",
            ),
          (
            exception: NetworkException('connection lost'),
            code: ModerationErrorCode.network,
            recovery: ModerationRecovery.ambiguousRetry,
            message: 'Moderation is temporarily unavailable. Try again.',
          ),
          (
            exception: ServerException('down', statusCode: 503),
            code: ModerationErrorCode.moderationUnavailable,
            recovery: ModerationRecovery.ambiguousRetry,
            message: 'Moderation is temporarily unavailable. Try again.',
          ),
          (
            exception: ServerException(
              'internal',
              statusCode: 500,
              errorCode: 'InternalServerError',
            ),
            code: ModerationErrorCode.moderationUnavailable,
            recovery: ModerationRecovery.ambiguousRetry,
            message: 'Moderation is temporarily unavailable. Try again.',
          ),
          (
            exception: FederationException('Failed host lookup'),
            code: ModerationErrorCode.network,
            recovery: ModerationRecovery.ambiguousRetry,
            message: 'Moderation is temporarily unavailable. Try again.',
          ),
          (
            exception: ApiException(
              'new code',
              statusCode: 400,
              errorCode: 'SomethingNew',
            ),
            code: ModerationErrorCode.unknown,
            recovery: ModerationRecovery.clientBug,
            message: "Couldn't complete this action.",
          ),
        ];

    for (final row in cases) {
      final mapped = ModerationError.fromException(row.exception);
      expect(mapped.code, row.code, reason: '${row.exception}');
      expect(mapped.recovery, row.recovery, reason: '${row.exception}');
      expect(mapped.message, row.message, reason: '${row.exception}');
    }
  });

  group('B7 community procedure errors', () {
    for (final row in [
      (
        name: 'RateLimitExceeded',
        exception: ApiException(
          'slow down',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
        code: ModerationErrorCode.rateLimitExceeded,
        message: 'You have reached the removal limit for now. Try again later.',
      ),
      (
        name: 'HTTP 429 without an XRPC code',
        exception: ApiException('too many requests', statusCode: 429),
        code: ModerationErrorCode.rateLimitExceeded,
        message: 'You have reached the removal limit for now. Try again later.',
      ),
      (
        name: 'PostNotFound',
        exception: ApiException(
          'gone',
          statusCode: 404,
          errorCode: 'PostNotFound',
        ),
        code: ModerationErrorCode.postNotFound,
        message: 'This post no longer exists.',
      ),
      (
        name: 'CommentNotFound',
        exception: ApiException(
          'gone',
          statusCode: 404,
          errorCode: 'CommentNotFound',
        ),
        code: ModerationErrorCode.commentNotFound,
        message: 'This comment no longer exists.',
      ),
      (
        name: 'Forbidden',
        exception: ApiException(
          'forbidden',
          statusCode: 403,
          errorCode: 'Forbidden',
        ),
        code: ModerationErrorCode.forbidden,
        message: 'You are no longer a moderator of this community.',
      ),
    ]) {
      test('${row.name} under community authority', () {
        final mapped = ModerationError.fromException(
          row.exception,
          authority: ModerationAuthorityKind.community,
        );
        expect(mapped.code, row.code);
        expect(mapped.authority, ModerationAuthorityKind.community);
        expect(mapped.message, row.message);
        expect(mapped.recovery, isNot(ModerationRecovery.revokeAuthority));
      });
    }
  });
  group('appeal and label errors under community authority', () {
    for (final row in [
      (
        errorCode: 'AppealNotFound',
        statusCode: 404,
        code: ModerationErrorCode.appealNotFound,
      ),
      (
        errorCode: 'AppealAlreadyResolved',
        statusCode: 409,
        code: ModerationErrorCode.appealAlreadyResolved,
      ),
    ]) {
      test('B6 ${row.errorCode} maps to its own code', () {
        final mapped = ModerationError.fromException(
          ApiException(
            'failed',
            statusCode: row.statusCode,
            errorCode: row.errorCode,
          ),
          authority: ModerationAuthorityKind.community,
        );
        expect(mapped.code, row.code);
        expect(mapped.authority, ModerationAuthorityKind.community);
      });
    }

    test('B6 RateLimitExceeded labelMessage is the label limit copy and the '
        'removal message is unchanged', () {
      final mapped = ModerationError.fromException(
        ApiException(
          'slow down',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
        authority: ModerationAuthorityKind.community,
      );
      expect(
        mapped.labelMessage,
        'You have reached the NSFW label limit for now. Try again later.',
      );
      expect(
        mapped.message,
        'You have reached the removal limit for now. Try again later.',
      );
    });
  });
  test('B4 community label errors map to their code and label copy', () {
    final rows =
        <
          ({
            String errorCode,
            int statusCode,
            ModerationErrorCode code,
            String labelMessage,
          })
        >[
          (
            errorCode: 'ContentChanged',
            statusCode: 409,
            code: ModerationErrorCode.contentChanged,
            labelMessage:
                'This item was edited after you opened it. '
                'Review the current version, then confirm again.',
          ),
          (
            errorCode: 'SubjectRemoved',
            statusCode: 409,
            code: ModerationErrorCode.subjectRemoved,
            labelMessage:
                'This item has been removed, so it cannot be marked NSFW.',
          ),
          (
            errorCode: 'RateLimitExceeded',
            statusCode: 429,
            code: ModerationErrorCode.rateLimitExceeded,
            labelMessage:
                'You have reached the NSFW label limit for now. '
                'Try again later.',
          ),
          (
            errorCode: 'UnsupportedLabel',
            statusCode: 400,
            code: ModerationErrorCode.unsupportedLabel,
            labelMessage: "Couldn't complete this action.",
          ),
          (
            errorCode: 'PostNotFound',
            statusCode: 404,
            code: ModerationErrorCode.postNotFound,
            labelMessage: 'This post no longer exists.',
          ),
          (
            errorCode: 'CommentNotFound',
            statusCode: 404,
            code: ModerationErrorCode.commentNotFound,
            labelMessage: 'This comment no longer exists.',
          ),
        ];
    for (final row in rows) {
      final mapped = ModerationError.fromException(
        ApiException(
          'failed',
          statusCode: row.statusCode,
          errorCode: row.errorCode,
        ),
        authority: ModerationAuthorityKind.community,
      );
      expect(mapped.code, row.code, reason: row.errorCode);
      expect(mapped.labelMessage, row.labelMessage, reason: row.errorCode);
    }
  });

  group('rate limits under instance authority keep the generic mapping', () {
    for (final row in [
      (
        name: 'RateLimitExceeded',
        exception: ApiException(
          'slow down',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
      ),
      (
        name: 'HTTP 429 without an XRPC code',
        exception: ApiException('too many requests', statusCode: 429),
      ),
    ]) {
      test(row.name, () {
        final mapped = ModerationError.fromException(row.exception);
        expect(mapped.code, ModerationErrorCode.unknown);
        expect(mapped.authority, ModerationAuthorityKind.instance);
        expect(mapped.recovery, ModerationRecovery.clientBug);
        expect(mapped.message, "Couldn't complete this action.");
      });
    }
  });
  test('CommentNotFound under instance authority keeps the generic '
      'mapping', () {
    final mapped = ModerationError.fromException(
      ApiException('gone', statusCode: 404, errorCode: 'CommentNotFound'),
    );
    expect(mapped.code, ModerationErrorCode.unknown);
    expect(mapped.authority, ModerationAuthorityKind.instance);
    expect(mapped.recovery, ModerationRecovery.clientBug);
    expect(mapped.message, "Couldn't complete this action.");
  });
  test('PostNotFound under instance authority keeps the generic mapping', () {
    final mapped = ModerationError.fromException(
      ApiException('gone', statusCode: 404, errorCode: 'PostNotFound'),
    );
    expect(mapped.code, ModerationErrorCode.unknown);
    expect(mapped.authority, ModerationAuthorityKind.instance);
    expect(mapped.recovery, ModerationRecovery.clientBug);
    expect(mapped.message, "Couldn't complete this action.");
  });

  group('ban errors under community authority', () {
    for (final row in [
      (
        name: 'SubjectHoldsRole',
        exception: ApiException(
          'holds a role',
          statusCode: 400,
          errorCode: 'SubjectHoldsRole',
        ),
        code: ModerationErrorCode.subjectHoldsRole,
        banMessage:
            '@alice.test holds a role in this community. '
            'Remove their role before banning them.',
      ),
      (
        name: 'RateLimitExceeded',
        exception: ApiException(
          'slow down',
          statusCode: 429,
          errorCode: 'RateLimitExceeded',
        ),
        code: ModerationErrorCode.rateLimitExceeded,
        banMessage: 'You have reached the ban limit for now. Try again later.',
      ),
      (
        name: 'StateConflict keeps the shared message',
        exception: ApiException(
          'conflict',
          statusCode: 409,
          errorCode: 'StateConflict',
        ),
        code: ModerationErrorCode.stateConflict,
        banMessage: 'Someone else acted on this first. Confirm again.',
      ),
    ]) {
      test('B3 ${row.name}', () {
        final mapped = ModerationError.fromException(
          row.exception,
          authority: ModerationAuthorityKind.community,
        );
        expect(mapped.code, row.code);
        expect(mapped.banMessage('@alice.test'), row.banMessage);
        expect(mapped.recovery, isNot(ModerationRecovery.ambiguousRetry));
      });
    }
  });

  group('unban errors under community authority', () {
    for (final row in [
      (
        errorCode: 'RateLimitExceeded',
        statusCode: 429,
        unbanMessage:
            'You have reached the unban limit for now. Try again later.',
      ),
      (
        errorCode: 'SubjectNotFound',
        statusCode: 404,
        unbanMessage: 'No account found for @alice.test.',
      ),
      (
        errorCode: 'InvalidSubject',
        statusCode: 400,
        unbanMessage: 'No account found for @alice.test.',
      ),
      (
        errorCode: 'StateConflict',
        statusCode: 409,
        unbanMessage: 'Someone else acted on this first. Confirm again.',
      ),
    ]) {
      test('unban ${row.errorCode}', () {
        final mapped = ModerationError.fromException(
          ApiException(
            'failed',
            statusCode: row.statusCode,
            errorCode: row.errorCode,
          ),
          authority: ModerationAuthorityKind.community,
        );
        expect(mapped.unbanMessage('@alice.test'), row.unbanMessage);
      });
    }
  });

  group('invitee errors under community authority', () {
    for (final row in [
      (
        errorCode: 'InviteeHasRole',
        code: ModerationErrorCode.inviteeHasRole,
        message: 'You already hold a role in this community.',
      ),
      (
        errorCode: 'InviteeNotModerator',
        code: ModerationErrorCode.inviteeNotModerator,
        message:
            'Ownership can only go to a current moderator, '
            'and you are no longer one.',
      ),
      (
        errorCode: 'InviteeBanned',
        code: ModerationErrorCode.inviteeBanned,
        message: 'You are banned from this community.',
      ),
    ]) {
      test('B4 ${row.errorCode} maps to its own code and message', () {
        final mapped = ModerationError.fromException(
          ApiException('refused', statusCode: 400, errorCode: row.errorCode),
          authority: ModerationAuthorityKind.community,
        );

        expect(mapped.code, row.code);
        expect(mapped.message, row.message);
      });
    }
  });

  group('team errors', () {
    for (final row in [
      (
        errorCode: 'AccountNotFound',
        statusCode: 404,
        code: ModerationErrorCode.accountNotFound,
      ),
      (
        errorCode: 'CannotRemoveOwner',
        statusCode: 400,
        code: ModerationErrorCode.cannotRemoveOwner,
      ),
      (
        errorCode: 'RoleNotFound',
        statusCode: 404,
        code: ModerationErrorCode.roleNotFound,
      ),
      (
        errorCode: 'OwnerMustTransfer',
        statusCode: 400,
        code: ModerationErrorCode.ownerMustTransfer,
      ),
    ]) {
      test('B4 ${row.errorCode} maps to its own code under community '
          'authority and to unknown under instance authority', () {
        final exception = ApiException(
          'refused',
          statusCode: row.statusCode,
          errorCode: row.errorCode,
        );

        final community = ModerationError.fromException(
          exception,
          authority: ModerationAuthorityKind.community,
        );
        final instance = ModerationError.fromException(exception);

        expect(community.code, row.code);
        expect(community.recovery, isNot(ModerationRecovery.ambiguousRetry));
        expect(instance.code, ModerationErrorCode.unknown);
        expect(instance.recovery, isNot(ModerationRecovery.ambiguousRetry));
      });
    }

    for (final row in [
      (
        code: ModerationErrorCode.accountNotFound,
        action: CommunityTeamAction.invite,
        message: 'No account has this handle or DID.',
      ),
      (
        code: ModerationErrorCode.accountNotFound,
        action: CommunityTeamAction.offer,
        message: 'No account has this handle or DID.',
      ),
      (
        code: ModerationErrorCode.inviteeHasRole,
        action: CommunityTeamAction.invite,
        message: 'This account already holds a role in this community.',
      ),
      (
        code: ModerationErrorCode.inviteeHasRole,
        action: CommunityTeamAction.offer,
        message: "This account is already the community's owner.",
      ),
      (
        code: ModerationErrorCode.inviteeNotModerator,
        action: CommunityTeamAction.offer,
        message: 'Ownership can only be offered to a current moderator.',
      ),
      (
        code: ModerationErrorCode.inviteeBanned,
        action: CommunityTeamAction.invite,
        message: 'This account is banned from this community.',
      ),
      (
        code: ModerationErrorCode.inviteeBanned,
        action: CommunityTeamAction.offer,
        message: 'This account is banned from this community.',
      ),
      (
        code: ModerationErrorCode.cannotRemoveOwner,
        action: CommunityTeamAction.remove,
        message: "bob.test is the community's owner and cannot be removed.",
      ),
      (
        code: ModerationErrorCode.roleNotFound,
        action: CommunityTeamAction.remove,
        message: 'bob.test is no longer a moderator of this community.',
      ),
      (
        code: ModerationErrorCode.roleNotFound,
        action: CommunityTeamAction.resign,
        message: 'You no longer hold a moderator role in this community.',
      ),
      (
        code: ModerationErrorCode.ownerMustTransfer,
        action: CommunityTeamAction.resign,
        message: 'You are the owner. Transfer ownership before you resign.',
      ),
      (
        code: ModerationErrorCode.rateLimitExceeded,
        action: CommunityTeamAction.invite,
        message: 'Too many requests. Try again later.',
      ),
      (
        code: ModerationErrorCode.rateLimitExceeded,
        action: CommunityTeamAction.offer,
        message: 'Too many requests. Try again later.',
      ),
      (
        code: ModerationErrorCode.rateLimitExceeded,
        action: CommunityTeamAction.remove,
        message: 'Too many requests. Try again later.',
      ),
      (
        code: ModerationErrorCode.rateLimitExceeded,
        action: CommunityTeamAction.resign,
        message: 'Too many requests. Try again later.',
      ),
      (
        code: ModerationErrorCode.stateConflict,
        action: CommunityTeamAction.remove,
        message: 'Someone else acted on this first. Confirm again.',
      ),
    ]) {
      test('B4 teamMessage ${row.code.name} for ${row.action.name}', () {
        final error = ModerationError(
          row.code,
          authority: ModerationAuthorityKind.community,
        );

        expect(error.teamMessage(row.action, account: 'bob.test'), row.message);
      });
    }
  });
}
