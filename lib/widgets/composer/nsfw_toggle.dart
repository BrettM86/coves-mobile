import 'package:flutter/material.dart';

import '../../theme/coves_palette.dart';

/// The composers' NSFW switch: a bordered box with the visible 'NSFW' text
/// and a switch announced as 'NSFW'.
class NsfwToggle extends StatelessWidget {
  /// Creates the switch showing [value] and reporting changes to
  /// [onChanged].
  const NsfwToggle({required this.value, required this.onChanged, super.key});

  /// Whether the content is marked NSFW
  final bool value;

  /// Called with the new value when the user flips the switch; null
  /// disables the switch
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // The switch carries the label, so the visible text is not
          // announced a second time.
          // Shrinks only when large text would not fit beside the switch
          // in a narrow box, such as the reply composer's.
          Flexible(
            child: ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'NSFW',
                  style: TextStyle(color: palette.textPrimary, fontSize: 16),
                ),
              ),
            ),
          ),
          // The switch is drawn at 0.8 scale. Its padding grows the switch's
          // own tappable box (60x48 by default) to 62x62, so after scaling
          // the tap target is still 49.6x49.6 while the track looks the same.
          Transform.scale(
            scale: 0.8,
            child: Semantics(
              label: 'NSFW',
              child: Switch.adaptive(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 7),
                value: value,
                activeTrackColor: palette.accent,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
