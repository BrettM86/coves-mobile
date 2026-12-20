import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/comment.dart';
import '../../models/picked_image.dart';
import '../../models/post.dart';
import '../../models/post_embed_input.dart';
import '../../providers/auth_provider.dart';
import '../../providers/comments_provider.dart';
import '../../providers/image_attachments_controller.dart';
import '../../services/comments_provider_cache.dart';
import '../../services/coves_api_service.dart';
import '../../services/mention_resolver.dart';
import '../../theme/coves_palette.dart';
import '../../utils/image_format.dart';
import '../../utils/image_picker_utils.dart';
import '../../utils/image_preparation.dart';
import '../../utils/rich_text_composer.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/composer/composer_draft.dart';
import '../../widgets/composer/facet_editing_controller.dart';
import '../../widgets/composer/facet_serialization.dart';
import '../../widgets/composer/facet_text_field.dart';
import '../../widgets/composer/formatting_toolbar.dart';
import '../../widgets/composer/image_attachment_strip.dart';
import '../../widgets/composer/preparing_images_tile.dart';
import '../../widgets/icons/lucide_icon_painter.dart';
import '../../widgets/icons/lucide_paths.dart';
import '../../widgets/image_source_picker.dart';
import '../../widgets/separated_selection_area.dart';
import '../../widgets/sign_in_again_dialog.dart';
import '../../widgets/squish_on_press.dart';
import 'reply/ancestor_rows.dart';
import 'reply/comment_context.dart';
import 'reply/draft_strip.dart';
import 'reply/editor_scroll_controller.dart';
import 'reply/post_context.dart';
import 'reply/reply_layout.dart';

/// The padding around the reply text field; its start side also holds the
/// field's quote bars.
const _composerPadding = 16.0;

/// The editor's font size and line height; its least height is 3 lines.
const _editorFontSize = 16.0;
const _editorLineHeight = 1.4;
const _editorStyle = TextStyle(
  fontSize: _editorFontSize,
  height: _editorLineHeight,
);

/// Reply Screen
///
/// Full-screen reply interface:
/// - A header with Cancel, the NSFW switch and the Reply pill
///   (enabled when text or an image is present); no title
/// - The context pane (the post or comment being replied to) in Peek or
///   Split, the handle that switches them, and the editor pane, each
///   scrolling on its own, then the attached images
/// - Read, once the keyboard is dismissed: the parent in full over a draft
///   strip that resumes writing in the earlier Peek or Split
/// - While the editor has focus, a bar on the keyboard: Add image and a
///   divider, the scrolling formatting row, and Hide keyboard
/// - Manual keyboard-inset and safe-area tracking, so the bar follows the
///   keyboard without rebuilding the screen
///
/// The route is named "Reply to {name}" for screen readers, after the author
/// being replied to.
///
/// With [ReplyScreen.editing] it edits that comment instead: the header is
/// titled "Edit comment", the pill says "Save", the bar has no Add image,
/// the field opens on the stored text and formatting, and no reply draft is
/// read, saved or cleared. An edit changes the text only: images
/// cannot be added, and the comment keeps the ones it has.
class ReplyScreen extends StatefulWidget {
  const ReplyScreen({
    this.post,
    this.comment,
    this.community,
    this.editing,
    required this.onSubmit,
    this.commentsProvider,
    this.imagePreparer,
    this.ancestors = const [],
    super.key,
  }) : assert(
         editing != null
             ? post == null && comment == null
             : (post != null) != (comment != null) && commentsProvider != null,
         'Must provide exactly one: post, comment or editing; '
         'replying also requires commentsProvider',
       );

  /// Post being replied to (mutually exclusive with comment)
  final FeedViewPost? post;

  /// Comment being replied to (mutually exclusive with post)
  final ThreadViewComment? comment;

  /// The parent post's community for comment label attribution.
  final CommunityRef? community;

  /// The signed-in author's comment being edited (mutually exclusive with
  /// post and comment)
  final CommentView? editing;

  /// Callback when user submits reply. ReplyScreen does not report its
  /// failures: implementers must show their own error (on a messenger that
  /// can outlive their screen) and rethrow, so the composer restores the
  /// draft. `embed` carries the attached images; always null for an edit.
  /// `isNsfw` is the composer's NSFW switch.
  final Future<void> Function(
    String content,
    List<RichTextFacet> facets,
    ImagesEmbedInput? embed, {
    required bool isNsfw,
  })
  onSubmit;

  /// CommentsProvider for draft save/restore and time updates; optional
  /// when [editing]
  final CommentsProvider? commentsProvider;

  /// Prepares picked images; defaults to [ImagePreparer.platform].
  final ImagePreparer? imagePreparer;

  /// The comments above [comment], root first, excluding it.
  final List<ThreadViewComment> ancestors;

  @override
  State<ReplyScreen> createState() => _ReplyScreenState();
}

