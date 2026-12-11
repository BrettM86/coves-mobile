import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/acting_authority.dart';
import '../../theme/coves_palette.dart';

/// The Act-as control a sheet shows above its form; [locked] disables it
/// while the sheet is submitting or waiting on an identical retry.
typedef ActingAuthorityControl = Widget Function({required bool locked});

/// Builds a moderation sheet, optionally with the Act-as control above its
/// form. While [awaitingAuthority] the sheet cannot be confirmed.
typedef ModerationSheetBuilder = Widget Function({
  ActingAuthorityControl? actingAuthority,
  bool awaitingAuthority,
});

/// A sheet for a viewer who can act as a community moderator or as a Coves
/// admin: [builder] draws the form of the selected authority with the
/// Act-as control. Nothing is selected, and the control is disabled, until
/// [defaultAuthority] settles.
class ActingAuthoritySheet extends StatefulWidget {
  const ActingAuthoritySheet({
    required this.defaultAuthority,
    required this.builder,
    super.key,
  });

  final Future<ActingAuthority> defaultAuthority;

  /// Draws the sheet for the selected authority, null while the default is
  /// pending.
  final Widget Function(
    ActingAuthority? selected,
    ActingAuthorityControl control,
  )
  builder;

  @override
  State<ActingAuthoritySheet> createState() => _ActingAuthoritySheetState();
}

class _ActingAuthoritySheetState extends State<ActingAuthoritySheet> {
  ActingAuthority? _selected;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.defaultAuthority.then((authority) {
        if (mounted && _selected == null) {
          setState(() => _selected = authority);
        }
      }),
    );
  }

  Widget _control({required bool locked}) {
    final palette = context.palette;
    final selected = _selected;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Act as',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        SegmentedButton<ActingAuthority>(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return palette.link.withValues(alpha: 0.18);
              }
              return palette.recessed;
            }),
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return palette.link;
              }
              return palette.textSecondary;
            }),
            side: WidgetStatePropertyAll(BorderSide(color: palette.border)),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            textStyle: const WidgetStatePropertyAll(
              TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          segments: const [
            ButtonSegment(
              value: ActingAuthority.community,
              label: Text('Community'),
            ),
            ButtonSegment(
              value: ActingAuthority.admin,
              label: Text('Coves admin'),
            ),
          ],
          selected: {?selected},
          emptySelectionAllowed: true,
          showSelectedIcon: false,
          onSelectionChanged: locked || selected == null
              ? null
              : (selection) {
                  // Tapping the selected segment would clear it; one
                  // authority always stays selected.
                  if (selection.isNotEmpty) {
                    setState(() => _selected = selection.first);
                  }
                },
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => widget.builder(_selected, _control);
}
