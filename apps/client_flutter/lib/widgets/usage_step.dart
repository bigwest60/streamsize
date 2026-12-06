import 'package:material_ui/material_ui.dart';
import 'package:streamsize_core/streamsize_core.dart';

import 'spotlight_card.dart';

/// Step 3: household peak-usage questionnaire, plus the optional current-plan
/// input that powers the savings estimate.
class UsageStep extends StatelessWidget {
  const UsageStep({
    super.key,
    required this.scenario,
    required this.onHomeProfileChanged,
    required this.onStreams4kChanged,
    required this.onStreamsHdChanged,
    required this.onVideoCallsChanged,
    required this.onRemoteWorkersChanged,
    required this.onOnlineGamersChanged,
    required this.onSecurityCamerasChanged,
    required this.onDownloadHabitChanged,
    required this.onCloudBackupChanged,
    required this.currentTierMbps,
    required this.currentMonthlyPrice,
    this.planLoading = false,
    required this.onCurrentTierChanged,
    required this.onCurrentPriceChanged,
  });

  final HouseholdScenario scenario;
  final ValueChanged<HomeProfile> onHomeProfileChanged;
  final ValueChanged<int> onStreams4kChanged;
  final ValueChanged<int> onStreamsHdChanged;
  final ValueChanged<int> onVideoCallsChanged;
  final ValueChanged<int> onRemoteWorkersChanged;
  final ValueChanged<int> onOnlineGamersChanged;
  final ValueChanged<int> onSecurityCamerasChanged;
  final ValueChanged<LargeDownloadHabit> onDownloadHabitChanged;
  final ValueChanged<bool> onCloudBackupChanged;

  /// Advertised download speed of the user's current plan (Mbps), or null
  /// when the user skipped this optional question.
  final int? currentTierMbps;

  /// Monthly price the user pays, or null when unknown.
  final double? currentMonthlyPrice;

  /// True while the persisted-plan restore is in flight. The plan card is
  /// hidden until it settles: its price controller and tier dropdown
  /// initialize once, so rendering them before a late restore lands would show
  /// a blank form over restored results, and an edit made mid-load would
  /// persist a half-restored snapshot over the saved one.
  final bool planLoading;
  final ValueChanged<int?> onCurrentTierChanged;
  final ValueChanged<double?> onCurrentPriceChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('How busy does your home get?', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 12),
        Text(
          'Tell us what tends to happen at the same time. Peak moments matter more than device count alone.',
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
        ),
        const SizedBox(height: 24),
        SpotlightCard(
          title: 'Home rhythm',
          subtitle: 'This helps us set a sensible baseline before we look at streaming, work, and upload-heavy habits.',
          child: DropdownButtonFormField<HomeProfile>(
            initialValue: scenario.homeProfile,
            decoration: const InputDecoration(labelText: 'Home size'),
            items: HomeProfile.values
                .map(
                  (profile) => DropdownMenuItem(
                    value: profile,
                    child: Text(profile.name),
                  ),
                )
                .toList(),
            onChanged: (value) {
              if (value != null) {
                onHomeProfileChanged(value);
              }
            },
          ),
        ),
        const SizedBox(height: 16),
        QuestionCounter(
          label: '4K streams at the same time',
          helper: 'Think Netflix, Apple TV+, or sports in ultra HD.',
          value: scenario.simultaneous4kStreams,
          onChanged: onStreams4kChanged,
        ),
        QuestionCounter(
          label: 'HD streams at the same time',
          helper: 'For TVs or tablets that are not usually streaming in 4K.',
          value: scenario.simultaneousHdStreams,
          onChanged: onStreamsHdChanged,
        ),
        QuestionCounter(
          label: 'Live video calls',
          helper: 'Zoom, FaceTime, Teams, and similar apps.',
          value: scenario.simultaneousVideoCalls,
          onChanged: onVideoCallsChanged,
        ),
        QuestionCounter(
          label: 'People working from home',
          helper: 'Includes work calls, cloud apps, and large file sync.',
          value: scenario.remoteWorkers,
          onChanged: onRemoteWorkersChanged,
        ),
        QuestionCounter(
          label: 'Online gamers',
          helper: 'Gaming does not use huge bandwidth, but it benefits from headroom.',
          value: scenario.onlineGamers,
          onChanged: onOnlineGamersChanged,
        ),
        QuestionCounter(
          label: 'Security cameras uploading video',
          helper: 'Cameras affect upload more than download.',
          value: scenario.securityCameraCount,
          onChanged: onSecurityCamerasChanged,
        ),
        const SizedBox(height: 12),
        SpotlightCard(
          title: 'Extra headroom',
          subtitle: 'These are the habits that often make households feel slower than expected even when browsing is fine.',
          child: Column(
            children: [
              DropdownButtonFormField<LargeDownloadHabit>(
                initialValue: scenario.largeDownloadHabit,
                decoration: const InputDecoration(labelText: 'How often do you download big files?'),
                items: LargeDownloadHabit.values
                    .map(
                      (habit) => DropdownMenuItem(
                        value: habit,
                        child: Text(habit.label),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    onDownloadHabitChanged(value);
                  }
                },
              ),
              const SizedBox(height: 8),
              // Transparent Material so the tile's ink splash paints above
              // the SpotlightCard's decorated background (debug assertion).
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Cloud backup or always-on sync'),
                  subtitle: const Text('Turn this on for photo backup, NAS sync, or creator-style upload workflows.'),
                  value: scenario.cloudBackupEnabled,
                  onChanged: onCloudBackupChanged,
                ),
              ),
            ],
          ),
        ),
        // Hidden until the persisted-plan restore settles (see planLoading):
        // the card's controls initialize once, so a late restore would
        // otherwise desync them and an early edit would clobber the snapshot.
        if (!planLoading) ...[
          const SizedBox(height: 16),
          CurrentPlanCard(
            currentTierMbps: currentTierMbps,
            currentMonthlyPrice: currentMonthlyPrice,
            onTierChanged: onCurrentTierChanged,
            onPriceChanged: onCurrentPriceChanged,
          ),
        ],
      ],
    );
  }
}

