import 'package:material_ui/material_ui.dart';
import 'package:streamsize_core/streamsize_core.dart';

import 'spotlight_card.dart';

class ResultsStep extends StatelessWidget {
  const ResultsStep({
    super.key,
    required this.recommendation,
    required this.scenario,
    required this.isSpeedTesting,
    required this.onRunSpeedTest,
    required this.onShareText,
    required this.onExportPdf,
    this.measuredDownloadMbps,
    this.measuredUploadMbps,
    this.savings,
  });

  final PlanRecommendation recommendation;
  final HouseholdScenario scenario;
  final bool isSpeedTesting;
  final double? measuredDownloadMbps;
  final double? measuredUploadMbps;

  /// Estimated financial impact of the user's current plan, when the
  /// optional current-plan question was answered. Null otherwise.
  final SavingsEstimate? savings;
  final VoidCallback onRunSpeedTest;
  final VoidCallback onShareText;
  final VoidCallback onExportPdf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shouldSkipGigabit = recommendation.downloadMbps < 1000;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: 'Your right-sized plan: ${recommendation.downloadMbps} Mbps download, ${recommendation.uploadMbps} Mbps upload. ${recommendation.planLabel}.',
          container: true,
          child: ExcludeSemantics(
            child: Row(
              children: [
                Expanded(
                  child: Text('Your right-sized plan', style: theme.textTheme.headlineSmall),
                ),
                _RecommendationConfidenceBadge(confidence: recommendation.confidence),
              ],
            ),
          ),
        ),
        if (recommendation.confidence == ConfidenceScore.low) ...[
          const SizedBox(height: 8),
          Text(
            'No devices detected — the estimate is based on your usage answers only. Go back and add devices manually for a more accurate result.',
            style: theme.textTheme.bodyMedium?.copyWith(color: const Color(0xFFC26A5A), height: 1.4),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'Based on the devices we saw and the busiest moments you described, here is the plan we would recommend.',
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
        ),
        const SizedBox(height: 24),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF2D1E2F), Color(0xFF4A3150)],
            ),
            borderRadius: BorderRadius.circular(28),
            boxShadow: const [
              BoxShadow(
                color: Color(0x22000000),
                blurRadius: 24,
                offset: Offset(0, 16),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  shouldSkipGigabit ? 'You probably do not need gigabit' : 'Heavy-usage household',
                  style: theme.textTheme.labelLarge?.copyWith(color: Colors.white),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${recommendation.downloadMbps}',
                    style: theme.textTheme.displayLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      height: 0.95,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      'Mbps',
                      style: theme.textTheme.headlineSmall?.copyWith(color: const Color(0xFFF0E0F8)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Recommended plan: ${recommendation.planLabel}',
                style: theme.textTheme.titleLarge?.copyWith(color: Colors.white),
              ),
              const SizedBox(height: 12),
              Text(
                shouldSkipGigabit
                    ? 'This should comfortably cover ${scenario.simultaneous4kStreams} 4K streams, ${scenario.simultaneousVideoCalls} live calls, and everyday browsing without paying for a premium tier you are unlikely to feel.'
                    : 'Your peak-time habits suggest a faster tier is justified so the busiest moments still feel smooth.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: const Color(0xFFF0E0F8),
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _DarkStatPill(label: 'Upload ${recommendation.uploadMbps} Mbps'),
                  Semantics(
                    label: 'Confidence: ${recommendation.confidence.name}',
                    container: true,
                    child: ExcludeSemantics(
                      child: _DarkStatPill(label: 'Confidence ${recommendation.confidence.name}'),
                    ),
                  ),
                  _DarkStatPill(label: '${scenario.devices.length} devices considered'),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (savings != null) _SavingsBanner(savings: savings!),
        if (savings != null) const SizedBox(height: 16),
        // Speed test section
        SpotlightCard(
          title: 'Compare with your actual speed',
          subtitle: 'Optional — run a quick test to see how your current plan compares to our recommendation.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (measuredDownloadMbps != null || measuredUploadMbps != null) ...[
                _SpeedComparisonRow(
                  label: 'Download',
                  recommended: recommendation.downloadMbps.toDouble(),
                  measured: measuredDownloadMbps,
                ),
                const SizedBox(height: 8),
                _SpeedComparisonRow(
                  label: 'Upload',
                  recommended: recommendation.uploadMbps.toDouble(),
                  measured: measuredUploadMbps,
                ),
                const SizedBox(height: 12),
                _CalibrationNote(
                  measuredDownloadMbps: measuredDownloadMbps,
                  recommendedDownloadMbps: recommendation.downloadMbps,
                ),
                const SizedBox(height: 12),
              ],
              TextButton.icon(
                onPressed: isSpeedTesting ? null : onRunSpeedTest,
                icon: isSpeedTesting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.speed_rounded, size: 18),
                label: Text(isSpeedTesting ? 'Testing...' : 'Test actual speed'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        // Export/share buttons
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            OutlinedButton.icon(
              onPressed: onShareText,
              icon: const Icon(Icons.share_rounded, size: 18),
              label: const Text('Share'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
            OutlinedButton.icon(
              onPressed: onExportPdf,
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
              label: const Text('Export PDF'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: _ResultNarrativeCard(
                title: 'Why this plan should feel right',
                icon: Icons.favorite_border_rounded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: recommendation.reasons
                      .map(
                        (reason) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Icon(Icons.check_circle, size: 18, color: Color(0xFFE07A5F)),
                              ),
                              const SizedBox(width: 10),
                              Expanded(child: Text(reason, style: theme.textTheme.bodyLarge)),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _ResultNarrativeCard(
                title: 'What you are not paying for',
                icon: Icons.savings_outlined,
                child: Text(
                  savings != null && savings!.isOverpaying
                      ? 'Good news: the estimate above shows what downsizing from ${savings!.currentDownloadMbps} Mbps could save you every year — money that stays in your pocket instead of buying speed you would not feel.'
                      : shouldSkipGigabit
                          ? 'Good news: this result suggests your home probably does not need a top-tier gigabit plan unless your usage grows or you want extra upload headroom.'
                          : 'A faster tier looks justified here, but the recommendation is still sized to your real usage rather than the biggest plan on the price sheet.',
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const _AssumptionsCard(),
      ],
    );
  }
}

/// Formats a dollar amount without trailing ".0" for whole dollars.
String _money(double value) =>
    value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(2);

/// Green/amber banner comparing the user's current plan with the
/// recommendation, shown when the optional current-plan question was answered.
class _SavingsBanner extends StatelessWidget {
  const _SavingsBanner({required this.savings});

  final SavingsEstimate savings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, color, title, body) = switch (savings) {
      var s when s.measuredUploadShortfall => (
          Icons.upload_rounded,
          const Color(0xFFE09A3E),
          'Your upload is below what your household needs',
          'Your speed test measured an upload speed below what your home uses (cameras, video calls, backups). Upload is worth fixing regardless of your download tier — check your plan\'s upload speed or the upload-heavy devices on your network.',
        ),
      var s when s.isOverpaying => (
          Icons.savings_rounded,
          const Color(0xFF3FA56A),
          'You may be overpaying',
          'You pay \$${_money(s.currentMonthlyPrice ?? 0)}/mo for ${s.currentDownloadMbps} Mbps, but about ${s.recommendedDownloadMbps} Mbps fits your household. Estimated saving: \$${_money(s.estimatedMonthlySavings)}/mo (\$${_money(s.estimatedAnnualSavings)}/yr) — based on typical ISP tier pricing and upload pairing; confirm the cheaper plan\'s upload speed before switching.',
        ),
      var s when s.downgradeBlockedByUpload => (
          Icons.help_outline_rounded,
          const Color(0xFFE09A3E),
          'Check upload speed before downsizing',
          'Your ${s.currentDownloadMbps} Mbps plan may cost more than your household needs, but cheaper tiers often pair with lower upload speeds than your home uses (cameras, calls, backups). Verify the upload speed of any cheaper plan before switching.',
        ),
      var s when s.isAboveRecommendedTier => (
          Icons.savings_rounded,
          const Color(0xFF3FA56A),
          'You may be on a larger plan than you need',
          'Your current ${s.currentDownloadMbps} Mbps plan is above the ~${s.recommendedDownloadMbps} Mbps tier that fits your household, so a smaller plan would likely cost less. Add your monthly price to estimate the savings.',
        ),
      var s when s.needsUpgrade => (
          Icons.arrow_upward_rounded,
          const Color(0xFFE09A3E),
          'Your current plan may be undersized',
          'Your household peaks above your current ${s.currentDownloadMbps} Mbps plan. About ${s.recommendedDownloadMbps} Mbps would keep busy moments smooth.',
        ),
      var s when s.matchedTierUploadUnverified => (
          Icons.upload_rounded,
          const Color(0xFFE09A3E),
          'Your download plan looks right-sized — check your upload',
          'Your current ${s.currentDownloadMbps} Mbps plan matches the tier we recommend for your household. One caveat: your home\'s upload needs (cameras, calls, backups) may exceed what typical plans in this tier offer — confirm your plan\'s upload speed covers them.',
        ),
      _ => (
          Icons.verified_rounded,
          const Color(0xFF3FA56A),
          'Your plan looks right-sized',
          'Your current ${savings.currentDownloadMbps} Mbps plan matches what your household actually needs. Nothing to change — and nothing extra to pay for.',
        ),
    };

    return Semantics(
      label: '$title. $body',
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  ExcludeSemantics(
                    child: Text(body, style: theme.textTheme.bodyLarge?.copyWith(height: 1.5)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One-line narrative comparing the measured line speed with the
/// recommendation, shown after a speed test.
class _CalibrationNote extends StatelessWidget {
  const _CalibrationNote({
    required this.measuredDownloadMbps,
    required this.recommendedDownloadMbps,
  });

  final double? measuredDownloadMbps;
  final int recommendedDownloadMbps;

  @override
  Widget build(BuildContext context) {
    final measured = measuredDownloadMbps;
    if (measured == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final (icon, color, text) = measured >= recommendedDownloadMbps
        ? (
            Icons.check_circle_outline_rounded,
            const Color(0xFF3FA56A),
            'Your current connection already delivers around ${measured.round()} Mbps — at or above what your household needs. This measured speed was factored into the recommendation\'s confidence.',
          )
        : (
            Icons.info_outline_rounded,
            const Color(0xFFE09A3E),
            'Your current line measured around ${measured.round()} Mbps, below the $recommendedDownloadMbps Mbps recommendation. One speed test can be limited by Wi-Fi, the testing device, or network conditions, so treat this as a hint — not a diagnosis — that your connection may be the constraint.',
          );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5))),
      ],
    );
  }
}

/// Expandable "Why these numbers?" card listing the documented assumptions
/// behind the recommendation engine.
class _AssumptionsCard extends StatefulWidget {
  const _AssumptionsCard();

  @override
  State<_AssumptionsCard> createState() => _AssumptionsCardState();
}

class _AssumptionsCardState extends State<_AssumptionsCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBF8),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFF0E3D8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(24),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  const Icon(Icons.calculate_outlined, color: Color(0xFFE07A5F)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('Why these numbers?', style: theme.textTheme.titleMedium),
                  ),
                  Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'The recommendation engine is fully transparent: every number it uses is documented and listed here. No black box, no hidden weights.',
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  ...BandwidthAssumptions.explainAll().map(
                    (line) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 6),
                            child: Icon(Icons.circle, size: 6, color: Color(0xFFE07A5F)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: Text(line, style: theme.textTheme.bodyMedium?.copyWith(height: 1.45))),
                        ],
                      ),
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

class _RecommendationConfidenceBadge extends StatelessWidget {
  const _RecommendationConfidenceBadge({required this.confidence});

  final ConfidenceScore confidence;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (confidence) {
      ConfidenceScore.high => ('High confidence', const Color(0xFF3FA56A)),
      ConfidenceScore.medium => ('Good estimate', const Color(0xFF4A90D9)),
      ConfidenceScore.low => ('Rough estimate', const Color(0xFFC26A5A)),
    };

    return Semantics(
      label: 'Recommendation confidence: $label',
      container: true,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      ),
    );
  }
}

class _SpeedComparisonRow extends StatelessWidget {
  const _SpeedComparisonRow({
    required this.label,
    required this.recommended,
    this.measured,
  });

  final String label;
  final double recommended;
  final double? measured;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (measured == null) {
      return Row(
        children: [
          Expanded(child: Text('$label:', style: theme.textTheme.bodyMedium)),
          Text('–', style: theme.textTheme.bodyMedium),
        ],
      );
    }
    final ratio = measured! / recommended;
    final color = ratio >= 0.8
        ? const Color(0xFF3FA56A)
        : ratio >= 0.5
            ? const Color(0xFFE09A3E)
            : const Color(0xFFC26A5A);
    final measuredStr = measured! >= 100
        ? '${measured!.round()} Mbps'
        : '${measured!.toStringAsFixed(1)} Mbps';

    return Row(
      children: [
        Expanded(child: Text('$label:', style: theme.textTheme.bodyMedium)),
        Text(
          '$measuredStr vs ${recommended.round()} Mbps recommended',
          style: theme.textTheme.bodyMedium?.copyWith(color: color),
        ),
      ],
    );
  }
}

class _ResultNarrativeCard extends StatelessWidget {
  const _ResultNarrativeCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBF8),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFF0E3D8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: const Color(0xFFE07A5F)),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

class _DarkStatPill extends StatelessWidget {
  const _DarkStatPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white),
      ),
    );
  }
}
