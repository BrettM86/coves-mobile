// The reply screen's two-pane contract surface (keys, the handle's
// semantics actions) and the way to mount it, shared by the reply screen's
// pane tests.
import 'dart:async';
import 'dart:io';

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/screens/compose/reply_screen.dart';
import 'package:coves_flutter/utils/image_preparation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import '../../test_helpers/fake_image_cache_manager.dart';
import '../../test_helpers/fake_image_encoder.dart';
import '../../test_helpers/image_fixtures.dart';
import '../../test_helpers/image_picking_fakes.dart';
import '../../test_helpers/reply_screen_harness.dart' show pickReplyImages;
import 'reply_preview_fixtures.dart';
import 'reply_screen_test_harness.dart';

// Contract surface (keys) of the two-pane layout.
final replyContextPane = find.byKey(const ValueKey<String>('replyContextPane'));
final replyEditorPane = find.byKey(const ValueKey<String>('replyEditorPane'));
final replyPaneHandle = find.byKey(const ValueKey<String>('replyPaneHandle'));
final replyContextFade = find.byKey(const ValueKey<String>('replyContextFade'));
final replyParentAuthorRow = find.byKey(
  const ValueKey<String>('replyParentAuthorRow'),
);
final replyEditorViewport = find.byKey(
  const ValueKey<String>('replyEditorViewport'),
);

/// The header's NSFW control.
final replyNsfwToggle = find.byKey(const ValueKey<String>('replyNsfwToggle'));

// Contract surface (keys) of the earlier comments.
final replyEarlierToggle = find.byKey(
  const ValueKey<String>('replyEarlierToggle'),
);
final replyAncestorShowMore = find.byKey(
  const ValueKey<String>('replyAncestorShowMore'),
);
final replyParentAvatarRing = find.byKey(
  const ValueKey<String>('replyParentAvatarRing'),
);

/// The context pane's row for the ancestor whose uri is [uri].
Finder replyAncestorRow(String uri) =>
    find.byKey(ValueKey<String>('replyAncestorRow-$uri'));

/// Taps the "N earlier" control, asserting it reads [label], and settles.
Future<void> tapEarlier(WidgetTester tester, String label) async {
  expect(
    find.descendant(of: replyEarlierToggle, matching: find.text(label)),
    findsOneWidget,
    reason: 'the "$label" control',
  );
  await tester.tap(replyEarlierToggle);
  await tester.pumpAndSettle();
}

// Contract surface (keys) of the Read state's draft strip.
final replyDraftStrip = find.byKey(const ValueKey<String>('replyDraftStrip'));

/// The draft strip, found also under a covering route or sheet.
final replyDraftStripAnywhere = find.byKey(
  const ValueKey<String>('replyDraftStrip'),
  skipOffstage: false,
);
final replyDraftStripPreview = find.byKey(
  const ValueKey<String>('replyDraftStripPreview'),
);

/// [finder]'s matches inside the draft strip.
Finder inDraftStrip(Finder finder) =>
    find.descendant(of: replyDraftStrip, matching: finder);

/// The reply bar's Hide keyboard control.
final replyHideKeyboard = find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.label == 'Hide keyboard',
);

/// Taps Hide keyboard and lets the keyboard close: the screen enters Read.
Future<void> hideReplyKeyboard(WidgetTester tester) async {
  await tester.tap(replyHideKeyboard);
  await tester.pump();
  await stepKeyboardInset(tester, 0);
  await tester.pumpAndSettle();
}

const expandContextAction = CustomSemanticsAction(label: 'Expand context');
const collapseContextAction = CustomSemanticsAction(label: 'Collapse context');

/// Mounts the reply screen over [comment] (below [ancestors], root first)
/// or [post], or editing [editing], at [size] (dpr 1.0) and [textScale],
/// preparing picked images with [imagePreparer], replacing any earlier
/// tree. With [settle] it waits out the push and the autofocus, then opens
/// the keyboard to [inset]; without it, it returns right after the push,
/// before the first frame.
Future<ReplyScreenHarness> pumpReplyPanes(
  WidgetTester tester, {
  ThreadViewComment? comment,
  List<ThreadViewComment> ancestors = const [],
  FeedViewPost? post,
  CommentView? editing,
  Size size = const Size(400, 900),
  double inset = 0,
  double textScale = 1,
  bool settle = true,
  bool mentionRoutes = false,
  ImagePreparer? imagePreparer,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

  final harness = ReplyScreenHarness();
  addTearDown(harness.dispose);
  harness.commentsProvider.currentTimeNotifier.value = previewCurrentTime;
  await harness.pumpBase(
    tester,
    cacheManager: FakeImageCacheManager(),
    mentionRoutes: mentionRoutes,
  );
  unawaited(
    harness.navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => ReplyScreen(
          post: post,
          comment: comment,
          ancestors: ancestors,
          editing: editing,
          commentsProvider: editing == null ? harness.commentsProvider : null,
          imagePreparer: imagePreparer,
          onSubmit: (content, facets, embed, {required isNsfw}) async {},
        ),
      ),
    ),
  );
  if (!settle) {
    return harness;
  }
  await tester.pumpAndSettle();
  if (inset > 0) {
    await stepKeyboardInset(tester, inset);
    await tester.pumpAndSettle();
  }
  return harness;
}

