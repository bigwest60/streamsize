import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streamsize_client/main.dart';
import 'package:streamsize_client/services/plan_preference_service.dart';
import 'package:streamsize_platform_discovery/streamsize_platform_discovery.dart';

/// Scrolls [finder] into view (the flow content is taller than the test
/// viewport) and taps it. Mirrors the helper in widget_test.dart.
Future<void> tapInViewport(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// In-memory [PlanPreferenceService] that skips real file I/O (and the
/// path_provider plugin) so the flow wiring can be exercised deterministically.
class _FakePlanPreference extends PlanPreferenceService {
  _FakePlanPreference(this._plan);

  SavedPlan? _plan;
  final saved = <SavedPlan>[];

  @override
  Future<SavedPlan?> loadPlan() async => _plan;

  @override
  Future<void> savePlan(SavedPlan plan) async {
    saved.add(plan);
    _plan = plan;
  }
}

/// A [PlanPreferenceService] whose load stays pending until the test completes
/// [completer], so a restore can be observed landing *after* the usage step is
/// already on screen — the race the plan card's loading gate exists to prevent.
class _DelayedPlanPreference extends PlanPreferenceService {
  _DelayedPlanPreference(this._completer);

  final Completer<SavedPlan?> _completer;
  final saved = <SavedPlan>[];

  @override
  Future<SavedPlan?> loadPlan() => _completer.future;

  @override
  Future<void> savePlan(SavedPlan plan) async => saved.add(plan);
}

/// The current-plan tier dropdown's selected-item text, scoped to the dropdown
/// so it does not also match the intro panel's "N Mbps" metric — which shows
/// the *recommendation* (300 Mbps for the default scenario) and would collide
/// with a restored 300 Mbps tier.
Finder _tierDropdownText(String text) => find.descendant(
      of: find.byWidgetPredicate((w) => w is DropdownButtonFormField<int?>),
      matching: find.text(text),
    );

void main() {
  Future<void> pumpFlow(
    WidgetTester tester,
    PlanPreferenceService planService,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: RecommendationFlowPage(
          discovery: MockDiscoveryService(),
          planPreference: planService,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('restores the persisted current plan and re-saves edits',
      (tester) async {
    final planService = _FakePlanPreference(
      const SavedPlan(downloadMbps: 300, monthlyPrice: 70),
    );
    await pumpFlow(tester, planService);

    // Advance to the usage step (step 2).
    await tapInViewport(tester, find.text('Continue')); // -> devices
    await tapInViewport(tester, find.text('Continue')); // -> usage
    expect(find.text('How busy does your home get?'), findsOneWidget);

    // The restored plan is pre-filled into the card.
    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '70',
    );
    expect(_tierDropdownText('300 Mbps'), findsOneWidget);

    // Editing the price persists the new answer; the tier is retained.
    await tester.enterText(find.byType(TextField), '85');
    await tester.pumpAndSettle();
    expect(planService.saved, isNotEmpty);
    expect(planService.saved.last.downloadMbps, 300);
    expect(planService.saved.last.monthlyPrice, 85);
  });

  testWidgets('keeps the current plan across Start over', (tester) async {
    final planService = _FakePlanPreference(
      const SavedPlan(downloadMbps: 300, monthlyPrice: 70),
    );
    await pumpFlow(tester, planService);

    // Complete the assessment to the results step.
    await tapInViewport(tester, find.text('Continue')); // -> devices
    await tapInViewport(tester, find.text('Continue')); // -> usage
    await tapInViewport(tester, find.text('Continue')); // -> results
    expect(find.text('Start over'), findsOneWidget);

    // Start over resets the assessment but keeps the durable plan answer.
    await tapInViewport(tester, find.text('Start over'));
    await tester.pumpAndSettle();
    expect(
      find.text('Find the plan your home actually needs.'),
      findsOneWidget,
    );

    // Navigate back to the usage step; the plan is still filled in.
    await tapInViewport(tester, find.text('Continue')); // -> devices
    await tapInViewport(tester, find.text('Continue')); // -> usage
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '70',
    );
    expect(_tierDropdownText('300 Mbps'), findsOneWidget);
  });

  testWidgets('plan card waits for a slow restore before it can be edited',
      (tester) async {
    final completer = Completer<SavedPlan?>();
    final planService = _DelayedPlanPreference(completer);
    await pumpFlow(tester, planService);

    // Reach the usage step while the restore is still in flight.
    await tapInViewport(tester, find.text('Continue')); // -> devices
    await tapInViewport(tester, find.text('Continue')); // -> usage
    expect(find.text('How busy does your home get?'), findsOneWidget);

    // The plan card is hidden until the restore settles: there is nothing to
    // desync, and no way for an early edit to persist a half-restored
    // snapshot over the saved one.
    expect(find.byType(TextField), findsNothing);
    expect(
      find.byWidgetPredicate((w) => w is DropdownButtonFormField<int?>),
      findsNothing,
    );

    // Let the restore land; the card now appears pre-filled.
    completer.complete(const SavedPlan(downloadMbps: 300, monthlyPrice: 70));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '70',
    );
    expect(_tierDropdownText('300 Mbps'), findsOneWidget);
  });

  testWidgets('restores an unsupported tier as Not sure / skip',
      (tester) async {
    // 250 is not in kCurrentPlanTierOptions — e.g. a corrupted file, or a
    // tier orphaned by a future option change. It must not reach the
    // dropdown's initialValue, which asserts on a value matching no item and
    // would stop the usage step from rendering.
    final planService = _FakePlanPreference(
      const SavedPlan(downloadMbps: 250, monthlyPrice: 70),
    );
    await pumpFlow(tester, planService);

    await tapInViewport(tester, find.text('Continue')); // -> devices
    await tapInViewport(tester, find.text('Continue')); // -> usage
    expect(find.text('How busy does your home get?'), findsOneWidget);

    // The usage step renders and the unsupported tier falls back to the skip
    // option; the valid price is still restored.
    expect(_tierDropdownText('Not sure / skip'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '70',
    );
  });
}