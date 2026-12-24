import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../constants/app_spacing.dart';
import '../../constants/embed_types.dart';
import '../../models/community.dart';
import '../../models/image_attachment.dart';
import '../../models/picked_image.dart';
import '../../models/post.dart';
import '../../models/post_embed_input.dart';
import '../../models/user_profile.dart';
import '../../providers/auth_provider.dart';
import '../../providers/image_attachments_controller.dart';
import '../../services/api_exceptions.dart';
import '../../services/coves_api_service.dart';
import '../../services/mention_resolver.dart';
import '../../services/own_profile_refresher.dart';
import '../../services/profile_cache.dart';
import '../../theme/coves_palette.dart';
import '../../utils/error_messages.dart';
import '../../utils/image_format.dart';
import '../../utils/image_picker_utils.dart';
import '../../utils/image_preparation.dart';
import '../../utils/rich_text_composer.dart';
import '../../utils/url_policy.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/app_menu_item.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/composer/facet_editing_controller.dart';
import '../../widgets/composer/facet_serialization.dart';
import '../../widgets/composer/facet_text_field.dart';
import '../../widgets/composer/formatting_toolbar.dart';
import '../../widgets/composer/image_attachment_strip.dart';
import '../../widgets/composer/nsfw_toggle.dart';
import '../../widgets/composer/preparing_images_tile.dart';
import '../../widgets/icons/lucide_icon_painter.dart';
import '../../widgets/icons/lucide_paths.dart';
import '../../widgets/image_source_picker.dart';
import '../../widgets/sign_in_again_dialog.dart';
import '../../widgets/squish_on_press.dart';
import '../compose/community_picker_screen.dart';
import 'post_detail_screen.dart';

/// Language options for posts
const Map<String, String> languages = {
  'en': 'English',
  'es': 'Spanish',
  'pt': 'Portuguese',
  'de': 'German',
  'fr': 'French',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh': 'Chinese',
};

/// Content limits from backend lexicon (social.coves.community.post)
/// Using grapheme limits as they are the user-facing character counts
const int kTitleMaxLength = 300;
const int kContentMaxLength = 10000;

/// Replacement completes the composer route before the reader leaves detail.
typedef CommunityPostResult = ({
  String communityDid,
  Future<void> detailClosed,
});

/// Create Post Screen
///
/// Full-screen interface for creating a new post in a community.
///
/// Features:
/// - Community selector (required)
/// - Optional title, URL, and body fields, and up to 8 images
/// - Language dropdown and NSFW toggle
/// - Form validation (at least one of title/body/URL/images required)
/// - Loading states and error handling
/// - Keyboard handling with scroll support
class CreatePostScreen extends StatefulWidget {
  const CreatePostScreen({this.onNavigateToFeed, this.imagePreparer, super.key})
    : initialCommunity = null;

  const CreatePostScreen._forCommunity(CommunityView community)
    : initialCommunity = community,
      onNavigateToFeed = null,
      imagePreparer = null;

  /// A separate draft that returns the published community and detail lifetime.
  static Route<CommunityPostResult> routeForCommunity(
    CommunityView community,
  ) => MaterialPageRoute<CommunityPostResult>(
    builder: (_) => CreatePostScreen._forCommunity(community),
  );

  /// Callback to navigate to feed tab (used when in tab navigation)
  final VoidCallback? onNavigateToFeed;

  /// Preselects the community when composing from its feed.
  final CommunityView? initialCommunity;

