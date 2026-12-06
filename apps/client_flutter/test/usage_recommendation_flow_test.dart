import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streamsize_client/main.dart';
import 'package:streamsize_client/widgets/metric_tile.dart';
import 'package:streamsize_client/widgets/usage_step.dart';
import 'package:streamsize_core/streamsize_core.dart';
import 'package:streamsize_platform_discovery/streamsize_platform_discovery.dart';

/// Flow-level tests for the UI -> recommendation wiring: changing a peak-usage
/// answer on the usage step must move the live "Current estimate" the intro
/// panel shows. The engine itself is covered exhaustively in packages/core;
/// these tests prove the questionnaire is actually wired to it end to end.
///
/// Tier math (BandwidthAssumptions + RecommendationEngine), with the five
/// MockDiscoveryService devices contributing a 61 Mbps baseline:
///   default scenario => 216 Mbps demand -> x1.3 headroom = 281 -> 300 Mbps.
///   +3 simultaneous 4K streams (25 each) and the concurrency step 20 -> 30
///     => 301 -> x1.3 = 392 -> 500 Mbps.
///   large-download habit weekly (25) -> daily (75) => 266 -> x1.3 = 346 -> 500.

/// Scrolls [finder] into view (the flow content is taller than the test
/// viewport) and taps it. Mirrors the helper in the other flow tests.
Future<void> tapInViewport(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The intro panel's live "Current estimate" metric: the recommended download
/// tier. Scoped to the MetricTile so it can never collide with another "N
/// Mbps" text (e.g. the current-plan tier dropdown rendered on this step).
String currentEstimate(WidgetTester tester) {
  final tile = find.ancestor(
    of: find.text('Current estimate'),
    matching: find.byType(MetricTile),
  );
  final value = find.descendant(
    of: tile,
    matching: find.textContaining('Mbps'),
  );
  return tester.widget<Text>(value).data!;
}

void main() {
  Future<void> pumpFlow(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: RecommendationFlowPage(
          discovery: MockDiscoveryService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Pumps the flow and advances to the usage step (step 2).
  Future<void> goToUsageStep(WidgetTester tester) async {
    await pumpFlow(tester);
    await tapInViewport(tester, find.text('Continue')); // -> devices
    await tapInViewport(tester, find.text('Continue')); // -> usage
    expect(find.text('How busy does your home get?'), findsOneWidget);
  }

  testWidgets('raising simultaneous 4K streams raises the recommended plan',
      (tester) async {
    await goToUsageStep(tester);
    expect(currentEstimate(tester), '300 Mbps');

    // Increment "4K streams at the same time" from 2 to 5.
    final fourkCounter = find.ancestor(
      of: find.text('4K streams at the same time'),
      matching: find.byType(QuestionCounter),
    );
    for (var i = 0; i < 3; i++) {
      await tapInViewport(
        tester,
        find.descendant(
          of: fourkCounter,
          matching: find.byIcon(Icons.add_rounded),
        ),
      );
    }

    expect(currentEstimate(tester), '500 Mbps');
  });

  testWidgets('switching large downloads to daily raises the recommended plan',
      (tester) async {
    await goToUsageStep(tester);
    expect(currentEstimate(tester), '300 Mbps');

    // Open the "How often do you download big files?" dropdown, pick Daily.
    final habitDropdown = find.byWidgetPredicate(
      (w) => w is DropdownButtonFormField<LargeDownloadHabit>,
    );
    await tester.ensureVisible(habitDropdown);
    await tester.pumpAndSettle();
    await tester.tap(habitDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Daily'));
    await tester.pumpAndSettle();

    expect(currentEstimate(tester), '500 Mbps');
  });
}