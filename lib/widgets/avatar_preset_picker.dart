import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../constants/app_motion.dart';
import '../constants/default_avatars.dart';
import '../theme/coves_palette.dart';
import '../utils/default_avatar.dart';
import 'app_sheet.dart';
import 'squish_on_press.dart';

/// Result returned when the user confirms a preset avatar in
/// [AvatarPresetPicker].
class AvatarPresetResult {
  const AvatarPresetResult({
    required this.bytes,
    required this.slug,
    required this.tint,
  });

  final Uint8List bytes;
  final String slug;
  final Color tint;
}

const List<String> _tintNames = <String>[
  'Peach',
  'Sage',
  'Sky',
  'Lavender',
  'Sand',
  'Seafoam',
  'Rose',
  'Mist',
];

String _formatSlug(String slug) {
  final spaced = slug.replaceAll('-', ' ');
  if (spaced.isEmpty) {
    return spaced;
  }
  return spaced[0].toUpperCase() + spaced.substring(1);
}

/// Modal picker for choosing one of Coves's illustrated default avatars and a
/// background tint, matching the web client's `AvatarPresetPicker`.
class AvatarPresetPicker extends StatefulWidget {
  const AvatarPresetPicker({
    required this.initialSlug,
    required this.initialTint,
    this.loadImageBytes,
    super.key,
  });

  final String initialSlug;
  final Color initialTint;

  /// Optional test seam for loading the preset illustration bytes.
  final Future<Uint8List> Function(String slug)? loadImageBytes;

  static Future<AvatarPresetResult?> show(
    BuildContext context, {
    required String initialSlug,
    required Color initialTint,
    Future<Uint8List> Function(String slug)? loadImageBytes,
  }) {
    return AppSheet.show<AvatarPresetResult>(
      context: context,
      builder: (context) => AvatarPresetPicker(
        initialSlug: initialSlug,
        initialTint: initialTint,
        loadImageBytes: loadImageBytes,
      ),
    );
  }

  @override
  State<AvatarPresetPicker> createState() => _AvatarPresetPickerState();
}

