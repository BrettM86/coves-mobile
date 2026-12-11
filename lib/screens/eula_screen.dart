import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/eula_provider.dart';
import '../theme/coves_palette.dart';
import '../widgets/icons/back_icon.dart';

class EulaScreen extends StatefulWidget {
  const EulaScreen({this.viewOnly = false, super.key});

  final bool viewOnly;

  @override
  State<EulaScreen> createState() => _EulaScreenState();
}

class _EulaScreenState extends State<EulaScreen> {
  final ScrollController _scrollController = ScrollController();
  bool _hasScrolledToBottom = false;
  bool _hasAgreed = false;
  bool _isAccepting = false;
  late Future<String> _eulaFuture;

  @override
  void initState() {
    super.initState();
    _eulaFuture = rootBundle.loadString('assets/legal/eula.md');
    if (!widget.viewOnly) {
      _scrollController.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_hasScrolledToBottom) {
      return;
    }
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    // Trigger when user is within 40px of the bottom
    if (currentScroll >= maxScroll - 40) {
      setState(() => _hasScrolledToBottom = true);
    }
  }

  Future<void> _handleAccept() async {
    setState(() => _isAccepting = true);
    final eulaProvider = context.read<EulaProvider>();
    await eulaProvider.acceptEula();
    if (!mounted) {
      return;
    }
    if (eulaProvider.error != null) {
      final palette = context.palette;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            eulaProvider.error!,
            style: TextStyle(color: palette.onPrimary),
          ),
          backgroundColor: palette.error,
        ),
      );
    }
    setState(() => _isAccepting = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: widget.viewOnly
          ? AppBar(
              backgroundColor: palette.canvas,
              surfaceTintColor: Colors.transparent,
              title: Text(
                'End User License Agreement',
                style: TextStyle(
                  color: palette.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              leading: IconButton(
                icon: BackIcon(color: palette.textPrimary),
                onPressed: () => Navigator.pop(context),
              ),
            )
          : null,
      body: SafeArea(
        child: Column(
          children: [
            if (!widget.viewOnly) _buildHeader(),
            Expanded(child: _buildAgreementBody()),
            if (!widget.viewOnly) _buildBottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: palette.link.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.gavel_rounded, color: palette.link, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'License Agreement',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Please read the agreement before continuing',
                  style: TextStyle(fontSize: 13, color: palette.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _retryLoadEula() {
    setState(() {
      _eulaFuture = rootBundle.loadString('assets/legal/eula.md');
    });
  }

  Future<void> _handleLinkTap(String? href) async {
    if (href == null) {
      return;
    }
    final uri = Uri.tryParse(href);
    if (uri == null) {
      final palette = context.palette;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Invalid link: $href',
            style: TextStyle(color: palette.onPrimary),
          ),
          backgroundColor: palette.error,
        ),
      );
      return;
    }
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        final palette = context.palette;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not open link: $href',
              style: TextStyle(color: palette.onPrimary),
            ),
            backgroundColor: palette.error,
          ),
        );
      }
    } on Exception catch (_) {
      if (!mounted) {
        return;
      }
      final palette = context.palette;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not open link: $href',
            style: TextStyle(color: palette.onPrimary),
          ),
          backgroundColor: palette.error,
        ),
      );
    }
  }

  Widget _buildAgreementBody() {
    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FutureBuilder<String>(
          future: _eulaFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return Center(
                child: CircularProgressIndicator(
                  color: palette.link,
                  strokeWidth: 2,
                ),
              );
            }

            if (snapshot.hasError) {
              debugPrint('Error loading EULA: ${snapshot.error}');
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Error loading agreement',
                      style: TextStyle(color: palette.error),
                    ),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _retryLoadEula,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text(
                        'Retry',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              );
            }

            final content = snapshot.data ?? '';
            if (content.isEmpty) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Agreement content unavailable',
                      style: TextStyle(color: palette.error),
                    ),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _retryLoadEula,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text(
                        'Retry',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              );
            }
            return Stack(
              children: [
                Markdown(
                  controller: _scrollController,
                  data: content,
                  styleSheet: _buildMarkdownStyle(palette),
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  onTapLink: (text, href, title) => _handleLinkTap(href),
                ),
                // Scroll hint at the bottom when user hasn't scrolled down yet
                if (!widget.viewOnly && !_hasScrolledToBottom)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _buildScrollHint(),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildScrollHint() {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.only(bottom: 10, top: 24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            palette.surface.withValues(alpha: 0),
            palette.surface.withValues(alpha: 0.95),
            palette.surface,
          ],
          stops: const [0.0, 0.5, 1.0],
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.keyboard_double_arrow_down_rounded,
            color: palette.textMuted,
            size: 16,
          ),
          const SizedBox(width: 6),
          Text(
            'Scroll to read full agreement',
            style: TextStyle(
              fontSize: 12,
              color: palette.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    final canAccept = _hasScrolledToBottom && _hasAgreed && !_isAccepting;
    final palette = context.palette;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
          decoration: BoxDecoration(
            color: palette.canvas.withValues(alpha: 0.85),
            border: Border(top: BorderSide(color: palette.border)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Checkbox row
              GestureDetector(
                onTap: _hasScrolledToBottom
                    ? () => setState(() => _hasAgreed = !_hasAgreed)
                    : null,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Row(
                    children: [
                      _buildCheckbox(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'I have read and agree to the End User License '
                          'Agreement',
                          style: TextStyle(
                            fontSize: 13,
                            color: _hasScrolledToBottom
                                ? palette.textPrimary
                                : palette.textMuted,
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Accept button
              SizedBox(
                width: double.infinity,
                height: 48,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: canAccept
                        ? palette.accent
                        : palette.accent.withValues(alpha: 0.2),
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: canAccept ? _handleAccept : null,
                      borderRadius: BorderRadius.circular(10),
                      splashFactory: NoSplash.splashFactory,
                      highlightColor: Colors.transparent,
                      child: Center(
                        child: _isAccepting
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  color: palette.onPrimary,
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(
                                'Accept & Continue',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: canAccept
                                      ? palette.onPrimary
                                      : palette.textMuted,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCheckbox() {
    final enabled = _hasScrolledToBottom;
    final palette = context.palette;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: _hasAgreed ? palette.accent : Colors.transparent,
        border: Border.all(
          color: _hasAgreed
              ? palette.accent
              : enabled
              ? palette.textSecondary
              : palette.textMuted.withValues(alpha: 0.4),
          width: 2,
        ),
      ),
      child: _hasAgreed
          ? Icon(Icons.check_rounded, size: 16, color: palette.onPrimary)
          : null,
    );
  }

  MarkdownStyleSheet _buildMarkdownStyle(CovesPalette palette) {
    return MarkdownStyleSheet(
      h1: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: palette.textPrimary,
        height: 1.3,
      ),
      h2: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: palette.accent,
        height: 1.3,
      ),
      h3: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: palette.textPrimary,
        height: 1.4,
      ),
      p: TextStyle(fontSize: 13, color: palette.textSecondary, height: 1.6),
      a: TextStyle(
        fontSize: 13,
        color: palette.link,
        decoration: TextDecoration.underline,
      ),
      listBullet: TextStyle(fontSize: 13, color: palette.textSecondary),
      strong: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: palette.textPrimary,
      ),
      blockSpacing: 10,
      listIndent: 16,
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.border)),
      ),
    );
  }
}
