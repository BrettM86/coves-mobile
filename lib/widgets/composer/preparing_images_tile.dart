import 'package:flutter/material.dart';

import '../../theme/coves_palette.dart';

/// Stands in for the tiles of [count] images still being prepared.
class PreparingImagesTile extends StatelessWidget {
  const PreparingImagesTile({required this.count, super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        key: const Key('image-attachment-preparing'),
        container: true,
        label: count == 1 ? 'Preparing image…' : 'Preparing $count images…',
        excludeSemantics: true,
        child: Container(
          width: 96,
          height: 96,
          margin: const EdgeInsets.only(top: 8),
          decoration: BoxDecoration(
            color: palette.recessed,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: SizedBox.square(
              dimension: 32,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