class _AvatarPresetPickerState extends State<AvatarPresetPicker> {
  late String _slug;
  late Color _tint;
  bool _working = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _slug = widget.initialSlug;
    _tint = widget.initialTint;
  }

  Future<void> _apply() async {
    if (_working) {
      return;
    }
    setState(() {
      _working = true;
      _failed = false;
    });
    try {
      final rawBytes = widget.loadImageBytes != null
          ? await widget.loadImageBytes!(_slug)
          : await (await DefaultCacheManager().getSingleFile(
              DefaultAvatar.urlForSlug(_slug),
            )).readAsBytes();
      final pngBytes = await _compositeAvatar(rawBytes, _tint);
      if (!mounted) {
        return;
      }
      Navigator.of(context)
          .pop(AvatarPresetResult(bytes: pngBytes, slug: _slug, tint: _tint));
    } on Object catch (error) {
      if (kDebugMode) {
        debugPrint('Preset avatar could not be prepared: $error');
      }
      if (mounted) {
        setState(() {
          _working = false;
          _failed = true;
        });
      }
    }
  }

  Future<Uint8List> _compositeAvatar(Uint8List imageBytes, Color tint) async {
    const dimension = 512;
    final codec = await ui.instantiateImageCodec(
      imageBytes,
      targetWidth: dimension,
      targetHeight: dimension,
    );
    final ui.Image image;
    try {
      image = (await codec.getNextFrame()).image;
    } on Object {
      codec.dispose();
      rethrow;
    }
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final size = Size(dimension.toDouble(), dimension.toDouble());
      canvas.drawRect(Offset.zero & size, Paint()..color = tint);
      paintImage(
        canvas: canvas,
        rect: Offset.zero & size,
        image: image,
        fit: BoxFit.cover,
      );
      final picture = recorder.endRecording();
      final ui.Image rendered;
      try {
        rendered = await picture.toImage(dimension, dimension);
      } on Object {
        picture.dispose();
        rethrow;
      }
      try {
        final byteData = await rendered.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (byteData == null) {
          throw StateError('Avatar encoding failed');
        }
        return byteData.buffer.asUint8List();
      } finally {
        rendered.dispose();
        picture.dispose();
      }
    } finally {
      image.dispose();
      codec.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: AppSheet(
        title: 'Choose an avatar',
        scrollableBody: true,
        child: Column(
          key: const Key('avatar-preset-picker'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Let the preview scroll with the grid when larger text wraps.
            Flexible(
              child: CustomScrollView(
                shrinkWrap: true,
                slivers: [
                  SliverToBoxAdapter(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.recessed,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          _presetCircle(slug: _slug, tint: _tint, size: 76),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _formatSlug(_slug),
                                  style: TextStyle(
                                    color: palette.textPrimary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Background color',
                                  style: TextStyle(
                                    color: palette.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (
                                      var i = 0;
                                      i < defaultAvatarTints.length;
                                      i++
                                    )
                                      _tintSwatch(
                                        color: defaultAvatarTints[i],
                                        name: i < _tintNames.length
                                            ? _tintNames[i]
                                            : 'Color ${i + 1}',
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 14)),
                  SliverGrid.builder(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                        ),
                    itemCount: defaultAvatarSlugs.length,
                    itemBuilder: (context, index) {
                      final slug = defaultAvatarSlugs[index];
                      final selected = slug == _slug;
                      return Semantics(
                        button: true,
                        selected: selected,
                        label: _formatSlug(slug),
                        child: SquishOnPress.subtle(
                          enabled: !_working,
                          child: InkWell(
                            key: Key('avatar-preset-$slug'),
                            customBorder: const CircleBorder(),
                            onTap: _working
                                ? null
                                : () => setState(() => _slug = slug),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                AnimatedContainer(
                                  duration: AppMotion.duration(
                                    context,
                                    AppMotion.selection,
                                  ),
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: selected
                                        ? Border.all(
                                            color: palette.accent,
                                            width: 2,
                                          )
                                        : null,
                                  ),
                                  child: _presetCircle(
                                    slug: slug,
                                    tint: _tint,
                                    size: 56,
                                  ),
                                ),
                                if (selected)
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: Container(
                                      width: 18,
                                      height: 18,
                                      decoration: BoxDecoration(
                                        color: palette.textPrimary,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Icons.check,
                                        size: 12,
                                        color: palette.canvas,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

            if (_failed) ...[
              const SizedBox(height: 10),
              Text(
                'Couldn’t prepare this avatar. Try again.',
                style: TextStyle(color: palette.error, fontSize: 14),
              ),
            ],
            const SizedBox(height: 16),

            // Cancel / Use avatar buttons
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('avatar-preset-cancel'),
                    onPressed: _working
                        ? null
                        : () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    key: const Key('avatar-preset-apply'),
                    onPressed: _working ? null : _apply,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      shape: const StadiumBorder(),
                    ),
                    child: _working
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Use avatar'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tintSwatch({required Color color, required String name}) {
    final selected = color == _tint;
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: SquishOnPress.subtle(
        enabled: !_working,
        child: InkWell(
          key: Key('avatar-tint-${name.toLowerCase()}'),
          customBorder: const CircleBorder(),
          onTap: _working ? null : () => setState(() => _tint = color),
          child: AnimatedContainer(
            duration: AppMotion.duration(context, AppMotion.selection),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? palette.accent
                    : Colors.black.withValues(alpha: 0.2),
                width: selected ? 2 : 1,
              ),
            ),
            child: selected
                ? const Icon(Icons.check, size: 16, color: Colors.black87)
                : null,
          ),
        ),
      ),
    );
  }

  Widget _presetCircle({
    required String slug,
    required Color tint,
    required double size,
  }) {
    return ClipOval(
      child: Container(
        width: size,
        height: size,
        color: tint,
        child: CachedNetworkImage(
          imageUrl: DefaultAvatar.urlForSlug(slug),
          fit: BoxFit.cover,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          errorWidget: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }
}
