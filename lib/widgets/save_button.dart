import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/comment.dart';
import '../models/post.dart';
import '../providers/auth_provider.dart';
import '../providers/saves_provider.dart';
import '../providers/sign_in_progress_tracker.dart';
import '../theme/coves_palette.dart';
import 'app_snack_bar.dart';
import 'app_touch_target.dart';
import 'sign_in_dialog.dart';

// Capture the initiating session before an optimistic removal disposes the
// card. A queued snackbar must never start sign-in for another session.
VoidCallback savesSignInAction(
  BuildContext context,
  SavesProvider saves, {
  Future<void> Function()? reload,
}) {
  final auth = context.read<AuthProvider>();
  final sessionId = auth.session?.sessionId;
  final messenger = ScaffoldMessenger.of(context);
  final tracker = context.read<SignInProgressTracker?>();
  return () async {
    if (!saves.needsSignIn ||
        auth.session?.sessionId != sessionId ||
        tracker == null ||
        tracker.isInProgress) {
      return;
    }
    final result = await tracker.track(auth.reauthenticate());
    if (result == ReauthenticationResult.success) {
      // Read only. The person decides whether to repeat the original action.
      await (reload ?? saves.refresh)();
    } else if (result != ReauthenticationResult.cancelled &&
        messenger.mounted) {
      messenger.showSnackBar(
        appSnackBar(
          result == ReauthenticationResult.differentAccount
              ? 'Sign in again with the same account.'
              : 'Could not sign in. Please try again.',
          kind: SnackBarKind.error,
        ),
      );
    }
  };
}

class SaveButton extends StatefulWidget {
  SaveButton.post(PostView post, {this.afterShare = false, super.key})
    : subject = post.uri,
      saved = post.viewer?.saved,
      saveVersion = post.viewer?.saveVersion,
      saveSession = post.viewer?.saveSession,
      post = post,
      comment = null;

  SaveButton.comment(CommentView comment, {required this.post, super.key})
    : subject = comment.uri,
      afterShare = post != null,
      saved = comment.viewer?.saved,
      saveVersion = comment.viewer?.saveVersion,
      saveSession = comment.viewer?.saveSession,
      comment = comment;

  const SaveButton.unavailable(this.subject, {super.key})
    : afterShare = false,
      saved = null,
      saveVersion = null,
      saveSession = null,
      post = null,
      comment = null;

  final String subject;
  final bool afterShare;
  final bool? saved;
  final String? saveVersion;
  final Object? saveSession;
  final PostView? post;
  final CommentView? comment;

  @override
  State<SaveButton> createState() => _SaveButtonState();
}

const _pulseDuration = Duration(milliseconds: 460);

Color _savedColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? context.palette.community
    : context.palette.accent;

class _SaveButtonState extends State<SaveButton>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    value: 1,
    duration: _pulseDuration,
  );

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final saves = context.watch<SavesProvider?>();
    if (saves == null) {
      return const SizedBox.shrink();
    }
    return _saveAction(
      context,
      saves,
      widget.subject,
      pulse: _pulse,
      afterShare: widget.afterShare,
      saved: widget.saved,
      saveVersion: widget.saveVersion,
      saveSession: widget.saveSession,
      post: widget.post,
      comment: widget.comment,
    );
  }
}

class CommentSaveIndicator extends StatelessWidget {
  const CommentSaveIndicator(this.comment, {super.key});

  final CommentView comment;

  @override
  Widget build(BuildContext context) {
    final viewer = comment.viewer;
    final state = context.watch<SavesProvider?>()?.stateFor(
      comment.uri,
      saved: viewer?.saved,
      saveVersion: viewer?.saveVersion,
      saveSession: viewer?.saveSession,
    );
    final saved = state?.saved == true;
    // Scrolling back to a saved comment must not replay the burst.
    return Padding(
      padding: EdgeInsets.only(right: saved ? 6 : 0),
      child: AnimatedSwitcher(
        key: ValueKey('bookmark:${comment.uri}'),
        duration: _pulseDuration,
        reverseDuration: Duration.zero,
        transitionBuilder: _bookmarkTransition,
        child: saved
            ? Icon(
                Icons.bookmark,
                size: 16,
                color: _savedColor(context),
                semanticLabel: 'Saved',
              )
            : null,
      ),
    );
  }
}

// Use the card's context, not the menu overlay that closes on selection.
Widget commentSaveMenuItem(
  BuildContext context,
  CommentView comment,
  PostView? parentPost,
) => _saveAction(
  context,
  context.read<SavesProvider>(),
  comment.uri,
  saved: comment.viewer?.saved,
  saveVersion: comment.viewer?.saveVersion,
  saveSession: comment.viewer?.saveSession,
  post: parentPost,
  comment: comment,
  pulse: null,
);

