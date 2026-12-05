import 'package:material_ui/material_ui.dart';
import 'package:streamsize_core/streamsize_core.dart';

import 'feature_chip.dart';

/// Step 1: welcome screen with the live "tracking toward" estimate.
class WelcomeStep extends StatelessWidget {
  const WelcomeStep({super.key, required this.recommendation, required this.isScanning});

  final PlanRecommendation recommendation;
  final bool isScanning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('A simpler way to size your internet', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 12),
        Text(
          'We will walk you through three quick steps: check what is on your network, tell us about your busiest moments, and get a plain-English recommendation.',
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
        ),
        const SizedBox(height: 26),
        const Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FeatureChip(label: 'Quick device check'),
            FeatureChip(label: 'Peak usage questions'),
            FeatureChip(label: 'Plain-English results'),
          ],
        ),
        if (isScanning) ...[
          const SizedBox(height: 20),
          Semantics(
            label: 'Scanning your network for devices. Please wait.',
            container: true,
            child: ExcludeSemantics(
              child: Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Text('Scanning your network...', style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 28),
        Semantics(
          label: 'You are close to an answer. Right now tracking toward ${recommendation.planLabel}.',
          container: true,
          child: ExcludeSemantics(
            child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFFF7F0), Color(0xFFF5EDE4)],
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE07A5F),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.wifi_tethering_rounded, color: Colors.white),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('You are already close to an answer', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Text(
                        'Right now, your sample household is tracking toward ${recommendation.planLabel}. Tap Continue to refine that over the next few screens.',
                        style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ),
        ),
      ],
    );
  }
}