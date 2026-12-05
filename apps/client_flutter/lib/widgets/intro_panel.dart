import 'package:material_ui/material_ui.dart';
import 'package:streamsize_core/streamsize_core.dart';

import 'metric_tile.dart';

/// Left-hand guide panel: headline, live metrics, and the step tracker.
class IntroPanel extends StatelessWidget {
  const IntroPanel({
    super.key,
    required this.stepIndex,
    required this.recommendation,
    required this.deviceCount,
  });

  final int stepIndex;
  final PlanRecommendation recommendation;
  final int deviceCount;

  static const _stepTitles = [
    'Welcome',
    'Check devices',
    'Peak usage',
    'Recommendation',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(30),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(36),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF3D7BC), Color(0xFFF9EAD8), Color(0xFFF7F2EB)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 32,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: 'Streamsize guide: helps you find the right internet plan for your home.',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text('Streamsize guide'),
            ),
          ),
          const SizedBox(height: 26),
          Text(
            'Find the plan your home actually needs.',
            style: theme.textTheme.displaySmall?.copyWith(
              fontWeight: FontWeight.w700,
              height: 1.05,
            ),
            semanticsLabel: 'Streamsize: find the internet plan your home actually needs.',
          ),
          const SizedBox(height: 12),
          Text(
            'Answer three quick questions — check your devices, describe peak usage, and get a recommendation sized to your household.',
            style: theme.textTheme.titleMedium?.copyWith(height: 1.45),
          ),
          const SizedBox(height: 30),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('What we already know', style: theme.textTheme.titleMedium),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: MetricTile(
                        label: 'Visible devices',
                        value: '$deviceCount',
                        icon: Icons.devices_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: MetricTile(
                        label: 'Current estimate',
                        value: '${recommendation.downloadMbps} Mbps',
                        icon: Icons.speed_rounded,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
          ...List.generate(
            _stepTitles.length,
            (index) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Semantics(
                label: 'Step ${index + 1}: ${_stepTitles[index]}${index < stepIndex ? ' (completed)' : index == stepIndex ? ' (current)' : ''}',
                container: true,
                child: ExcludeSemantics(
                  child: Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: index <= stepIndex ? const Color(0xFFE07A5F) : Colors.white,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${index + 1}',
                          style: TextStyle(
                            color: index <= stepIndex ? Colors.white : const Color(0xFF5C5468),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(_stepTitles[index], style: theme.textTheme.titleMedium),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 30),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: const Color(0xFF2D1E2F),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'A gentle nudge',
                  style: TextStyle(color: Color(0xFFF0E0F8)),
                ),
                const SizedBox(height: 8),
                Text(
                  'Most households with your profile do not need gigabit.',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'We will show you what is truly necessary and what is just sales pressure.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: const Color(0xFFF0E0F8),
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}