  /// Prepares picked images; defaults to [ImagePreparer.platform].
  final ImagePreparer? imagePreparer;

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen>
    with WidgetsBindingObserver {
  // Text controllers
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();
  final FacetEditingController _bodyController = FacetEditingController();

  // Scroll and focus
  final ScrollController _scrollController = ScrollController();
  final FocusNode _titleFocusNode = FocusNode();
  final FocusNode _urlFocusNode = FocusNode();
  final FocusNode _bodyFocusNode = FocusNode();
  double _lastKeyboardHeight = 0;

  // Form state
  CommunityView? _selectedCommunity;
  String _language = 'en';
  bool _isNsfw = false;
  bool _isSubmitting = false;
  bool get _isCommunityRoute => widget.initialCommunity != null;

  /// Picked images still being prepared; Add and Post wait for them.
  int _preparingImageCount = 0;

  /// The attached images; they upload when the post is submitted.
  late final ImageAttachmentsController _images;

  /// The signed-in account, watched so that uploads made under one account
  /// are never posted, or continued, under another.
  late final AuthProvider _authProvider;

  /// The account the attachments' uploads belong to.
  String? _uploadsDid;

  /// Shared app-wide API client (owned by main.dart). Looked up on first
  /// use, which is always while mounted (a submit or a tile's Retry), and
  /// kept so uploads queued behind an await never read an unmounted context.
  late final CovesApiService _apiService = context.read<CovesApiService>();

  /// The longest a submit waits for the author's own profile before opening
  /// the post without an avatar.
  static const _ownProfileWait = Duration(seconds: 2);

  /// Converts and re-encodes picked images before they are attached.
  late final ImagePreparer _imagePreparer =
      widget.imagePreparer ?? ImagePreparer.platform();

  // Computed state
  bool get _isFormValid {
    return _selectedCommunity != null && _hasUnsavedInput;
  }

  /// Whether Post can be tapped: not while submitting, and not while picked
  /// images are still being prepared, which a submit would leave behind.
  bool get _canSubmit =>
      _isFormValid && !_isSubmitting && _preparingImageCount == 0;

  /// True when any text field holds user input or an image is attached (a
  /// draft worth protecting).
  ///
  /// Deliberately considers trimmed text only: community, NSFW, and language
  /// selections are cheap to redo and alone are not worth blocking back for.
  bool get _hasUnsavedInput {
    return _titleController.text.trim().isNotEmpty ||
        _bodyController.text.trim().isNotEmpty ||
        _urlController.text.trim().isNotEmpty ||
        _images.attachments.isNotEmpty;
  }

  @override
  void initState() {
    super.initState();
    _selectedCommunity = widget.initialCommunity;
    WidgetsBinding.instance.addObserver(this);
    _images = ImageAttachmentsController(
      upload: (bytes, contentType, {onSendProgress}) => _apiService.uploadImage(
        bytes,
        contentType,
        onSendProgress: onSendProgress,
      ),
    )..addListener(_onTextChanged);
    _authProvider = context.read<AuthProvider>()
      ..addListener(_onAccountChanged);
    _uploadsDid = _authProvider.did;
    // Listen to text changes to update button state
    _titleController.addListener(_onTextChanged);
    _urlController.addListener(_onTextChanged);
    _bodyController.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authProvider.removeListener(_onAccountChanged);
    _titleController.dispose();
    _urlController.dispose();
    _bodyController.dispose();
    _scrollController.dispose();
    _titleFocusNode.dispose();
    _urlFocusNode.dispose();
    _bodyFocusNode.dispose();
    _images.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) {
      return;
    }

    final keyboardHeight = View.of(context).viewInsets.bottom;

    // Detect keyboard closing and unfocus all text fields
    // Use a debounce to avoid false positives during keyboard animations
    if (_lastKeyboardHeight > 0 && keyboardHeight == 0) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (!mounted) {
          return;
        }
        final currentHeight = View.of(context).viewInsets.bottom;
        // Only unfocus if keyboard is still closed after delay
        if (currentHeight == 0) {
          FocusManager.instance.primaryFocus?.unfocus();
        }
      });
    }

    _lastKeyboardHeight = keyboardHeight;
  }

  void _onTextChanged() {
    // Force rebuild to update Post button state
    setState(() {});
  }

  /// Discards the uploads of the previous account when the account changes.
  void _onAccountChanged() {
    if (_authProvider.did == _uploadsDid) {
      return;
    }
    _uploadsDid = _authProvider.did;
    _images.forgetUploads();
  }

  void _showAccountChanged() {
    _showError('Your account changed while posting, so nothing was posted');
  }

  Future<void> _selectCommunity() async {
    if (_isCommunityRoute && _isSubmitting) {
      return;
    }
    final result = await Navigator.push<CommunityView>(
      context,
      MaterialPageRoute(builder: (context) => const CommunityPickerScreen()),
    );

    if (result != null && mounted) {
      setState(() {
        _selectedCommunity = result;
      });
    }
  }

  /// Asks for a source, then attaches the images picked from it.
  ///
  /// Does nothing while a submit is running, and drops images picked once a
  /// submit has started, since the submit has already taken its uploads.
  /// Each image is prepared (converted or re-encoded) first, with a
  /// preparing indicator shown and Add and Post disabled meanwhile; a
  /// prepared file of a dropped pick is deleted.
  Future<void> _addImages() async {
    if (_isSubmitting || _preparingImageCount > 0) {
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
      // A dropped pick, or one cut short by an unexpected error, has its
      // prepared files deleted.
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

  Future<void> _handleSubmit() async {
    if (!_canSubmit) {
      return;
    }

    // The body as it was at submit, with its formatting: edits and
    // formatting changes made while the post is in flight do not reach it
    final SerializedFormatting serializedBody;
    try {
      serializedBody = serializeFormatting(
        _bodyController.text,
        inlineRanges: _bodyController.inlineRanges,
        blockRanges: _bodyController.blockRanges,
        featureRanges: _bodyController.featureRanges,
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
    final composedBody = composeFormattedRichText(
      serializedBody.content,
      formattingFacets: serializedBody.facets,
      excludedRanges: serializedBody.codeRanges,
    );

    if (_isCommunityRoute) {
      FocusScope.of(context).unfocus();
    }
    setState(() {
      _isSubmitting = true;
    });

    try {
      final authProvider = context.read<AuthProvider>();
      final apiService = _apiService;
      // The post is built from the form as it was at submit; edits made while
      // mentions resolve, and a switch of account, must not leak into it
      final submittingDid = authProvider.did;
      final submittingHandle = authProvider.handle;
      final community = _selectedCommunity!;
      final title = _titleController.text.trim().isNotEmpty
          ? _titleController.text.trim()
          : null;
      final language = _language;
      final isNsfw = _isNsfw;

      // Build the link embed if a URL is provided
      ExternalEmbedInput? external;
      final url = _urlController.text.trim();
      if (url.isNotEmpty) {
        // Validate URL
        if (!isAllowedWebUrl(url)) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              appSnackBar(
                'Please enter a valid URL (http or https)',
                kind: SnackBarKind.error,
              ),
            );
          }
          setState(() {
            _isSubmitting = false;
          });
          return;
        }

        external = ExternalEmbedInput(uri: url, title: title);
      }

      // The optimistic post shows the author's avatar; an uncached profile is
      // fetched alongside the upload and the create, and a failed fetch
      // leaves the post without one
      final profileCache = context.read<ProfileCache>();
      final ownProfileFetch =
          submittingDid == null || profileCache.get(submittingDid) != null
          ? null
          : refreshOwnProfile(
              apiService: apiService,
              cache: profileCache,
              did: submittingDid,
            ).catchError(_reportUnexpectedProfileError);

      // Upload the images that have no blob yet; a failed tile shows its
      // error and Retry, and no record is sent
      var uploadsFailed = false;
      try {
        await _images.uploadMissing();
      } on ImageUploadFailedException {
        uploadsFailed = true;
      }
      // The blobs belong to the account that uploaded them
      if (authProvider.did != submittingDid) {
        _images.forgetUploads();
        _showAccountChanged();
        return;
      }
      if (uploadsFailed) {
        // Not awaited: the submit ends now, so Post stays enabled behind it
        if (_images.needsSignInAgain && mounted) {
          unawaited(showSignInAgainDialog(context, authProvider: authProvider));
        }
        return;
      }
      // Taken together, so the optimistic images match the embed
      final attachments = _images.attachments;
      final embed = buildPostEmbed(
        images: _images.embedImages,
        external: external,
      );

      // Build labels if NSFW is enabled
      SelfLabels? labels;
      if (isNsfw) {
        labels = const SelfLabels(values: [SelfLabel(val: 'nsfw')]);
      }

      final body = await resolveMentions(
        composedBody,
        ApiMentionResolver(apiService),
      );

      // The session would now write as another account; keep the form, but
      // not the blobs uploaded under the old one
      if (authProvider.did != submittingDid) {
        _images.forgetUploads();
        _showAccountChanged();
        return;
      }

      // Create post
      final response = await apiService.createPost(
        community: community.did,
        title: title,
        content: body.content.isNotEmpty ? body.content : null,
        facets: body.facets,
        embed: embed,
        langs: [language],
        labels: labels,
      );

      // Waited on only briefly, so a slow profile never holds up the post
      if (mounted) {
        await ownProfileFetch?.timeout(_ownProfileWait, onTimeout: () {});
      }
      final authorProfile = submittingDid == null
          ? null
          : profileCache.get(submittingDid);

      if (mounted) {
        // A deep link or dialog can cover the composer during the request.
        // Retire only our own route and leave its attachments for dispose.
        if (_isCommunityRoute) {
          final route = ModalRoute.of(context)!;
          if (!route.isCurrent) {
            if (route.isActive) {
              Navigator.of(context).removeRoute(route, (
                communityDid: community.did,
                detailClosed: Future<void>.value(),
              ));
            }
            return;
          }
        }
        // Build optimistic post for immediate display
        final optimisticPost = _buildOptimisticPost(
          response: response,
          authorDid: submittingDid,
          authorHandle: submittingHandle,
          authorProfile: authorProfile,
          community: community,
          title: title,
          external: external,
          attachments: attachments,
          content: body.content,
          facets: body.facets,
          isNsfw: isNsfw,
        );

        // Reset form first; the optimistic post takes the image files
        final ownedImageFiles = _resetForm();

        // Navigate to post detail with optimistic data
        final detail = MaterialPageRoute<void>(
          builder: (context) => PostDetailScreen(
            post: optimisticPost,
            isOptimistic: true,
            ownedImageFiles: ownedImageFiles,
            sessionStamp: null,
          ),
        );
        if (_isCommunityRoute) {
          await Navigator.pushReplacement<void, CommunityPostResult>(
            context,
            detail,
            result: (communityDid: community.did, detailClosed: detail.popped),
          );
        } else {
          await Navigator.push(context, detail);
        }
      }
    } on Exception catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          appSnackBar(ErrorMessage.createPost(e), kind: SnackBarKind.error),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  /// Clears the form and hands the attachments off; returns the files the
  /// app owns among them, for the optimistic post to delete.
  List<File> _resetForm() {
    setState(() {
      _titleController.clear();
      _urlController.clear();
      _bodyController.clear();
      _selectedCommunity = null;
      _language = 'en';
      _isNsfw = false;
    });
    // The optimistic post still draws from these files, so they are only
    // detached here, never deleted
    return [
      for (final attachment in _images.handOff())
        if (attachment.ownsFile) attachment.file,
    ];
  }

  /// An own-profile fetch failure only costs the optimistic post its avatar;
  /// typed [ApiException]s (offline, server, parse) are expected and dropped,
  /// anything else reaches crash reporting
  void _reportUnexpectedProfileError(Object error, StackTrace stackTrace) {
    if (error is ApiException) {
      return;
    }
    unawaited(Sentry.captureException(error, stackTrace: stackTrace));
  }

  /// Build optimistic post for immediate display after creation, from the
  /// values that were sent
  FeedViewPost _buildOptimisticPost({
    required CreatePostResponse response,
    required String? authorDid,
    required String? authorHandle,
    required UserProfile? authorProfile,
    required CommunityView community,
    required String? title,
    required ExternalEmbedInput? external,
    required List<ImageAttachment> attachments,
    required String content,
    required List<RichTextFacet>? facets,
    required bool isNsfw,
  }) {
    // Extract rkey from AT-URI (at://did/collection/rkey)
    final uriParts = response.uri.split('/');
    final rkey = uriParts.isNotEmpty ? uriParts.last : '';

    final externalEmbed = external == null
        ? null
        : ExternalEmbed(uri: external.uri, title: external.title);
    final externalData = external == null
        ? null
        : {
            r'$type': EmbedTypes.external,
            'external': {'uri': external.uri, 'title': ?external.title},
          };
    // The blobs are not served until the record is indexed, so the images
    // are drawn from the local files the user picked
    final images = [
      for (final attachment in attachments)
        EmbedImage.local(
          attachment.file,
          alt: attachment.trimmedAlt,
          aspectRatio: attachment.aspectRatio,
          isGif: attachment.mimeType == ImageFormat.gif.mimeType,
        ),
    ];

    final PostEmbed? postEmbed;
    if (images.isEmpty) {
      postEmbed = externalEmbed == null
          ? null
          : ExternalPostEmbed(
              type: EmbedTypes.external,
              external: externalEmbed,
              data: externalData!,
            );
    } else if (externalEmbed == null) {
      postEmbed = ImagesPostEmbed(
        type: EmbedTypes.imagesView,
        images: images,
        data: const {r'$type': EmbedTypes.imagesView},
      );
    } else {
      postEmbed = ImagesWithAttachmentPostEmbed(
        type: EmbedTypes.imagesWithAttachmentView,
        images: images,
        attachment: ExternalAttachment(externalEmbed),
        data: {
          r'$type': EmbedTypes.imagesWithAttachmentView,
          'attachment': externalData,
        },
      );
    }

    final now = DateTime.now();

    return FeedViewPost(
      post: PostView(
        uri: response.uri,
        cid: response.cid,
        rkey: rkey,
        author: AuthorView(
          did: authorDid ?? '',
          handle: authorHandle ?? 'unknown',
          displayName: authorProfile?.displayName,
          avatar: authorProfile?.avatar,
        ),
        community: CommunityRef(
          did: community.did,
          name: community.name,
          origin: community.origin,
          handle: community.handle,
          avatar: community.avatar,
        ),
        createdAt: now,
        indexedAt: now,
        record: PostRecord(
          content: content,
          title: title,
          facets: facets,
          // Mirror the self-label sent to the API so the author's own post
          // arrives at the detail screen concealed, not exposed until refetch.
          labels: isNsfw ? const ['nsfw'] : const [],
        ),
        stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
        embed: postEmbed,
        viewer: ViewerState(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final userHandle = authProvider.handle ?? 'Unknown';
    final palette = context.palette;

    final scaffold = Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        surfaceTintColor: Colors.transparent,
        foregroundColor: palette.textPrimary,
        title: const Text('Create Post'),
        elevation: 0,
        automaticallyImplyLeading: false,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Close',
          onPressed: _isCommunityRoute && _isSubmitting
              ? null
              : widget.onNavigateToFeed ?? () => Navigator.maybePop(context),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SquishOnPress.subtle(
              enabled: _canSubmit,
              child: TextButton(
                onPressed: _canSubmit ? _handleSubmit : null,
                style: TextButton.styleFrom(
                  backgroundColor: _canSubmit
                      ? palette.accent
                      : palette.textSecondary.withValues(alpha: 0.3),
                  foregroundColor: palette.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                child: _isSubmitting
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            palette.textPrimary,
                          ),
                        ),
                      )
                    : const Text('Post'),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: AppSpacing.screenPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Community selector
                    _buildCommunitySelector(),

                    const SizedBox(height: 16),

                    // User info row
                    _buildUserInfo(userHandle),

                    const SizedBox(height: AppSpacing.sectionGap),

                    // Title field
                    _buildTextField(
                      controller: _titleController,
                      focusNode: _titleFocusNode,
                      hintText: 'Title',
                      maxLines: 1,
                      maxLength: kTitleMaxLength,
                    ),

                    const SizedBox(height: 16),

                    // URL field
                    _buildTextField(
                      controller: _urlController,
                      focusNode: _urlFocusNode,
                      hintText: 'URL',
                      maxLines: 1,
                      keyboardType: TextInputType.url,
                      // URLs must never be auto-capitalized ("Https://..." breaks
                      // backend unfurling and external link handling)
                      textCapitalization: TextCapitalization.none,
                    ),

                    const SizedBox(height: 16),

                    // Body field (multiline, formatted from the toolbar)
                    _buildBodyField(),

                    const SizedBox(height: 16),

                    ImageAttachmentStrip(
                      controller: _images,
                      onAdd: _addImages,
                      enabled: !_isSubmitting,
                    ),

                    if (_preparingImageCount > 0)
                      PreparingImagesTile(count: _preparingImageCount),

                    _buildAddImageButton(),

                    const SizedBox(height: AppSpacing.sectionGap),

                    // Language dropdown and NSFW toggle
                    Row(
                      children: [
                        // Language dropdown
                        Expanded(child: _buildLanguageMenu()),

                        const SizedBox(width: 16),

                        // NSFW toggle
                        Expanded(
                          child: NsfwToggle(
                            value: _isNsfw,
                            onChanged: (value) =>
                                setState(() => _isNsfw = value),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: AppSpacing.sectionGap),
                  ],
                ),
              ),
            ),
            // Docked at the keyboard top while the body is focused
            ListenableBuilder(
              listenable: _bodyFocusNode,
              builder: (context, _) => _bodyFocusNode.hasFocus
                  ? ColoredBox(
                      color: palette.surface,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: FormattingToolbar(
                          controller: _bodyController,
                          editorScrollController: _scrollController,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
    // The shell keeps its draft alive in an IndexedStack and owns back on
    // every tab. Only a separate route loses work when it closes.
    if (!_isCommunityRoute) {
      return scaffold;
    }
    return PopScope<CommunityPostResult>(
      canPop: !_isSubmitting && !_hasUnsavedInput,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _isSubmitting || !mounted) {
          return;
        }
        final discard = await AppConfirmDialog.show(
          context: context,
          title: 'Discard post?',
          message: 'You’ll lose your unsaved changes.',
          confirmLabel: 'Discard',
          destructive: true,
        );
        if (discard == true &&
            context.mounted &&
            ModalRoute.isCurrentOf(context) == true) {
          Navigator.pop(context);
        }
      },
      child: ExcludeFocus(
        excluding: _isSubmitting,
        child: AbsorbPointer(absorbing: _isSubmitting, child: scaffold),
      ),
    );
  }

  Widget _buildBodyField() {
    final palette = context.palette;
    return FacetTextField(
      controller: _bodyController,
      focusNode: _bodyFocusNode,
      minLines: 8,
      maxLength: kContentMaxLength,
      autocorrect: false,
      textCapitalization: TextCapitalization.sentences,
      style: TextStyle(color: palette.textPrimary, fontSize: 16),
      decoration: _inputDecoration('What are your thoughts?'),
    );
  }

  Widget _buildCommunitySelector() {
    final palette = context.palette;
    return SquishOnPress.subtle(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _selectCommunity,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border.all(color: palette.border),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.workspaces_outlined,
                  color: palette.textSecondary,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _selectedCommunity?.displayName ??
                        _selectedCommunity?.name ??
                        'Select a community',
                    style: TextStyle(
                      color: _selectedCommunity != null
                          ? palette.textPrimary
                          : palette.textSecondary,
                      fontSize: 16,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  color: palette.textSecondary,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAddImageButton() {
    final palette = context.palette;
    final onTap =
        _images.remaining > 0 && !_isSubmitting && _preparingImageCount == 0
        ? _addImages
        : null;

    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        key: const Key('create-post-add-image'),
        button: true,
        enabled: onTap != null,
        label: 'Add image…',
        excludeSemantics: true,
        onTap: onTap,
        child: SquishOnPress.subtle(
          enabled: onTap != null,
          child: TextButton.icon(
            onPressed: onTap,
            style: TextButton.styleFrom(
              foregroundColor: palette.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            ),
            icon: LucideGlyph(
              LucidePaths.imagePlus,
              size: 20,
              color: onTap != null ? palette.textSecondary : palette.textMuted,
            ),
            label: const Text('Add image', style: TextStyle(fontSize: 16)),
          ),
        ),
      ),
    );
  }

  Widget _buildUserInfo(String handle) {
    final palette = context.palette;
    return Row(
      children: [
        Icon(Icons.person, color: palette.textSecondary, size: 16),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            '@$handle',
            style: TextStyle(color: palette.textSecondary, fontSize: 14),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hintText,
    FocusNode? focusNode,
    int? maxLines,
    int? minLines,
    int? maxLength,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    TextCapitalization textCapitalization = TextCapitalization.sentences,
  }) {
    final palette = context.palette;
    // For multiline fields, use newline action and multiline keyboard
    final isMultiline = minLines != null && minLines > 1;
    final effectiveKeyboardType =
        keyboardType ??
        (isMultiline ? TextInputType.multiline : TextInputType.text);
    final effectiveTextInputAction =
        textInputAction ??
        (isMultiline ? TextInputAction.newline : TextInputAction.next);

    return TextField(
      controller: controller,
      focusNode: focusNode,
      maxLines: maxLines,
      minLines: minLines,
      maxLength: maxLength,
      keyboardType: effectiveKeyboardType,
      textInputAction: effectiveTextInputAction,
      textCapitalization: textCapitalization,
      style: TextStyle(color: palette.textPrimary, fontSize: 16),
      decoration: _inputDecoration(hintText),
    );
  }

  InputDecoration _inputDecoration(String hintText) {
    final palette = context.palette;
    return InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(color: palette.textMuted),
      filled: true,
      fillColor: palette.recessed,
      counterStyle: TextStyle(color: palette.textSecondary),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: palette.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: palette.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: palette.accent, width: 2),
      ),
      contentPadding: const EdgeInsets.all(16),
    );
  }

  Widget _buildLanguageMenu() {
    final palette = context.palette;
    return MenuAnchor(
      menuChildren: [
        for (final entry in languages.entries)
          AppMenuItem(
            label: entry.value,
            selected: _language == entry.key,
            onPressed: () => setState(() => _language = entry.key),
          ),
      ],
      builder: (context, controller, _) => OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: palette.surface,
          foregroundColor: palette.textPrimary,
          side: BorderSide(color: palette.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: const Size(0, 48),
        ),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        child: Row(
          children: [
            Expanded(
              child: Text(
                languages[_language]!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
            ),
            Icon(Icons.arrow_drop_down, color: palette.textSecondary),
          ],
        ),
      ),
    );
  }
}