Widget _saveAction(
  BuildContext context,
  SavesProvider saves,
  String subject, {
  required bool? saved,
  required String? saveVersion,
  required Object? saveSession,
  PostView? post,
  CommentView? comment,
  required AnimationController? pulse,
  bool afterShare = false,
}) {
  final state = saves.stateFor(
    subject,
    saved: saved,
    saveVersion: saveVersion,
    saveSession: saveSession,
  );
  final selected = state.saved == true;
  if (!selected &&
      !state.checking &&
      subject.contains('/social.coves.community.post/')) {
    return const SizedBox.shrink();
  }
  final check =
      state.checking || (selected && (state.saveVersion?.isEmpty ?? true));
  final label = check && !state.busy
      ? 'Checking save…'
      : selected
      ? 'Unsave'
      : 'Save';
  final icon = Icon(
    state.checking
        ? Icons.sync
        : selected
        ? Icons.bookmark
        : Icons.bookmark_border,
    size: 21,
    color: selected ? _savedColor(context) : context.palette.textSecondary,
  );

  Future<void> act() async {
    if (!context.read<AuthProvider>().isAuthenticated) {
      final confirmed = await SignInDialog.show(
        context,
        message: 'Sign in to save this item privately.',
      );
      if (confirmed == true && context.mounted) {
        context
            .push(
              '/login',
              extra: {
                'savePost': comment?.post.uri ?? subject,
                'saveComment': comment?.uri,
              },
            )
            .ignore();
      }
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final signIn = savesSignInAction(context, saves);
    if (state.checking) {
      await saves.refresh();
    } else {
      if (!check) {
        HapticFeedback.lightImpact().ignore();
        if (!selected && !MediaQuery.disableAnimationsOf(context)) {
          pulse?.forward(from: 0);
        }
      }
      final confirmed = await saves.toggle(
        subject,
        saved: state.saved,
        saveVersion: state.saveVersion,
        post: post,
        comment: comment,
      );
      if (confirmed) {
        if (!selected && messenger.mounted) {
          messenger.showSnackBar(
            appSnackBar('Saved', kind: SnackBarKind.success),
          );
        }
        return;
      }
    }
    final message = saves.message;
    if (messenger.mounted && message != null) {
      messenger.showSnackBar(
        appSnackBar(
          message,
          kind: SnackBarKind.info,
          action: saves.needsSignIn
              ? SnackBarAction(label: 'Sign in again', onPressed: signIn)
              : null,
        ),
      );
    }
  }

  final onPressed = state.busy ? null : act;
  if (pulse == null) {
    return MenuItemButton(
      onPressed: onPressed,
      leadingIcon: icon,
      child: Text(label),
    );
  }
  return Semantics(
    toggled: state.saved,
    value: selected ? 'Saved' : null,
    label: label,
    button: true,
    enabled: onPressed != null,
    onTap: onPressed,
    excludeSemantics: true,
    child: IconButton(
      onPressed: onPressed,
      tooltip: label,
      padding: afterShare ? EdgeInsets.zero : null,
      constraints: afterShare ? AppTouchTarget.constraints : null,
      alignment: afterShare ? Alignment.centerLeft : Alignment.center,
      icon: selected ? _bookmarkTransition(icon, pulse) : icon,
    ),
  );
}

Widget _bookmarkTransition(Widget icon, Animation<double> pulse) =>
    AnimatedBuilder(
      animation: pulse,
      child: icon,
      builder: (context, child) {
        final t = pulse.value;
        if (t == 1 || MediaQuery.disableAnimationsOf(context)) {
          return child!;
        }
        // Compress toward the top edge, rebound, then settle inside the ring.
        final stretch = t < .24
            ? 1 - .42 * Curves.easeIn.transform(t / .24)
            : .58 + .42 * Curves.easeOutBack.transform((t - .24) / .76);
        return CustomPaint(
          painter: _BookmarkBurst(t, _savedColor(context)),
          child: Transform.scale(
            alignment: Alignment.topCenter,
            scaleX: 1 + (1 - stretch) * .25,
            scaleY: stretch,
            child: child,
          ),
        );
      },
    );

class _BookmarkBurst extends CustomPainter {
  const _BookmarkBurst(this.progress, this.color);

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress < .24) {
      return;
    }
    final t = (progress - .24) / .76;
    final center = size.center(Offset.zero);
    final radius = size.width * (.23 + .53 * Curves.easeOut.transform(t));
    final paint = Paint()
      ..color = color.withValues(alpha: 1 - t * t)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4 * (1 - t);
    canvas.drawCircle(center, radius, paint);
    paint.style = PaintingStyle.fill;
    for (var i = 0; i < 7; i++) {
      final angle = 2 * math.pi * i / 7 - .3;
      final offset = Offset.fromDirection(
        angle,
        radius + (i.isEven ? 4 : 2) * t,
      );
      canvas.drawCircle(center + offset, 1.35 * math.sin(math.pi * t), paint);
    }
  }

  @override
  bool shouldRepaint(_BookmarkBurst old) =>
      old.progress != progress || old.color != color;
}
