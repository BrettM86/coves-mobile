// B3 and B4: the comment composer's NSFW switch. A reply starts with it off;
// an edit starts from the comment's own nsfw self-label. Either way the
// submit payload carries the switch.

import 'dart:async';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'reply_screen_test_harness.dart';

const _editedUri = 'at://did:plc:testuser/social.coves.community.comment/e1';

CommentView _nsfwComment() => CommentView(
  uri: _editedUri,
  cid: 'cid-e1',
  record: const CommentRecord(
    content: 'A comment I marked NSFW',
    labels: {
      r'$type': 'com.atproto.label.defs#selfLabels',
      'values': [
        {'val': 'nsfw'},
      ],
    },
  ),
  createdAt: DateTime.parse('2025-01-01T12:00:00Z'),
  indexedAt: DateTime.parse('2025-01-01T12:00:00Z'),
  author: AuthorView(did: 'did:plc:testuser', handle: 'testuser.coves.test'),
  post: CommentRef(uri: testPostUri, cid: testPostCid),
  stats: const CommentStats(),
);

final _nsfwSwitch = find.semantics.byLabel('NSFW');

void main() {
  late ReplyScreenHarness harness;

  setUp(() => harness = ReplyScreenHarness());
  tearDown(() => harness.dispose());

  testWidgets('B3 the reply composer has an NSFW switch, off by default, and '
      'Send carries it once turned on', (tester) async {
    final semantics = tester.ensureSemantics();
    final submissions = <(String, bool)>[];
    await harness.pumpBase(tester);
    await harness.pushReply(
      tester,
      comment: createComment('at://did:plc:author/comment/1'),
      onSubmit: (content, facets, embed, {required isNsfw}) async {
        submissions.add((content, isNsfw));
      },
    );

    expect(_nsfwSwitch, findsOne, reason: 'the NSFW switch');
    expect(
      _nsfwSwitch.evaluate().single,
      isSemantics(label: 'NSFW', hasToggledState: true, isToggled: false),
    );

    tester.semantics.tap(_nsfwSwitch);
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'A sensitive reply');
    await tester.pump();
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();

    expect(submissions, [('A sensitive reply', true)]);
    semantics.dispose();
  });

  testWidgets('F5 the switch is disabled while a reply is sending, and the '
      'send carries the switch as it was when Send was pressed', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final lookup = Completer<String>();
    when(harness.mockApiService.resolveHandle(handle: 'alice.test'))
        .thenAnswer((_) => lookup.future);
    final submissions = <bool>[];
    await harness.pumpBase(tester);
    await harness.pushReply(
      tester,
      comment: createComment('at://did:plc:author/comment/1'),
      onSubmit: (content, facets, embed, {required isNsfw}) async {
        submissions.add(isNsfw);
      },
    );
    await tester.tap(find.text('NSFW'));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'Hi @alice.test');
    await tester.pump();

    await tapSendAndPumpUntilInFlight(tester);

    expect(
      _nsfwSwitch.evaluate().single,
      isSemantics(
        label: 'NSFW',
        hasToggledState: true,
        isToggled: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
      reason: 'the switch is disabled while sending',
    );
    for (final target in [find.text('NSFW'), find.byType(Switch)]) {
      await tester.tap(target, warnIfMissed: false);
      await tester.pump();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    }

    lookup.complete('did:plc:alice');
    await tester.pumpAndSettle();

    expect(submissions, [true]);
    semantics.dispose();
  });

  testWidgets('B4 editing a comment self-labelled nsfw opens with the switch '
      'on, and Save with it turned off carries off', (tester) async {
    final semantics = tester.ensureSemantics();
    final submissions = <bool>[];
    await harness.pumpBase(tester);
    unawaited(
      harness.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => ReplyScreen(
            editing: _nsfwComment(),
            onSubmit: (content, facets, embed, {required isNsfw}) async {
              submissions.add(isNsfw);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(_nsfwSwitch, findsOne, reason: 'the NSFW switch');
    expect(
      _nsfwSwitch.evaluate().single,
      isSemantics(label: 'NSFW', hasToggledState: true, isToggled: true),
    );

    tester.semantics.tap(_nsfwSwitch);
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(submissions, [false]);
    semantics.dispose();
  });
}
