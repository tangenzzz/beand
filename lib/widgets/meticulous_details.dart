import 'package:flutter/material.dart';

import '../models/meticulous_info.dart';
import '../theme/app_theme.dart';

/// Software and firmware version of the Meticulous and, while there is one,
/// its system update. Part of the card in Settings → Meticulous.
class MeticulousDetails extends StatelessWidget {
  const MeticulousDetails({super.key, this.info, this.update});

  final MeticulousInfo? info;
  final MachineUpdate? update;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (info?.software case final software?) row('Software', software),
        if (info?.firmware case final firmware?) row('Firmware', firmware),
        if (update case final update?) ...[
          row(update.label, update.running ? '${update.progress} %' : ''),
          if (update.running)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(
                value: update.progress / 100,
                minHeight: 3,
                color: colors.accent,
                backgroundColor: colors.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ],
    );
  }
}