class _ReplyScreenState extends State<ReplyScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final FacetEditingController _textController;
  final FocusNode _focusNode = FocusNode();
  Animation<double>? _entrance;
  bool _resumeAfterDismissal = false;

  /// The context region, cleared when the draft's text changes
  GlobalKey<SeparatedSelectionAreaState> _contextSelectionKey = GlobalKey();

  /// The draft text as of the last controller notification, so a caret-only
  /// change leaves the context selection alone
  late String _lastText;

  /// The editor pane's scroll
  final _editorScrollController = ReplyEditorScrollController();

  /// The context pane's Peek and Split
  late final ReplyPaneController _panes = ReplyPaneController(vsync: this);

  /// The parent's revealed spoilers, kept across Peek, Split and Read
  final Set<String> _revealedParentSpoilers = {};

  /// The earlier comments' expansion, kept across Peek, Split and Read
  late EarlierComments _earlier = EarlierComments(widget.ancestors)
    ..addListener(_clearContextSelection);

  /// Whether the parent post's sensitive content is revealed, kept across
  /// Peek, Split and Read
  final ValueNotifier<bool> _parentPostRevealed = ValueNotifier(false);

  /// Whether a caret reveal is scheduled for the end of this frame
  bool _caretRevealScheduled = false;
  bool _hasText = false;

  /// The NSFW switch: off for a reply, the stored `nsfw` self-label for an
  /// edit
  bool _isNsfw = false;
  bool _isSubmitting = false;
  bool _authInvalidated = false;
  FlutterView? _cachedView;

  /// The keyboard's height in logical pixels: the bar's bottom margin
  final ValueNotifier<double> _keyboardInset = ValueNotifier(0);

  /// The bottom safe area the keyboard does not cover, in logical pixels
  final ValueNotifier<double> _safeAreaBottom = ValueNotifier(0);
  CommentsProviderCache? _commentsCache;
  AuthProvider? _authProvider;

  /// The attached images; owned by this screen, or by a send it started
  /// until that send ends.
  late final ImageAttachmentsController _images;

  /// Images picked and still being prepared; Send and Add wait for them.
  int _preparingImageCount = 0;

  /// Whether this close has already handed the text and images to the draft.
  bool _draftSaved = false;

  /// Whether a send is running; it holds the images until it ends, even
  /// after the screen closes.
  bool _sendInFlight = false;

  /// Whether the route has popped; the State stays mounted while it animates
  /// out, so a send ending then treats the screen as closed.
  bool _closing = false;

  /// The account the attachments' uploads belong to.
  String? _uploadsDid;

  // Shared app-wide API client (owned by main.dart), read on first use while
  // mounted
  late final CovesApiService _apiService = context.read<CovesApiService>();

  late final ImagePreparer _imagePreparer =
      widget.imagePreparer ?? ImagePreparer.platform();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _textController = _restoredController();
    final editing = widget.editing;
    _isNsfw = editing != null
        ? parseSelfLabels(editing.record?.labels).contains('nsfw')
        : _draftStore
                  ?.getDraft(parentUri: widget.comment?.comment.uri)
                  ?.isNsfw ??
              false;
    _hasText = _textController.text.trim().isNotEmpty;
    _lastText = _textController.text;
    _textController.addListener(_onTextChanged);
    _parentPostRevealed.addListener(_clearContextSelection);
    _panes
      ..addListener(_clearContextSelection)
      ..expansion.addListener(_scheduleCaretReveal);
    _images = ImageAttachmentsController(
      upload: (bytes, contentType, {onSendProgress}) => _apiService.uploadImage(
        bytes,
        contentType,
        onSendProgress: onSendProgress,
      ),
    )..addListener(_onImagesChanged);
    // The screen owns the draft's images from here on
    _images.restore(
      _draftStore?.takeDraftAttachments(
            parentUri: widget.comment?.comment.uri,
          ) ??
          const [],
    );

    // Pin the provider in the cache (acquire/release contract from
    // CommentsProviderCache): without a pin, LRU eviction could dispose
    // widget.commentsProvider while the context pane still listens to its
    // time — e.g. if the owning detail route is removed under this
    // reply route.
    _acquireProviderPin();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _setupAuthListener();
        _entrance = ModalRoute.of(context)?.animation;
        if (_entrance?.isCompleted ?? true) {
          _onEntrance(AnimationStatus.completed);
        } else {
          _entrance!.addStatusListener(_onEntrance);
        }
      }
    });
  }

  void _onEntrance(AnimationStatus status) {
    if (status != AnimationStatus.completed) {
      return;
    }
    _entrance?.removeStatusListener(_onEntrance);
    _entrance = null;
    if (!_panes.reading &&
        !_closing &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _focusNode.requestFocus();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Cache the view reference so we can safely use it in didChangeMetrics
    // even when the widget is being deactivated
    _cachedView = View.of(context);
    _updateInsets();
  }

  /// Reads the keyboard inset and the uncovered safe area from the view.
  void _updateInsets() {
    final view = _cachedView;
    if (!mounted || view == null) {
      return;
    }
    final devicePixelRatio = view.devicePixelRatio;
    final keyboardInset = view.viewInsets.bottom / devicePixelRatio;
    final viewPaddingBottom = view.viewPadding.bottom / devicePixelRatio;
    // A second tap can reverse the IME animation before it reaches zero.
    // The next dismissal then belongs to the newly focused editor.
    if (_focusNode.hasFocus && keyboardInset > _keyboardInset.value) {
      _resumeAfterDismissal = false;
    }
    // Without a native hide signal the growing viewport can clamp the
    // draft's scroll offset before the last frame puts us in Read.
    if (_focusNode.hasFocus && keyboardInset < _keyboardInset.value) {
      _editorScrollController.rememberOffset(
        _focusNode,
        _textController.selection,
      );
    }
    _keyboardInset.value = keyboardInset;
    _safeAreaBottom.value = math.max(0, viewPaddingBottom - keyboardInset);
    if (_resumeAfterDismissal && keyboardInset == 0) {
      // Let the field process this same dismissal before restoring focus.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_resumeAfterDismissal) {
          return;
        }
        _resumeAfterDismissal = false;
        if (!_closing && (ModalRoute.isCurrentOf(context) ?? true)) {
          _focusNode.requestFocus();
        }
      });
    }
  }

  void _acquireProviderPin() {
    final commentsProvider = widget.commentsProvider;
    if (commentsProvider == null) {
      return;
    }
    try {
      _commentsCache = context.read<CommentsProviderCache>()
        ..acquireProvider(
          postUri: commentsProvider.postUri,
          postCid: commentsProvider.postCid,
        );
    } on ProviderNotFoundException {
      // Expected in tests - the cache may not be available
    }
  }

  void _setupAuthListener() {
    try {
      // Keep a reference so dispose() can remove the listener without an
      // ancestor lookup (context.read is unsafe on a deactivated element)
      _authProvider = context.read<AuthProvider>()..addListener(_onAuthChanged);
      _uploadsDid = _authProvider!.did;
    } on ProviderNotFoundException {
      // Expected in tests - AuthProvider may not be available
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('ERROR: Failed to setup auth listener: $e');
      }
    }
  }

  void _onAuthChanged() {
    if (!mounted || _authInvalidated) {
      return;
    }

    // The blobs belong to the account that uploaded them
    final did = _authProvider?.did;
    if (did != _uploadsDid) {
      _uploadsDid = did;
      _images.forgetUploads();
      // The earlier rows and reveal decisions belong to the old viewer.
      _contextSelectionKey = GlobalKey();
      _parentPostRevealed.value = false;
      _revealedParentSpoilers.clear();
      _earlier.dispose();
      setState(() {
        _earlier = EarlierComments(const [])
          ..addListener(_clearContextSelection);
      });
    }

    try {
      final authProvider = context.read<AuthProvider>();
      if (!authProvider.isAuthenticated) {
        _authInvalidated = true;
        _closeComposer();
      }
    } on ProviderNotFoundException {
      // Expected in tests - AuthProvider may not be available
    } on Exception catch (e) {
      if (kDebugMode) {
        debugPrint('ERROR: Failed to check auth state: $e');
      }
    }
  }

  /// Where reply drafts are kept: `widget.commentsProvider` directly — this
  /// screen is pushed on the root navigator, so
  /// `context.read<CommentsProvider>()` would look above the route and find
  /// nothing (the provider lives in the detail screen). Null when editing:
  /// an edit never touches the reply drafts.
  CommentsProvider? get _draftStore =>
      widget.editing == null ? widget.commentsProvider : null;

  /// A controller holding the edited comment's stored text and formatting,
  /// or this reply context's draft as it was saved (untrimmed), or an empty
  /// one when there is none
  FacetEditingController _restoredController() {
    final editing = widget.editing;
    if (editing != null) {
      return FacetEditingController.fromRecord(
        editing.content,
        editing.contentFacets ?? const [],
      );
    }
    final draft = _draftStore?.getDraft(parentUri: widget.comment?.comment.uri);
    if (draft == null) {
      return FacetEditingController();
    }
    return FacetEditingController.withRanges(
      draft.text,
      inlineRanges: draft.inlineRanges,
      blockRanges: draft.blockRanges,
      featureRanges: draft.featureRanges,
    );
  }

  void _clearContextSelection() =>
      _contextSelectionKey.currentState?.clearSelection();

  /// Keeps the caret in view while the handle resizes the editor, which
  /// EditableText only does for inset changes.
  void _scheduleCaretReveal() {
    _editorScrollController.cancelRestore();
    if (_caretRevealScheduled) {
      return;
    }
    _caretRevealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _caretRevealScheduled = false;
      final selection = _textController.selection;
      if (!mounted || !selection.isValid) {
        return;
      }
      _focusNode.context
          ?.findAncestorStateOfType<EditableTextState>()
          ?.bringIntoView(selection.extent);
    });
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    // Follow the platform animation directly. A second easing curve leaves
    // a gap between the collapsing draft and the keyboard.
    _updateInsets();
  }

  /// Enters Read after a confirmed keyboard dismissal; never while editing.
  /// A closing or covered screen needs no check: the pop or the covering
  /// route takes the focus first, so the field reports no dismissal.
  void _enterRead() {
    // The user may also tap the editor while the old keyboard is closing.
    // Its final inset change still belongs to the previous dismissal.
    if (!mounted || widget.editing != null || _resumeAfterDismissal) {
      return;
    }
    setState(_panes.enterRead);
  }

  /// Leaves Read for the earlier Peek or Split and focuses the editor at
  /// its caret.
  void _resumeWriting() {
    if (_panes.reading) {
      _editorScrollController.rememberOffset(
        _focusNode,
        _textController.selection,
      );
      setState(_panes.leaveRead);
      // Hide enters Read immediately. Let the old IME finish closing before
      // refocusing, or its last inset change dismisses the new session.
      if ((_cachedView?.viewInsets.bottom ?? 0) > 0) {
        _resumeAfterDismissal = true;
        return;
      }
    }
    _focusNode.requestFocus();
  }

  void _hideKeyboard() {
    _resumeAfterDismissal = false;
    _focusNode.unfocus();
    _enterRead();
  }

  @override
  void dispose() {
    _authProvider?.removeListener(_onAuthChanged);
    // Release the cache pin so the provider becomes evictable again.
    final pinned = widget.commentsProvider;
    if (pinned != null) {
      _commentsCache?.releaseProvider(pinned.postUri);
    }
    WidgetsBinding.instance.removeObserver(this);
    _textController.dispose();
    _entrance?.removeStatusListener(_onEntrance);
    _focusNode.dispose();
    _editorScrollController.dispose();
    _panes.dispose();
    _earlier.dispose();
    _parentPostRevealed.dispose();
    _keyboardInset.dispose();
    _safeAreaBottom.dispose();
    // A send in flight still holds the images; it disposes the controller
    // when it ends
    if (!_sendInFlight) {
      _images.dispose();
    }
    super.dispose();
  }

  void _onImagesChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  bool get _canSend =>
      (_hasText || _images.attachments.isNotEmpty) &&
      !_isSubmitting &&
      _preparingImageCount == 0;

  void _onTextChanged() {
    _editorScrollController.cancelRestore();
    final text = _textController.text;
    if (text != _lastText) {
      _lastText = text;
      _clearContextSelection();
    }
    final hasText = _textController.text.trim().isNotEmpty;
    if (hasText != _hasText) {
      setState(() {
        _hasText = hasText;
      });
    }
  }

  Future<void> _handleSubmit() async {
    if (_isSubmitting || _authInvalidated || _preparingImageCount > 0) {
      return;
    }

    // What is sent, and restored if the send fails: later edits and
    // formatting changes made while the send is in flight do not reach it
    final snapshot = _currentDraft();
    final SerializedFormatting serialized;
    try {
      serialized = serializeFormatting(
        snapshot.text,
        inlineRanges: snapshot.inlineRanges,
        blockRanges: snapshot.blockRanges,
        featureRanges: snapshot.featureRanges,
      );
    } on FacetLimitExceededException {
      ScaffoldMessenger.of(context).showSnackBar(
        appSnackBar(
          'Too much formatting to send. Remove some and try again.',
          kind: SnackBarKind.error,
        ),
      );
      return;
    }
    final composed = composeFormattedRichText(
      serialized.content,
      formattingFacets: serialized.facets,
      excludedRanges: serialized.codeRanges,
    );
    if (composed.content.isEmpty && _images.attachments.isEmpty) {
      return;
    }
    final parentUri = widget.comment?.comment.uri;
    // Read before any await, so uploads can still reach it after system back,
    // and only when there is a handle to look up
    final mentionResolver = composed.mentions.isEmpty
        ? null
        : ApiMentionResolver(_apiService);
    // The account that started the send; null when there is no AuthProvider
    final authProvider = _authProvider;
    final submittingDid = authProvider?.did;
    bool accountChanged() =>
        _authInvalidated || authProvider?.did != submittingDid;
    // Captured before any await so a failed mention lookup is still reported,
    // on the screen below, after system back has closed this one
    final messenger = ScaffoldMessenger.of(context);

    // Claimed and shown in one synchronous step, so a second tap is ignored
    // and no await separates the claim from the draft handling below
    _clearContextSelection();
    setState(() => _isSubmitting = true);
    _sendInFlight = true;
    unawaited(HapticFeedback.lightImpact());

    // The text leaves the draft slot for the duration of the send, so a
    // composer reopened mid-send starts empty instead of inviting a duplicate
    // post; a failed send puts it back
    _draftStore?.clearDraft(parentUri: parentUri);

    var succeeded = false;
    try {
      final ComposedRichText resolved;
      try {
        resolved = mentionResolver == null
            ? composed
            : await resolveMentions(composed, mentionResolver);
      } on Exception catch (e) {
        // The parent screens report onSubmit failures themselves, but not
        // lookup failures, so this is shown even when the screen is gone
        if (messenger.mounted) {
          messenger.showSnackBar(
            appSnackBar('Failed to submit: $e', kind: SnackBarKind.error),
          );
        }
        return;
      }
      // Upload the images that have no blob yet; a failed tile shows its
      // error and Retry, and nothing is sent
      var uploadsFailed = false;
      // Mention resolution can outlive the account that picked the images.
      if (!accountChanged()) {
        try {
          await _images.uploadMissing();
        } on ImageUploadFailedException {
          uploadsFailed = true;
        }
      }
      // The session would now write as another account; the draft is kept,
      // but not the blobs uploaded under the old one. Shown on the captured
      // messenger, so it is seen after the screen has closed too.
      if (accountChanged()) {
        _images.forgetUploads();
        if (messenger.mounted) {
          messenger.showSnackBar(
            appSnackBar(
              'Your account changed while sending, so nothing was sent',
              kind: SnackBarKind.error,
            ),
          );
        }
        return;
      }
      if (uploadsFailed) {
        // A closed screen shows no failed tile, so the failure is reported
        // on the screen below; an open one in Read shows it again, and
        // focuses the editor only when no route covers the screen
        if (mounted && !_closing && _panes.reading) {
          if (ModalRoute.isCurrentOf(context) ?? false) {
            _resumeWriting();
          } else {
            setState(_panes.leaveRead);
          }
        }
        if ((!mounted || _closing) && messenger.mounted) {
          messenger.showSnackBar(_uploadFailureSnackBar());
        } else if (authProvider != null && _images.needsSignInAgain) {
          // Not awaited: the send ends now, so Send stays enabled behind it
          unawaited(showSignInAgainDialog(context, authProvider: authProvider));
        }
        return;
      }
      final images = _images.embedImages;
      await widget.onSubmit(
        resolved.content,
        resolved.facets ?? const [],
        images.isEmpty ? null : ImagesEmbedInput(images: images),
        isNsfw: snapshot.isNsfw,
      );
      succeeded = true;
      if (mounted) {
        _closeComposer();
      }
    } on Exception {
      // The parent screens report onSubmit failures and rethrow them; the
      // draft is restored below
    } finally {
      if (!succeeded) {
        // A newer draft saved while this send was in flight wins. If a
        // composer reopened during the send is still open when this send
        // fails and is closed afterwards, its draft overwrites this one. The
        // images stay with this screen while it is open; a screen closed
        // during the send, or still animating out, passes them, blobs kept,
        // to the draft.
        final draftStore = _draftStore;
        if (draftStore != null && !draftStore.hasDraft(parentUri: parentUri)) {
          draftStore.saveDraft(
            snapshot,
            parentUri: parentUri,
            attachments: mounted && !_closing ? const [] : _images.handOff(),
          );
        }
        if (mounted) {
          _clearContextSelection();
          setState(() {
            _isSubmitting = false;
          });
        }
      }
      _sendInFlight = false;
      if (!mounted) {
        // The screen closed during the send. Disposing deletes the files of
        // a sent reply, and of a failed one that lost to a newer draft; a
        // screen still animating out disposes them in dispose().
        _images.dispose();
      }
    }
  }

  /// Says the reply was not sent, with the first failed tile's error.
  SnackBar _uploadFailureSnackBar() {
    final reason = _images.attachments
        .map((attachment) => attachment.error)
        .nonNulls
        .firstOrNull;
    return appSnackBar(
      reason == null
          ? 'Your reply was not sent.'
          : 'Your reply was not sent. $reason',
      kind: SnackBarKind.error,
    );
  }

  /// Asks for a source, then attaches the images picked from it.
  ///
  /// Does nothing while a send or another preparation is running, and drops
  /// images picked once a send has started or the screen has closed; a
  /// prepared file of a dropped pick is deleted.
  Future<void> _addImages() async {
    if (_isSubmitting || _preparingImageCount > 0 || _images.remaining < 1) {
      return;
    }
    final source = await ImageSourcePicker.show(context);
    if (source == null || !mounted || _isSubmitting) {
      return;
    }

    final ({List<PickedImage> images, int unreadableCount}) picked;
    try {
      picked = await ImagePickerUtils.pickPostImages(
        source,
        remaining: _images.remaining,
      );
    } on PlatformException {
      _showError(
        source == ImageSource.camera
            ? "Couldn't open the camera"
            : "Couldn't open your photos",
      );
      return;
    }
    if (!mounted || _isSubmitting) {
      return;
    }

    final notices = <String>{
      if (picked.unreadableCount > 0) unreadablePostImageMessage,
    };
    setState(() => _preparingImageCount = picked.images.length);
    final List<PickedImage>? prepared;
    try {
      prepared = await _imagePreparer.prepareAll(
        picked.images,
        isDropped: () => !mounted || _isSubmitting,
        onRefused: notices.add,
      );
    } finally {
      if (mounted) {
        setState(() => _preparingImageCount = 0);
      }
    }
    if (prepared == null) {
      return;
    }
    final addNotice = _images.add(prepared);
    if (addNotice != null) {
      notices.add(addNotice);
    }
    if (notices.isNotEmpty) {
      _showError(notices.join(' '));
    }
  }

  void _showError(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(appSnackBar(message, kind: SnackBarKind.error));
  }

  void _closeComposer() {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive || _closing) {
      return;
    }
    _closing = true;
    // Save draft before closing, except while a send is in flight:
    // _handleSubmit owns the draft slot then
    if (!_isSubmitting) {
      _saveDraft();
    }
    if (route.isCurrent) {
      Navigator.of(context).pop();
    } else {
      // A viewer can cover this route while a send or sign-out completes.
      Navigator.of(context).removeRoute(route);
    }
  }

  /// Hands the text, formatting and images to the draft (none when
  /// editing). Once per close: Cancel pops, and the pop must not save again
  /// with the images already handed over.
  void _saveDraft() {
    if (_draftSaved) {
      return;
    }
    _draftSaved = true;
    _draftStore?.saveDraft(
      _currentDraft(),
      parentUri: widget.comment?.comment.uri,
      attachments: _images.handOff(),
    );
  }

  /// The field's text, untrimmed, with all of its ranges, and the NSFW
  /// switch
  ComposerDraft _currentDraft() => ComposerDraft(
    text: _textController.text,
    inlineRanges: _textController.inlineRanges,
    blockRanges: _textController.blockRanges,
    featureRanges: _textController.featureRanges,
    isNsfw: _isNsfw,
  );

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final palette = context.palette;
    final sides = MediaQuery.viewPaddingOf(context).copyWith(top: 0, bottom: 0);
    final size = MediaQuery.sizeOf(context);
    final width = size.width - sides.horizontal;
    // Use the window, not the animated keyboard inset: inset frames must
    // not rebuild the panes. In short landscape keep one row of actions.
    final compactHeader = size.height < 400 && size.width > size.height;
    final verticalPadding = compactHeader ? 0.0 : _composerPadding;
    final editing = widget.editing != null;
    final stackTitle =
        editing && !compactHeader && width < 100 + textScaler.scale(280);
    final titleHeight = textScaler.scale(16) * 1.4 + 8;
    const editTitle = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        'Edit comment',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    );
    final editorStyle = _editorStyle.copyWith(color: palette.textPrimary);
    final screen =
        // System back / predictive back saves the draft just like the app-bar
        // Cancel button. Not while a send is in flight: _handleSubmit owns the
        // draft slot then and restores the text itself on failure. Never save
        // in dispose() instead: after a successful submit the controller still
        // holds the sent text.
        PopScope(
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) {
              return;
            }
            _closing = true;
            if (!_isSubmitting) {
              _saveDraft();
            }
          },
          child: Scaffold(
            backgroundColor: palette.canvas,
            resizeToAvoidBottomInset: false,
            appBar: AppBar(
              backgroundColor: palette.canvas,
              surfaceTintColor: Colors.transparent,
              foregroundColor: palette.textPrimary,
              elevation: 0,
              toolbarHeight: compactHeader
                  ? kMinInteractiveDimension
                  : math.max(52, textScaler.scale(16) + 24),
              automaticallyImplyLeading: false,
              leading: TextButton(
                onPressed: _closeComposer,
                style: TextButton.styleFrom(
                  overlayColor: Colors.transparent,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _isSubmitting ? 'Close' : 'Cancel',
                    style: TextStyle(color: palette.textPrimary, fontSize: 16),
                  ),
                ),
              ),
              leadingWidth: math.min(width * .3, 24 + textScaler.scale(56)),
              titleSpacing: 0,
              title: editing && !stackTitle ? editTitle : null,
              bottom: stackTitle
                  ? PreferredSize(
                      preferredSize: Size.fromHeight(titleHeight),
                      child: SizedBox(
                        height: titleHeight,
                        child: Semantics(
                          header: true,
                          namesRoute: true,
                          child: editTitle,
                        ),
                      ),
                    )
                  : null,
              actions: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width * .35),
                  child: _buildNsfwToggle(),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width * .33),
                  child: _buildPill(),
                ),
              ],
            ),
            body: Padding(
              padding: sides,
              child: ReplyPaneLayout(
                controller: _panes,
                contextPane: widget.editing == null
                    ? _buildContextPane()
                    : null,
                editorPane: _buildEditorPane(editorStyle, verticalPadding),
                attachments: _buildAttachments(),
                editorMinimumHeight:
                    (3 * textScaler.scale(_editorFontSize) * _editorLineHeight)
                        .ceilToDouble() +
                    2 * verticalPadding,
                contextMinimumHeight: CommentContext.authorRowHeight(
                  textScaler,
                ),
                draftStrip: DraftStrip(
                  key: const ValueKey('replyDraftStrip'),
                  controller: _textController,
                  imageCount: _images.attachments.length,
                  uploadFailed: _images.attachments.any(
                    (image) => image.error != null,
                  ),
                  bodyStyle: editorStyle,
                  onTap: _resumeWriting,
                ),
              ),
            ),
            // The bar is the bottom bar so snackbars float above it
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The keyboard inset outlives the bar: content ends at the
                // keyboard even after the editor unfocuses before the
                // keyboard has gone. The margin itself is unpainted, so the
                // keyboard animating away reveals the screen background.
                ValueListenableBuilder<double>(
                  valueListenable: _keyboardInset,
                  builder: (context, inset, child) => Padding(
                    padding: EdgeInsets.only(bottom: inset),
                    child: child,
                  ),
                  child: ListenableBuilder(
                    listenable: _focusNode,
                    builder: (context, _) =>
                        _focusNode.hasFocus && !_isSubmitting
                        ? _buildBar(sides)
                        : const SizedBox.shrink(),
                  ),
                ),
                // The safe area under the bar takes the bar's color only
                // while the bar shows
                ListenableBuilder(
                  listenable: Listenable.merge([_safeAreaBottom, _focusNode]),
                  builder: (context, _) => Container(
                    height: _safeAreaBottom.value,
                    decoration: BoxDecoration(
                      color: _focusNode.hasFocus && !_isSubmitting
                          ? palette.surface
                          : palette.canvas,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
    return widget.editing == null
        ? Semantics(
            namesRoute: true,
            scopesRoute: true,
            explicitChildNodes: true,
            label: _routeLabel(),
            child: screen,
          )
        : screen;
  }

  /// "Reply to" the author being replied to: their display name, else
  /// `@handle`; just "Reply" for a comment sent without its author.
  String _routeLabel() {
    final author = widget.comment?.comment.author ?? widget.post?.post.author;
    if (author == null) {
      return 'Reply';
    }
    final displayName = author.displayName?.trim();
    return displayName != null && displayName.isNotEmpty
        ? 'Reply to $displayName'
        : 'Reply to @${author.handle}';
  }

  Widget _buildNsfwToggle() {
    final palette = context.palette;
    final change = _isSubmitting
        ? null
        : (bool value) => setState(() => _isNsfw = value);
    return MergeSemantics(
      key: const ValueKey('replyNsfwToggle'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: change == null ? null : () => change(!_isNsfw),
              child: SizedBox(
                height: 48,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'NSFW',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _isNsfw ? palette.accent : palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Transform.scale(
            scale: .8,
            transformHitTests: false,
            child: Switch.adaptive(
              value: _isNsfw,
              activeTrackColor: palette.accent,
              onChanged: change,
            ),
          ),
        ],
      ),
    );
  }

  /// The header pill: Reply (Save when editing), a spinner while sending.
  Widget _buildPill() {
    final palette = context.palette;
    final isEditing = widget.editing != null;
    final canSend = isEditing ? _hasText && !_isSubmitting : _canSend;
    final onTap = canSend ? _handleSubmit : null;
    return Semantics(
      button: true,
      // The label alone: the pill's visible text would merge into it
      excludeSemantics: true,
      label: _isSubmitting
          ? (isEditing ? 'Saving comment' : 'Sending comment')
          : (isEditing ? 'Save comment' : 'Send comment'),
      liveRegion: _isSubmitting,
      // excludeSemantics drops the GestureDetector's tap, so restate it
      enabled: canSend,
      onTap: onTap,
      child: SquishOnPress.subtle(
        enabled: canSend,
        child: GestureDetector(
          // The whole header height around the pill takes the tap
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              widthFactor: 1,
              child: Container(
                key: const ValueKey('replyPill'),
                constraints: const BoxConstraints(minHeight: 32),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: canSend || _isSubmitting
                      ? palette.primary
                      : palette.recessed,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: _isSubmitting
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              palette.onPrimary,
                            ),
                          ),
                        )
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            isEditing ? 'Save' : 'Reply',
                            style: TextStyle(
                              color: canSend
                                  ? palette.onPrimary
                                  : palette.textSecondary,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The bar on the keyboard, shown while the editor has focus: Add image
  /// and a divider (not when editing), the formatting row, Hide keyboard.
  Widget _buildBar(EdgeInsets sides) {
    final palette = context.palette;
    final isEditing = widget.editing != null;
    final hideKeyboard = Semantics(
      button: true,
      label: 'Hide keyboard',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _hideKeyboard,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: LucideGlyph(
            LucidePaths.chevronDown,
            color: palette.textSecondary,
          ),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Divider - simple straight line like posts and comments
        Container(height: 1, color: palette.border),
        Container(
          color: palette.surface,
          padding: sides + const EdgeInsets.only(left: 4, right: 8),
          child: FormattingToolbar(
            controller: _textController,
            editorScrollController: _editorScrollController,
            columnScrollController: _panes.columnScroll,
            leading: [
              if (!isEditing) ...[
                Semantics(
                  button: true,
                  label: 'Add image',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _addImages,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Icon(
                        Icons.image_outlined,
                        size: 24,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  key: const ValueKey('replyBarImageDivider'),
                  height: 24,
                  child: VerticalDivider(
                    width: 16,
                    thickness: 1,
                    color: palette.border,
                  ),
                ),
              ],
            ],
            trailing: [hideKeyboard],
          ),
        ),
      ],
    );
  }

  /// Inserts [area]'s selected text, as it is at the tap, into the editor
  /// as a quote, clears the context selection and focuses the editor (from
  /// Read, in the earlier Peek or Split), without scrolling the context in
  /// Peek or Split. Does nothing when nothing was inserted.
  void _quoteInReply(SeparatedSelectionAreaState area) {
    if (_isSubmitting || !_textController.insertQuote(area.quotableText)) {
      return;
    }
    _clearContextSelection();
    if (!_focusNode.hasFocus) {
      _resumeWriting();
    }
    _scheduleCaretReveal();
  }

  /// The context pane: the comment or post being replied to, in its own
  /// scroll. The selection area lets the user long-press to copy or quote
  /// it; the scope keeps authors, timestamps and embeds out of it. It never
  /// takes focus, so selecting leaves the editor and keyboard up.
  Widget _buildContextPane() {
    final comment = widget.comment;
    final post = widget.post;
    return ReplyPane.context(
      // The selection area sits inside the scroll: a Scrollable between it
      // and the text would copy the parts without their separating newlines
      child: SingleChildScrollView(
        controller: _panes.contextScroll,
        child: SeparatedSelectionArea(
          key: _contextSelectionKey,
          focusable: false,
          menuListenable: _textController,
          extraMenuItemsBuilder: (context, area) => [
            ContextMenuButtonItem(
              label: 'Quote in reply',
              onPressed:
                  !_isSubmitting &&
                      _textController.canInsertQuote(area.quotableText)
                  ? () => _quoteInReply(area)
                  : null,
            ),
          ],
          child: ContentOnlySelectionScope(
            child: comment != null
                ? CommentContext(
                    comment: comment.comment,
                    community: widget.community,
                    controller: _panes,
                    earlier: _earlier,
                    revealedSpoilers: _revealedParentSpoilers,
                    currentTime: widget.commentsProvider!.currentTimeNotifier,
                    onAuthorTap: _clearContextSelection,
                  )
                : PostContext(
                    post: post!,
                    controller: _panes,
                    revealed: _parentPostRevealed,
                    revealedSpoilers: _revealedParentSpoilers,
                    currentTime: widget.commentsProvider!.currentTimeNotifier,
                    onAuthorTap: _clearContextSelection,
                  ),
          ),
        ),
      ),
    );
  }

  /// The editor pane: the text field filling it, in its own scroll.
  Widget _buildEditorPane(TextStyle editorStyle, double verticalPadding) {
    return ReplyPane.editor(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: _composerPadding,
          vertical: verticalPadding,
        ),
        child: KeyedSubtree(
          key: const ValueKey('replyEditorViewport'),
          child: FacetTextField(
            controller: _textController,
            readOnly: _isSubmitting,
            focusNode: _focusNode,
            scrollController: _editorScrollController,
            expands: true,
            // The quote bars sit in the screen padding
            outerStartMargin: _composerPadding,
            autocorrect: false,
            textCapitalization: TextCapitalization.sentences,
            style: editorStyle,
            onKeyboardDismissed: widget.editing == null ? _enterRead : null,
            decoration: InputDecoration(
              hintText: 'Say something...',
              hintStyle: TextStyle(
                color: context.palette.textSecondary,
                fontSize: _editorFontSize,
              ),
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
      ),
    );
  }

  /// The attached images and the preparing tile, under the editor; null
  /// when there are none (always when editing).
  Widget? _buildAttachments() {
    if (widget.editing != null ||
        (_images.attachments.isEmpty && _preparingImageCount == 0)) {
      return null;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ImageAttachmentStrip(
            controller: _images,
            onAdd: _addImages,
            enabled: !_isSubmitting,
          ),
          if (_preparingImageCount > 0)
            PreparingImagesTile(count: _preparingImageCount),
        ],
      ),
    );
  }
}
