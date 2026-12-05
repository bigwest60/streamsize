import 'package:material_ui/material_ui.dart';

/// The card that wraps each flow step, with the progress header and
/// Back/Continue controls.
class FlowCard extends StatelessWidget {
  const FlowCard({
    super.key,
    required this.stepIndex,
    required this.child,
    this.onBack,
    this.onNext,
  });

  final int stepIndex;
  final Widget child;
  final VoidCallback? onBack;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final isLast = stepIndex == 3;
    return Container(
      padding: const EdgeInsets.all(30),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(36),
        border: Border.all(color: Colors.white.withValues(alpha: 0.8)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 36,
            offset: Offset(0, 16),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ProgressHeader(stepIndex: stepIndex),
          const SizedBox(height: 28),
          child,
          const SizedBox(height: 28),
          Row(
            children: [
              if (onBack != null)
                Builder(builder: (context) {
                  final backLabel = 'Back to step $stepIndex of 4';
                  return Tooltip(
                    message: backLabel,
                    child: OutlinedButton(
                      onPressed: onBack,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      child: Semantics(
                        label: backLabel,
                        child: const Text('Back'),
                      ),
                    ),
                  );
                }),
              const Spacer(),
              Builder(builder: (context) {
                final nextLabel = isLast ? 'Start over from the beginning' : 'Continue to step ${stepIndex + 2} of 4';
                return Tooltip(
                  message: nextLabel,
                  child: FilledButton(
                    onPressed: onNext,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: Semantics(
                      label: nextLabel,
                      child: Text(isLast ? 'Start over' : 'Continue'),
                    ),
                  ),
                );
              }),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProgressHeader extends StatelessWidget {
  const _ProgressHeader({required this.stepIndex});

  final int stepIndex;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step ${stepIndex + 1} of 4',
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Text('Step ${stepIndex + 1} of 4', style: Theme.of(context).textTheme.labelLarge),
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(
              4,
              (index) => Expanded(
                child: Container(
                  margin: EdgeInsets.only(right: index == 3 ? 0 : 10),
                  height: 8,
                  decoration: BoxDecoration(
                    color: index <= stepIndex ? const Color(0xFFE07A5F) : const Color(0xFFEFE4D7),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}