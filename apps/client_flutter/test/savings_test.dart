import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streamsize_client/services/export_service.dart';
import 'package:streamsize_client/widgets/results_step.dart';
import 'package:streamsize_client/widgets/usage_step.dart';
import 'package:streamsize_core/streamsize_core.dart';

PlanRecommendation _rec({int download = 300, int upload = 50}) => PlanRecommendation(
      downloadMbps: download,
      uploadMbps: upload,
      planLabel: '$download/$upload',
      summary: 'A solid fit for most homes.',
      reasons: const ['Supports 2 4K streams'],
      confidence: ConfidenceScore.high,
    );

HouseholdScenario _scenario() => HouseholdScenario(
      homeProfile: HomeProfile.medium,
      devices: const [],
      simultaneous4kStreams: 2,
      simultaneousHdStreams: 2,
      simultaneousVideoCalls: 1,
      remoteWorkers: 1,
      onlineGamers: 1,
      cloudBackupEnabled: true,
      securityCameraCount: 2,
      largeDownloadHabit: LargeDownloadHabit.weekly,
    );

Future<void> _pumpResults(
  WidgetTester tester, {
  SavingsEstimate? savings,
  double? measuredDownloadMbps,
}) async {
  await tester.binding.setSurfaceSize(const Size(1400, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ResultsStep(
            recommendation: _rec(),
            scenario: _scenario(),
            savings: savings,
            measuredDownloadMbps: measuredDownloadMbps,
            isSpeedTesting: false,
            onRunSpeedTest: () {},
            onShareText: () {},
            onExportPdf: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('ResultsStep savings banner', () {
    testWidgets('hidden when no savings estimate is provided', (tester) async {
      await _pumpResults(tester);
      expect(find.text('You may be overpaying'), findsNothing);
      expect(find.text('Your plan looks right-sized'), findsNothing);
    });

    testWidgets('shows overpaying banner with savings figures', (tester) async {
      await _pumpResults(
        tester,
        savings: const SavingsEstimate(
          recommendedDownloadMbps: 300,
          currentDownloadMbps: 1000,
          currentMonthlyPrice: 80,
          estimatedMonthlySavings: 30,
        ),
      );
      expect(find.text('You may be overpaying'), findsOneWidget);
      expect(find.textContaining(r'$30/mo'), findsOneWidget);
      expect(find.textContaining(r'$360/yr'), findsOneWidget);
    });

    testWidgets('shows right-sized banner when tiers match', (tester) async {
      await _pumpResults(
        tester,
        savings: const SavingsEstimate(
          recommendedDownloadMbps: 300,
          currentDownloadMbps: 300,
          currentMonthlyPrice: 60,
          estimatedMonthlySavings: 0,
        ),
      );
      expect(find.text('Your plan looks right-sized'), findsOneWidget);
    });

    testWidgets('shows upgrade notice when recommendation is faster', (tester) async {
      await _pumpResults(
        tester,
        savings: const SavingsEstimate(
          recommendedDownloadMbps: 500,
          currentDownloadMbps: 100,
          currentMonthlyPrice: 50,
          estimatedMonthlySavings: 0,
          needsUpgrade: true,
        ),
      );
      expect(find.text('Your current plan may be undersized'), findsOneWidget);
    });

    testWidgets('shows upload caveat for a matched tier with unverified upload', (tester) async {
      await _pumpResults(
        tester,
        savings: const SavingsEstimate(
          recommendedDownloadMbps: 300,
          currentDownloadMbps: 300,
          currentMonthlyPrice: 60,
          estimatedMonthlySavings: 0,
          matchedTierUploadUnverified: true,
        ),
      );
      expect(find.textContaining('check your upload'), findsOneWidget);
      expect(find.text('Your plan looks right-sized'), findsNothing);
    });

    testWidgets('shows upload caveat instead of right-sized when downgrade is blocked', (tester) async {
      await _pumpResults(
        tester,
        savings: const SavingsEstimate(
          recommendedDownloadMbps: 300,
          currentDownloadMbps: 1000,
          currentMonthlyPrice: 80,
          estimatedMonthlySavings: 0,
          downgradeBlockedByUpload: true,
        ),
      );
      expect(find.text('Check upload speed before downsizing'), findsOneWidget);
      expect(find.text('Your plan looks right-sized'), findsNothing);
    });

    testWidgets('shows an upload warning instead of savings when measured upload is short', (tester) async {
      await _pumpResults(
        tester,
        savings: const SavingsEstimate(
          recommendedDownloadMbps: 300,
          currentDownloadMbps: 1000,
          currentMonthlyPrice: 80,
          estimatedMonthlySavings: 0,
          measuredUploadShortfall: true,
        ),
      );
      expect(find.text('Your upload is below what your household needs'), findsOneWidget);
      expect(find.text('You may be overpaying'), findsNothing);
    });

    testWidgets('shows a no-dollar higher-plan banner when the price was omitted', (tester) async {
      await _pumpResults(
        tester,
        savings: const SavingsEstimate(
          recommendedDownloadMbps: 300,
          currentDownloadMbps: 1000,
          currentMonthlyPrice: null,
          estimatedMonthlySavings: 0,
          isAboveRecommendedTier: true,
        ),
      );
      expect(find.text('You may be on a larger plan than you need'), findsOneWidget);
      expect(find.text('You may be overpaying'), findsNothing);
    });
  });

  group('ResultsStep calibration note', () {
    testWidgets('frames a below-recommendation test as a hint, not a diagnosis', (tester) async {
      await _pumpResults(tester, measuredDownloadMbps: 120);
      expect(find.textContaining('not a diagnosis'), findsOneWidget);
      expect(find.textContaining('Wi-Fi'), findsOneWidget);
    });

    testWidgets('confirms the line already meets the recommendation', (tester) async {
      await _pumpResults(tester, measuredDownloadMbps: 400);
      expect(find.textContaining('at or above what your household needs'), findsOneWidget);
    });
  });

  group('ResultsStep assumptions card', () {
    testWidgets('expands to list documented assumptions', (tester) async {
      await _pumpResults(tester);
      expect(find.text('Why these numbers?'), findsOneWidget);
      expect(find.textContaining('4K stream: 25 Mbps'), findsNothing);
      await tester.tap(find.text('Why these numbers?'));
      await tester.pumpAndSettle();
      expect(find.textContaining('4K stream: 25 Mbps'), findsOneWidget);
      expect(find.textContaining('30% headroom'), findsOneWidget);
    });
  });

  group('CurrentPlanCard', () {
    testWidgets('reports tier and price changes', (tester) async {
      int? tier;
      double? price;
      await tester.binding.setSurfaceSize(const Size(900, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CurrentPlanCard(
                currentTierMbps: tier,
                currentMonthlyPrice: price,
                onTierChanged: (v) => tier = v,
                onPriceChanged: (v) => price = v,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        '75',
      );
      await tester.pumpAndSettle();
      expect(price, 75);

      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(price, isNull);
      expect(tier, isNull);
    });

    testWidgets('rejects non-finite prices', (tester) async {
      double? price;
      await tester.binding.setSurfaceSize(const Size(900, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CurrentPlanCard(
                currentTierMbps: null,
                currentMonthlyPrice: null,
                onTierChanged: (_) {},
                onPriceChanged: (v) => price = v,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final invalid in ['NaN', 'Infinity', '-Infinity']) {
        await tester.enterText(find.byType(TextField), invalid);
        await tester.pumpAndSettle();
        expect(price, isNull, reason: 'price accepted for $invalid');
      }
    });
  });

  group('export service savings', () {
    test('share text includes the savings line when provided', () {
      const savings = SavingsEstimate(
        recommendedDownloadMbps: 300,
        currentDownloadMbps: 1000,
        currentMonthlyPrice: 80,
        estimatedMonthlySavings: 30,
      );
      final text = buildShareText(_rec(), _scenario(), savings: savings);
      expect(text, contains(r'$30/mo'));
      expect(text, contains(r'$360/yr'));
    });

    test('share text omits the savings line when not provided', () {
      final text = buildShareText(_rec(), _scenario());
      expect(text, isNot(contains('Estimated savings')));
    });

    test('savingsSummaryLine describes right-sized plans', () {
      const savings = SavingsEstimate(
        recommendedDownloadMbps: 300,
        currentDownloadMbps: 300,
        currentMonthlyPrice: 60,
        estimatedMonthlySavings: 0,
      );
      expect(savingsSummaryLine(savings), contains('right-sized'));
    });

    test('savingsSummaryLine qualifies a blocked downgrade', () {
      const savings = SavingsEstimate(
        recommendedDownloadMbps: 300,
        currentDownloadMbps: 1000,
        currentMonthlyPrice: 80,
        estimatedMonthlySavings: 0,
        downgradeBlockedByUpload: true,
      );
      final line = savingsSummaryLine(savings)!;
      expect(line, contains('verify the upload speed'));
      expect(line, isNot(contains('Estimated savings')));
    });

    test('savingsSummaryLine flags a measured upload shortfall', () {
      const savings = SavingsEstimate(
        recommendedDownloadMbps: 300,
        currentDownloadMbps: 1000,
        currentMonthlyPrice: 80,
        estimatedMonthlySavings: 0,
        measuredUploadShortfall: true,
      );
      final line = savingsSummaryLine(savings)!;
      expect(line, contains('below what your household needs'));
      expect(line, isNot(contains('Estimated savings')));
    });

    test('savingsSummaryLine flags a higher plan without a price', () {
      const savings = SavingsEstimate(
        recommendedDownloadMbps: 300,
        currentDownloadMbps: 1000,
        currentMonthlyPrice: null,
        estimatedMonthlySavings: 0,
        isAboveRecommendedTier: true,
      );
      final line = savingsSummaryLine(savings)!;
      expect(line, contains('above the ~300 Mbps tier'));
      expect(line, isNot(contains('Estimated savings')));
    });

    test('pdf generation succeeds with a savings estimate', () async {
      const savings = SavingsEstimate(
        recommendedDownloadMbps: 300,
        currentDownloadMbps: 1000,
        currentMonthlyPrice: 80,
        estimatedMonthlySavings: 30,
      );
      final bytes = await generateResultPdf(_rec(), _scenario(), savings: savings);
      expect(bytes.length, greaterThan(0));
    });
  });
}