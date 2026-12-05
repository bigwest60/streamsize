import 'package:streamsize_core/streamsize_core.dart';
import 'package:test/test.dart';

HouseholdScenario scenario({
  List<DetectedDevice> devices = const [],
  int streams4k = 2,
  int streamsHd = 2,
  int videoCalls = 1,
  int remoteWorkers = 1,
  int gamers = 1,
  bool cloudBackup = true,
  int cameras = 2,
  LargeDownloadHabit habit = LargeDownloadHabit.weekly,
  HomeProfile homeProfile = HomeProfile.medium,
}) {
  return HouseholdScenario(
    homeProfile: homeProfile,
    devices: devices,
    simultaneous4kStreams: streams4k,
    simultaneousHdStreams: streamsHd,
    simultaneousVideoCalls: videoCalls,
    remoteWorkers: remoteWorkers,
    onlineGamers: gamers,
    cloudBackupEnabled: cloudBackup,
    securityCameraCount: cameras,
    largeDownloadHabit: habit,
  );
}

const _kHighConfidenceTv = DetectedDevice(
  displayName: 'Living Room Apple TV',
  category: DeviceCategory.tv,
  confidence: ConfidenceScore.high,
  connection: ConnectionType.wifi,
);

void main() {
  group('BandwidthAssumptions', () {
    test('defaults match the documented model constants', () {
      const a = BandwidthAssumptions();
      expect(a.stream4kDownloadMbps, 25);
      expect(a.streamHdDownloadMbps, 8);
      expect(a.videoCallDownloadMbps, 6);
      expect(a.videoCallUploadMbps, 4);
      expect(a.remoteWorkerDownloadMbps, 10);
      expect(a.remoteWorkerUploadMbps, 5);
      expect(a.gamerDownloadMbps, 3);
      expect(a.cloudBackupUploadMbps, 20);
      expect(a.nasUploadMbps, 5);
      expect(a.headroomFactor, 1.3);
      expect(BandwidthAssumptions.downloadTiers, [100, 300, 500, 1000, 2000, 5000, 10000]);
      expect(BandwidthAssumptions.uploadTiers, [20, 50, 100, 200, 500, 1000]);
    });

    test('explainAll returns one line per assumption group', () {
      expect(BandwidthAssumptions.explainAll(), isNotEmpty);
      expect(BandwidthAssumptions.explainAll().join('\n'), contains('4K stream'));
    });

    test('custom assumptions change the recommendation', () {
      final engine = RecommendationEngine(
        assumptions: const BandwidthAssumptions(headroomFactor: 1.0),
      );
      final light = scenario(
        streams4k: 0,
        streamsHd: 0,
        videoCalls: 0,
        remoteWorkers: 0,
        gamers: 0,
        cloudBackup: false,
        cameras: 0,
        habit: LargeDownloadHabit.rarely,
        homeProfile: HomeProfile.small,
      );
      final rec = engine.buildRecommendation(light);
      // small profile baseline 10 Mbps with no headroom still lands on 100.
      expect(rec.downloadMbps, 100);
    });
  });

  group('estimateSavings', () {
    const engine = RecommendationEngine();

    // A household whose upload demand fits comfortably in the 300 Mbps
    // tier's paired upload capacity (50 Mbps): no cloud backup, no cameras,
    // no calls or remote workers. Recommends 300 Mbps download.
    HouseholdScenario lowUploadScenario() => scenario(
          streams4k: 2,
          streamsHd: 2,
          videoCalls: 0,
          remoteWorkers: 0,
          gamers: 1,
          cloudBackup: false,
          cameras: 0,
        );

    test('estimates savings when current plan is two tiers above recommendation', () {
      // Low-upload medium household recommends 300 Mbps.
      final rec = engine.buildRecommendation(lowUploadScenario());
      expect(rec.downloadMbps, 300);

      final savings = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 1000, monthlyPrice: 80),
      );
      expect(savings.isOverpaying, isTrue);
      expect(savings.downgradeBlockedByUpload, isFalse);
      // 1000 -> 500 -> 300 = 2 tier steps x $15 = $30/mo.
      expect(savings.estimatedMonthlySavings, 30);
      expect(savings.estimatedAnnualSavings, 360);
      expect(savings.needsUpgrade, isFalse);
    });

    test('does not claim savings when the cheaper tier cannot cover upload demand', () {
      // The default scenario needs ~64 Mbps upload (backup + cameras +
      // calls) with headroom, but the 300 Mbps tier only pairs with
      // 50 Mbps upload. Downsizing could strand the household's uploads,
      // so no saving may be claimed even though the download tiers differ.
      final rec = engine.buildRecommendation(scenario());
      expect(rec.downloadMbps, 300);

      final savings = engine.estimateSavings(
        scenario(),
        const CurrentPlan(downloadMbps: 1000, monthlyPrice: 80),
      );
      expect(savings.estimatedMonthlySavings, 0);
      expect(savings.isOverpaying, isFalse);
      // The blocked-downgrade state must be distinguishable from a plan
      // that is genuinely right-sized.
      expect(savings.downgradeBlockedByUpload, isTrue);
    });

    test('maps arbitrary advertised speeds onto the tier ladder', () {
      // 940 Mbps advertises as the 1000 Mbps tier.
      final savings = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 940, monthlyPrice: 80),
      );
      expect(savings.estimatedMonthlySavings, 30);
    });

    test('no savings when current plan matches the recommendation', () {
      final savings = engine.estimateSavings(
        scenario(),
        const CurrentPlan(downloadMbps: 300, monthlyPrice: 60),
      );
      expect(savings.isOverpaying, isFalse);
      expect(savings.estimatedMonthlySavings, 0);
      expect(savings.needsUpgrade, isFalse);
    });

    test('flags an upgrade when the recommendation exceeds the current plan', () {
      final savings = engine.estimateSavings(
        scenario(),
        const CurrentPlan(downloadMbps: 100, monthlyPrice: 50),
      );
      expect(savings.isOverpaying, isFalse);
      expect(savings.needsUpgrade, isTrue);
      expect(savings.estimatedMonthlySavings, 0);
    });

    test('does not flag an upgrade for a same-tier non-round speed', () {
      // 940 Mbps sits on the 1000 Mbps tier: it must not be called
      // undersized against a 1000 Mbps recommendation.
      final heavy = scenario(
        streams4k: 8,
        streamsHd: 8,
        videoCalls: 4,
        remoteWorkers: 3,
        gamers: 2,
        habit: LargeDownloadHabit.daily,
        homeProfile: HomeProfile.large,
      );
      final rec = engine.buildRecommendation(heavy);
      expect(rec.downloadMbps, 1000);

      final savings = engine.estimateSavings(
        heavy,
        const CurrentPlan(downloadMbps: 940, monthlyPrice: 70),
      );
      expect(savings.needsUpgrade, isFalse);
      expect(savings.isOverpaying, isFalse);
      expect(savings.estimatedMonthlySavings, 0);
    });

    test('flags a genuinely slower plan below the modeled demand', () {
      // One 4K stream + medium-home baseline peaks around 65 Mbps with
      // headroom, so a real 50 Mbps plan is undersized — it is not
      // silently rounded up to the 100 Mbps tier.
      final slower = scenario(
        streams4k: 1,
        streamsHd: 0,
        videoCalls: 0,
        remoteWorkers: 0,
        gamers: 0,
        cloudBackup: false,
        cameras: 0,
        habit: LargeDownloadHabit.rarely,
      );
      final rec = engine.buildRecommendation(slower);
      expect(rec.downloadMbps, 100);

      final savings = engine.estimateSavings(
        slower,
        const CurrentPlan(downloadMbps: 50, monthlyPrice: 40),
      );
      expect(savings.needsUpgrade, isTrue);
      expect(savings.isOverpaying, isFalse);
    });

    test('does not flag an intermediate plan that covers the modeled demand', () {
      // lowUploadScenario peaks around 155 Mbps with headroom; a 200 Mbps
      // plan covers that even though the purchasable tier is 300.
      final covering = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 200, monthlyPrice: 55),
      );
      expect(covering.needsUpgrade, isFalse);

      // A 100 Mbps plan does *not* cover the same demand.
      final short = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 100, monthlyPrice: 45),
      );
      expect(short.needsUpgrade, isTrue);
    });

    test('flags matched-tier plans whose upload demand exceeds tier capacity', () {
      // Default scenario needs ~64 Mbps upload but the 300 Mbps tier only
      // pairs with 50: a matched 300 Mbps plan cannot be declared fully
      // right-sized without an upload caveat.
      final savings = engine.estimateSavings(
        scenario(),
        const CurrentPlan(downloadMbps: 300, monthlyPrice: 60),
      );
      expect(savings.isOverpaying, isFalse);
      expect(savings.needsUpgrade, isFalse);
      expect(savings.matchedTierUploadUnverified, isTrue);
    });

    test('matched-tier plans with comfortable upload are fully right-sized', () {
      final savings = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 300, monthlyPrice: 60),
      );
      expect(savings.isOverpaying, isFalse);
      expect(savings.needsUpgrade, isFalse);
      expect(savings.matchedTierUploadUnverified, isFalse);
    });

    test('a measured upload speed establishes adequacy for a matched tier', () {
      // The default scenario needs ~64 Mbps upload with headroom; a
      // measured 100 Mbps upload establishes adequacy, so no caveat.
      final measured = engine.estimateSavings(
        scenario(),
        const CurrentPlan(downloadMbps: 300, monthlyPrice: 60),
        measuredUploadMbps: 100,
      );
      expect(measured.matchedTierUploadUnverified, isFalse);
    });

    test('an insufficient measured upload keeps the matched-tier caveat', () {
      final measured = engine.estimateSavings(
        scenario(),
        const CurrentPlan(downloadMbps: 300, monthlyPrice: 60),
        measuredUploadMbps: 20,
      );
      expect(measured.matchedTierUploadUnverified, isTrue);
    });

    test('insufficient measured upload fires the caveat without declared drivers', () {
      // lowUploadScenario declares no upload drivers, but a measured 5 Mbps
      // upload is below its modeled ~13 Mbps demand: direct evidence of
      // insufficiency must not be ignored.
      final insufficient = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 300, monthlyPrice: 60),
        measuredUploadMbps: 5,
      );
      expect(insufficient.matchedTierUploadUnverified, isTrue);

      final sufficient = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 300, monthlyPrice: 60),
        measuredUploadMbps: 20,
      );
      expect(sufficient.matchedTierUploadUnverified, isFalse);
    });

    test('withholds savings when a measured upload shortfall blocks downsizing', () {
      // lowUploadScenario recommends 300 with only ~13 Mbps upload demand
      // (under the tier's 50 Mbps assumed capacity, so the downgrade is not
      // blocked by the *assumed* pairing). A 1000 Mbps plan is two tiers up,
      // but a measured 5 Mbps upload is below demand: withhold the savings
      // claim — the connection already fails its upload requirement.
      final savings = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 1000, monthlyPrice: 80),
        measuredUploadMbps: 5,
      );
      expect(savings.measuredUploadShortfall, isTrue);
      expect(savings.downgradeBlockedByUpload, isFalse);
      expect(savings.estimatedMonthlySavings, 0);
      expect(savings.isOverpaying, isFalse);
    });

    test('still claims savings when measured upload covers demand', () {
      final savings = engine.estimateSavings(
        lowUploadScenario(),
        const CurrentPlan(downloadMbps: 1000, monthlyPrice: 80),
        measuredUploadMbps: 20,
      );
      expect(savings.measuredUploadShortfall, isFalse);
      expect(savings.estimatedMonthlySavings, 30);
      expect(savings.isOverpaying, isTrue);
    });

    test('compares tiers without a price, suppressing only the dollar estimate', () {
      // A speed-only answer (no monthly price) still gets a comparison: the
      // tier signal is set, the dollar estimate is suppressed.
      final savings = engine.estimateSavings(
        scenario(),
        const CurrentPlan(downloadMbps: 1000),
      );
      expect(savings.currentMonthlyPrice, isNull);
      expect(savings.isAboveRecommendedTier, isTrue);
      expect(savings.estimatedMonthlySavings, 0);
      expect(savings.isOverpaying, isFalse);
    });

    test('flags an undersized plan without needing a price', () {
      final savings = engine.estimateSavings(
        scenario(),
        const CurrentPlan(downloadMbps: 50),
      );
      expect(savings.needsUpgrade, isTrue);
      expect(savings.isAboveRecommendedTier, isFalse);
      expect(savings.estimatedMonthlySavings, 0);
    });

    test('detected cameras count as upload drivers even when undeclared', () {
      // A camera discovered on the network (or added manually) with the
      // declared camera counter left at zero still creates upload demand.
      final detectedCamera = scenario(
        devices: const [
          DetectedDevice(
            displayName: 'BackyardCam',
            category: DeviceCategory.camera,
            confidence: ConfidenceScore.high,
            connection: ConnectionType.wifi,
          ),
        ],
        streams4k: 0,
        streamsHd: 0,
        videoCalls: 0,
        remoteWorkers: 0,
        gamers: 0,
        cloudBackup: false,
        cameras: 0,
        habit: LargeDownloadHabit.rarely,
      );
      final rec = engine.buildRecommendation(detectedCamera);
      // One camera + medium-home baseline lands on the 100 Mbps tier.
      expect(rec.downloadMbps, 100);
      final savings = engine.estimateSavings(
        detectedCamera,
        const CurrentPlan(downloadMbps: 100, monthlyPrice: 50),
      );
      expect(savings.matchedTierUploadUnverified, isTrue);
    });

    test('savings are capped at the current monthly price', () {
      // Heavy household recommends gigabit; current plan is 2000 Mbps but
      // priced implausibly low: savings can never exceed the price paid.
      final heavy = scenario(
        streams4k: 4,
        streamsHd: 4,
        videoCalls: 3,
        remoteWorkers: 2,
        gamers: 2,
        habit: LargeDownloadHabit.daily,
        homeProfile: HomeProfile.large,
      );
      final savings = engine.estimateSavings(
        heavy,
        const CurrentPlan(downloadMbps: 2000, monthlyPrice: 10),
      );
      expect(savings.estimatedMonthlySavings, lessThanOrEqualTo(10));
    });
  });

  group('measured speed calibration', () {
    const engine = RecommendationEngine();

    test('measured speed adds a reason', () {
      final rec = engine.buildRecommendation(
        scenario(devices: const [_kHighConfidenceTv]),
        measuredDownloadMbps: 243.7,
      );
      expect(rec.reasons.first, contains('Measured ~244 Mbps'));
    });

    test('measured speed promotes a device-backed estimate to high confidence', () {
      final without = engine.buildRecommendation(scenario(devices: const [_kHighConfidenceTv]));
      final withMeasure = engine.buildRecommendation(
        scenario(devices: const [_kHighConfidenceTv]),
        measuredDownloadMbps: 240,
      );
      expect(without.confidence, ConfidenceScore.medium);
      expect(withMeasure.confidence, ConfidenceScore.high);
    });

    test('measured speed alone does not manufacture high confidence', () {
      // No devices and no explicit usage: measurement still leaves the
      // estimate rough (nothing to corroborate).
      final empty = scenario(
        streams4k: 0,
        streamsHd: 0,
        videoCalls: 0,
        remoteWorkers: 0,
        gamers: 0,
        cloudBackup: false,
        cameras: 0,
        habit: LargeDownloadHabit.rarely,
      );
      final rec = engine.buildRecommendation(empty, measuredDownloadMbps: 500);
      expect(rec.confidence, isNot(ConfidenceScore.high));
    });

    test('a single device with no usage does not promote on measurement alone', () {
      // Throughput says nothing about demand: one device and no declared
      // activity stays at medium even with a speed test.
      final minimal = scenario(
        devices: const [_kHighConfidenceTv],
        streams4k: 0,
        streamsHd: 0,
        videoCalls: 0,
        remoteWorkers: 0,
        gamers: 0,
        cloudBackup: false,
        cameras: 0,
        habit: LargeDownloadHabit.rarely,
      );
      final rec = engine.buildRecommendation(minimal, measuredDownloadMbps: 500);
      expect(rec.confidence, ConfidenceScore.medium);
    });

    test('two devices plus a measurement promote to high confidence', () {
      final twoDevices = scenario(
        devices: const [_kHighConfidenceTv, _kHighConfidenceTv],
        streams4k: 0,
        streamsHd: 0,
        videoCalls: 0,
        remoteWorkers: 0,
        gamers: 0,
        cloudBackup: false,
        cameras: 0,
        habit: LargeDownloadHabit.rarely,
      );
      final rec = engine.buildRecommendation(twoDevices, measuredDownloadMbps: 500);
      expect(rec.confidence, ConfidenceScore.high);
    });

    test('unknown-category discoveries are not evidence for promotion', () {
      // Two unclassified devices say nothing about what the home runs, so
      // a measurement must not promote them to high confidence.
      final unknownDevices = scenario(
        devices: const [
          DetectedDevice(
            displayName: 'Mirror',
            category: DeviceCategory.unknown,
            confidence: ConfidenceScore.low,
            connection: ConnectionType.wifi,
          ),
          DetectedDevice(
            displayName: 'Bridge',
            category: DeviceCategory.unknown,
            confidence: ConfidenceScore.low,
            connection: ConnectionType.wifi,
          ),
        ],
        streams4k: 0,
        streamsHd: 0,
        videoCalls: 0,
        remoteWorkers: 0,
        gamers: 0,
        cloudBackup: false,
        cameras: 0,
        habit: LargeDownloadHabit.rarely,
      );
      final rec = engine.buildRecommendation(unknownDevices, measuredDownloadMbps: 500);
      expect(rec.confidence, isNot(ConfidenceScore.high));
    });

    test('zero or negative measured speeds are ignored', () {
      final rec = engine.buildRecommendation(
        scenario(devices: const [_kHighConfidenceTv]),
        measuredDownloadMbps: 0,
      );
      expect(rec.reasons.any((r) => r.contains('Measured')), isFalse);
    });
  });
}