/// Moves the keyboard inset from its current value to [bottom] in equal
/// steps, one frame each, the way a keyboard animates.
Future<void> stepKeyboardInset(
  WidgetTester tester,
  double bottom, {
  int frames = 10,
}) async {
  final from = tester.view.viewInsets.bottom;
  for (var frame = 1; frame <= frames; frame++) {
    tester.view.viewInsets = FakeViewPadding(
      bottom: from + (bottom - from) * frame / frames,
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Steps the app lifecycle from resumed down to [state] (inactive, hidden
/// or paused), the way the app leaves the foreground.
void leaveForeground(WidgetTester tester, AppLifecycleState state) {
  for (final step in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(step);
    if (step == state) {
      return;
    }
  }
}

/// Steps the app lifecycle back up to resumed from wherever it is.
void returnToForeground(WidgetTester tester) {
  for (final step in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
      tester.binding.handleAppLifecycleStateChanged(step);
    }
  }
}

/// The semantics nodes that expose the custom [action].
FinderBase<SemanticsNode> semanticsWithCustomAction(
  CustomSemanticsAction action,
) {
  final id = CustomSemanticsAction.getIdentifier(action);
  return find.semantics.byPredicate(
    (node) =>
        node.getSemanticsData().customSemanticsActionIds?.contains(id) ?? false,
  );
}

/// 'Peek' or 'Split', read from the handle's custom semantics action
/// ('Expand context' or 'Collapse context').
String paneState(WidgetTester tester) {
  bool exposes(CustomSemanticsAction action) =>
      semanticsWithCustomAction(action).evaluate().isNotEmpty;

  final expand = exposes(expandContextAction);
  final collapse = exposes(collapseContextAction);
  if (expand && !collapse) {
    return 'Peek';
  }
  if (collapse && !expand) {
    return 'Split';
  }
  return 'no single handle action (expand: $expand, collapse: $collapse)';
}

/// The global rect of the one widget [finder] matches.
Rect rectOf(WidgetTester tester, Finder finder, String what) {
  expect(finder, findsOneWidget, reason: what);
  return tester.getRect(finder);
}

/// The context pane's own scroll position.
ScrollPosition contextScrollPosition(WidgetTester tester) {
  expect(replyContextPane, findsOneWidget, reason: 'the context pane');
  return tester
      .state<ScrollableState>(
        find
            .descendant(of: replyContextPane, matching: find.byType(Scrollable))
            .first,
      )
      .position;
}

/// A fake library picker over temp PNG files and a preparer for them, for
/// attaching ready images through the reply bar's Add image control. Pass
/// [preparer] to [pumpReplyPanes].
class ReplyPngImages {
  ReplyPngImages() {
    final original = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = picker;
    addTearDown(() => ImagePickerPlatform.instance = original);
    addTearDown(() {
      files.deleteSync(recursive: true);
      conversions.deleteSync(recursive: true);
    });
  }

  final picker = FakePostImagePicker();
  final files = Directory.systemTemp.createTempSync('reply_png_images');
  final conversions = Directory.systemTemp.createTempSync(
    'reply_png_conversions',
  );
  late final preparer = ImagePreparer(
    encoder: RecordingImageEncoder([tinyJpeg4x3]),
    temporaryDirectory: () async => conversions,
  );
  var _written = 0;

  /// Attaches [count] PNGs, which need no conversion, in one pick into an
  /// empty attachment strip.
  Future<void> attach(WidgetTester tester, int count) {
    final paths = [
      for (var i = 0; i < count; i++)
        (File(
          '${files.path}/${_written++}.png',
        )..writeAsBytesSync(tinyPng4x3)).path,
    ];
    return pickReplyImages(
      tester,
      picker,
      paths,
      until: () => find
          .byKey(Key('image-attachment-tile-${count - 1}'))
          .evaluate()
          .isNotEmpty,
    );
  }
}