/// Common residential download tiers offered for the "current plan"
/// question. Includes widely advertised non-round tiers (50, 200, 940)
/// so users are not forced to misreport their plan as a rounder number.
const List<int> kCurrentPlanTierOptions = [50, 100, 200, 300, 500, 940, 1000, 2000, 5000];

/// Optional "what do you pay for today?" card. When both the tier and the
/// monthly price are provided, the results screen can estimate savings.
class CurrentPlanCard extends StatefulWidget {
  const CurrentPlanCard({
    super.key,
    required this.currentTierMbps,
    required this.currentMonthlyPrice,
    required this.onTierChanged,
    required this.onPriceChanged,
  });

  final int? currentTierMbps;
  final double? currentMonthlyPrice;
  final ValueChanged<int?> onTierChanged;
  final ValueChanged<double?> onPriceChanged;

  @override
  State<CurrentPlanCard> createState() => _CurrentPlanCardState();
}

class _CurrentPlanCardState extends State<CurrentPlanCard> {
  late final TextEditingController _priceController =
      TextEditingController(text: widget.currentMonthlyPrice == null
          ? ''
          : _formatPrice(widget.currentMonthlyPrice!));

  static String _formatPrice(double price) =>
      price == price.roundToDouble() ? price.toStringAsFixed(0) : price.toString();

  @override
  void dispose() {
    _priceController.dispose();
    super.dispose();
  }

  void _onPriceChanged(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      widget.onPriceChanged(null);
      return;
    }
    final parsed = double.tryParse(trimmed);
    // NaN/Infinity parse successfully but are not valid prices.
    widget.onPriceChanged(
        parsed == null || !parsed.isFinite || parsed < 0 ? null : parsed);
  }

  @override
  Widget build(BuildContext context) {
    return SpotlightCard(
      title: 'What do you pay today? (optional)',
      subtitle:
          'Tell us your current plan speed and monthly price and we will estimate whether you are overpaying — or safely right-sized.',
      child: Column(
        children: [
          DropdownButtonFormField<int?>(
            initialValue: widget.currentTierMbps,
            decoration: const InputDecoration(labelText: 'Current plan download speed'),
            items: [
              const DropdownMenuItem<int?>(
                value: null,
                child: Text('Not sure / skip'),
              ),
              ...kCurrentPlanTierOptions.map(
                (tier) => DropdownMenuItem<int?>(
                  value: tier,
                  child: Text(tier >= 1000 ? '${tier ~/ 1000} Gbps ($tier Mbps)' : '$tier Mbps'),
                ),
              ),
            ],
            onChanged: widget.onTierChanged,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _priceController,
            decoration: const InputDecoration(
              labelText: 'Monthly price (USD, optional)',
              hintText: 'e.g. 70',
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: _onPriceChanged,
          ),
        ],
      ),
    );
  }
}

/// Labelled +/- stepper used for each peak-usage question.
class QuestionCounter extends StatelessWidget {
  const QuestionCounter({
    super.key,
    required this.label,
    required this.helper,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String helper;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label: $value. $helper',
      container: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBF8),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFF0E3D8)),
        ),
        child: Row(
          children: [
            Expanded(
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(helper, style: theme.textTheme.bodyMedium?.copyWith(height: 1.45)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            _CounterButton(
              icon: Icons.remove_rounded,
              onPressed: value == 0 ? null : () => onChanged(value - 1),
              semanticsLabel: 'Decrease $label',
            ),
            ExcludeSemantics(
              child: SizedBox(
                width: 44,
                child: Center(
                  child: Text('$value', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
              ),
            ),
            _CounterButton(
              icon: Icons.add_rounded,
              onPressed: () => onChanged(value + 1),
              semanticsLabel: 'Increase $label',
            ),
          ],
        ),
      ),
    );
  }
}

class _CounterButton extends StatelessWidget {
  const _CounterButton({required this.icon, this.onPressed, this.semanticsLabel});

  final IconData icon;
  final VoidCallback? onPressed;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    return Semantics(
      label: semanticsLabel,
      button: true,
      enabled: onPressed != null,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: disabled ? const Color(0xFFF2E6D9) : const Color(0xFFF3E7D8),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(icon, color: disabled ? const Color(0xFFB9A99B) : const Color(0xFFE07A5F)),
        ),
      ),
    );
  }
}