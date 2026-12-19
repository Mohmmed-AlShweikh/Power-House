import 'package:flutter/material.dart';

/// Inline feedback for a disabled action that is waiting for a server result.
class PortalButtonProgress extends StatelessWidget {
  const PortalButtonProgress(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Flexible(child: Text(label)),
          ],
        ),
      );
}
