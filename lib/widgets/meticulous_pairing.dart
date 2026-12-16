import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/meticulous_auth.dart';
import '../services/meticulous_socket_service.dart';
import '../theme/app_theme.dart';
import 'app_button.dart';

/// Asks the Meticulous for access: what to do, and how it is going. Shown
/// in Settings → Meticulous and on Home while the machine refuses the app.
class MeticulousPairing extends StatelessWidget {
  const MeticulousPairing({super.key, required this.auth});

  final MeticulousAuth auth;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ListenableBuilder(
      listenable: auth,
      builder: (context, _) {
        final waiting = auth.phase == PairingPhase.waiting;
        final text = switch (auth.phase) {
          PairingPhase.idle => "Allow bean'd once on the machine",
          PairingPhase.waiting => 'Choose Allow on the machine…',
          PairingPhase.denied => 'Denied on the machine',
          PairingPhase.expired => 'No answer on the machine',
          PairingPhase.failed => auth.failure ?? 'Pairing failed',
        };
        return Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Pairing needed',
                    style: TextStyle(color: colors.textPrimary, fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    text,
                    style: TextStyle(color: colors.textSecondary, fontSize: 13),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            AppButton(
              label: waiting
                  ? 'Cancel'
                  : auth.phase == PairingPhase.idle
                  ? 'Pair'
                  : 'Try again',
              variant: waiting
                  ? AppButtonVariant.secondary
                  : AppButtonVariant.primary,
              expand: false,
              onPressed: waiting ? auth.cancel : auth.pair,
            ),
          ],
        );
      },
    );
  }
}

/// The same as a tile on top of the Meticulous home; nothing unless the
/// machine refuses the app.
class MeticulousPairingBanner extends StatelessWidget {
  const MeticulousPairingBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final needed = context.select<MeticulousSocketService, bool>(
      (s) => s.auth.needsPairing,
    );
    if (!needed) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadii.tile),
      ),
      child: MeticulousPairing(
        auth: context.read<MeticulousSocketService>().auth,
      ),
    );
  }
}
