import 'bandwidth_assumptions.dart';
import 'models.dart';

/// Transparent, rules-based plan recommendation engine.
///
/// All numeric constants live in [BandwidthAssumptions] so the model stays
/// auditable; no magic numbers appear inside the calculations below.
class RecommendationEngine {
  const RecommendationEngine({this.assumptions = const BandwidthAssumptions()});

  final BandwidthAssumptions assumptions;

  /// Builds the plan recommendation for [scenario].
  ///
  /// When [measuredDownloadMbps] is provided (e.g. from an in-app speed
  /// test), it is treated as strong evidence about the user's actual line:
  /// it is surfaced as a reason and raises the recommendation confidence,
  /// because a measurement beats a declaration.
  PlanRecommendation buildRecommendation(
    HouseholdScenario scenario, {
    double? measuredDownloadMbps,
  }) {
    final detectedCounts = <DeviceCategory, int>{};
    final maxConfidenceByCategory = <DeviceCategory, ConfidenceScore>{};
    for (final device in scenario.devices) {
      if (device.category == DeviceCategory.unknown) continue;
      detectedCounts.update(device.category, (value) => value + 1, ifAbsent: () => 1);
      final existing = maxConfidenceByCategory[device.category];
      if (existing == null || device.confidence.index > existing.index) {
        maxConfidenceByCategory[device.category] = device.confidence;
      }
    }

    final downloadDemand =
        _downloadDemandMbps(scenario, detectedCounts, maxConfidenceByCategory);

    final uploadDemand = _uploadDemandMbps(scenario, detectedCounts);

    final normalizedDownload = _normalizeDownload(_withHeadroom(downloadDemand));
    final normalizedUpload = _normalizeUpload(_withHeadroom(uploadDemand));

    final hasMeasuredSpeed = measuredDownloadMbps != null && measuredDownloadMbps > 0;
    final reasons = _buildReasons(scenario, detectedCounts, maxConfidenceByCategory);
    if (measuredDownloadMbps != null && measuredDownloadMbps > 0) {
      reasons.insert(
        0,
        'Measured ~${measuredDownloadMbps.round()} Mbps on your current connection '
        '(speed test — stronger evidence than device counts alone)',
      );
    }

    return PlanRecommendation(
      downloadMbps: normalizedDownload,
      uploadMbps: normalizedUpload,
      planLabel: '${normalizedDownload}/${normalizedUpload}',
      summary: _summary(normalizedDownload, normalizedUpload),
      reasons: reasons,
      confidence: _confidenceFor(scenario, hasMeasuredSpeed: hasMeasuredSpeed),
    );
  }

  /// Estimates the financial impact of moving from [currentPlan] to the
  /// recommended tier.
  ///
  /// Savings use [BandwidthAssumptions.typicalMonthlyPriceDeltaPerTierStep]
  /// per tier step between the two tiers and are capped at the user's
  /// current monthly price, so the estimate can never exceed what they pay.
  ///
  /// A downsizing saving is only claimed when the recommended (cheaper)
  /// download tier's paired upload capacity still covers the household's
  /// upload demand: many asymmetric plans pair lower download tiers with
  /// much lower upload, so a download-only comparison could otherwise
  /// recommend a plan that cannot support cameras, calls, or backups.
  SavingsEstimate estimateSavings(
    HouseholdScenario scenario,
    CurrentPlan currentPlan, {
    double? measuredDownloadMbps,
    double? measuredUploadMbps,
  }) {
    final recommendation =
        buildRecommendation(scenario, measuredDownloadMbps: measuredDownloadMbps);
    final currentTier = _tierIndexFor(BandwidthAssumptions.downloadTiers, currentPlan.downloadMbps);
    final recommendedTier =
        _tierIndexFor(BandwidthAssumptions.downloadTiers, recommendation.downloadMbps);
    final stepsDown = currentTier - recommendedTier;
    final requiredUpload = _withHeadroom(
      _uploadDemandMbps(scenario, _detectedCountsOf(scenario)),
    );
    final recommendedUploadCapacity = _uploadCapacityForDownloadTier(recommendedTier);
    // The ladder's upload pairing is an assumption about typical ISP plans,
    // not a fact about any specific offer: a real 300 Mbps plan may pair
    // with far less upload. When the gate blocks a downgrade we surface
    // that instead of claiming either savings or a right-sized plan, so the
    // user knows to verify a cheaper plan's upload before switching.
    final uploadBlocksDownsize =
        stepsDown > 0 && recommendedUploadCapacity < requiredUpload;
    // Undersizing is judged against the *modeled demand* (pre-tier), not
    // the rounded-up tier: a 200 Mbps plan whose household peaks at 155
    // Mbps covers the demand and must not be flagged just because the
    // purchasable tier is 300. Near-equivalence still applies: a plan
    // within 10% of the recommended tier's nominal speed (940 Mbps is the
    // gigabit tier) is not flagged as undersized against it.
    final requiredDownload = _downloadDemandWithHeadroomMbps(scenario);
    final recommendedNominal = BandwidthAssumptions.downloadTiers[recommendedTier];
    final currentIsNearEquivalent = currentPlan.downloadMbps >=
        recommendedNominal * (1 - assumptions.advertisedSpeedEquivalenceTolerance);
    final needsUpgrade = currentPlan.downloadMbps < requiredDownload &&
        !currentIsNearEquivalent;
    // An assumed tier pairing is not proof of upload adequacy: the user's
    // actual upload speed is never collected, and a real 300 Mbps plan may
    // pair with 10 Mbps upload. A matched-tier plan therefore carries an
    // upload caveat whenever the household declares upload drivers
    // (cameras, calls, backups, NAS, remote work) *unless* a measured
    // upload speed establishes adequacy.
    final detectedCameraCount =
        scenario.devices.where((d) => d.category == DeviceCategory.camera).length;
    final hasDeclaredUploadDrivers = scenario.simultaneousVideoCalls > 0 ||
        scenario.remoteWorkers > 0 ||
        scenario.securityCameraCount > 0 ||
        detectedCameraCount > 0 ||
        scenario.cloudBackupEnabled ||
        (_detectedCountsOf(scenario)[DeviceCategory.nas] ?? 0) > 0;
    final uploadEstablishedByMeasurement = measuredUploadMbps != null &&
        measuredUploadMbps > 0 &&
        measuredUploadMbps >= requiredUpload;
    // Direct evidence of insufficient upload stands on its own: if a speed
    // test measured less than the modeled upload demand, the caveat fires
    // even when no upload drivers were declared.
    final measuredUploadInsufficient = measuredUploadMbps != null &&
        measuredUploadMbps > 0 &&
        measuredUploadMbps < requiredUpload;
    final matchedTierUploadUnverified = stepsDown == 0 &&
        !needsUpgrade &&
        (hasDeclaredUploadDrivers || measuredUploadInsufficient) &&
        !uploadEstablishedByMeasurement;
    // P1: a measured upload below demand means the connection *already*
    // fails its upload requirement. Withhold the savings claim in that case
    // — "downsize and save" would be misleading when upload is the real
    // problem — and let the UI surface an upload warning instead.
    final measuredUploadShortfall = stepsDown > 0 && measuredUploadInsufficient;
    var monthlySavings = 0.0;
    final price = currentPlan.monthlyPrice;
    // The monetary estimate needs a price; the tier-sizing signals above do
    // not, so a speed-only answer still gets a comparison (just no $ figure).
    if (stepsDown > 0 &&
        !uploadBlocksDownsize &&
        !measuredUploadShortfall &&
        price != null) {
      monthlySavings = stepsDown * assumptions.typicalMonthlyPriceDeltaPerTierStep;
      if (monthlySavings > price) {
        monthlySavings = price;
      }
    }
    return SavingsEstimate(
      recommendedDownloadMbps: recommendation.downloadMbps,
      currentDownloadMbps: currentPlan.downloadMbps,
      currentMonthlyPrice: currentPlan.monthlyPrice,
      estimatedMonthlySavings: monthlySavings,
      downgradeBlockedByUpload: uploadBlocksDownsize,
      needsUpgrade: needsUpgrade,
      matchedTierUploadUnverified: matchedTierUploadUnverified,
      measuredUploadShortfall: measuredUploadShortfall,
      isAboveRecommendedTier: stepsDown > 0,
    );
  }

  /// Upload demand of the household, in Mbps before headroom.
  int _uploadDemandMbps(HouseholdScenario scenario, Map<DeviceCategory, int> detectedCounts) {
    final a = assumptions;
    return (scenario.simultaneousVideoCalls * a.videoCallUploadMbps) +
        (scenario.remoteWorkers * a.remoteWorkerUploadMbps) +
        _cameraUploadLoad(scenario.devices, scenario.securityCameraCount) +
        (scenario.cloudBackupEnabled ? a.cloudBackupUploadMbps : 0) +
        (detectedCounts[DeviceCategory.nas] ?? 0) * a.nasUploadMbps +
        a.homeProfileUploadMbps(scenario.homeProfile);
  }

  /// Counts of detected devices per category (unknown devices excluded).
  static Map<DeviceCategory, int> _detectedCountsOf(HouseholdScenario scenario) {
    final counts = <DeviceCategory, int>{};
    for (final device in scenario.devices) {
      if (device.category == DeviceCategory.unknown) continue;
      counts.update(device.category, (value) => value + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  /// Raw modeled download demand (Mbps) before headroom or tier rounding.
  ///
  /// Single source of truth shared by [buildRecommendation] and
  /// [estimateSavings] so the undersizing check compares a household's
  /// actual demand, not the rounded-up purchasable tier.
  int _downloadDemandMbps(
    HouseholdScenario scenario,
    Map<DeviceCategory, int> detectedCounts,
    Map<DeviceCategory, ConfidenceScore> maxConfidenceByCategory,
  ) {
    final a = assumptions;
    return (scenario.simultaneous4kStreams * a.stream4kDownloadMbps) +
        (scenario.simultaneousHdStreams * a.streamHdDownloadMbps) +
        (scenario.simultaneousVideoCalls * a.videoCallDownloadMbps) +
        (scenario.remoteWorkers * a.remoteWorkerDownloadMbps) +
        (scenario.onlineGamers * a.gamerDownloadMbps) +
        _downloadHabitLoad(scenario.largeDownloadHabit) +
        _deviceBaselineDownloadWeighted(maxConfidenceByCategory, detectedCounts) +
        a.homeProfileDownloadMbps(scenario.homeProfile) +
        a.concurrencyOverheadMbps(
          streams4k: scenario.simultaneous4kStreams,
          streamsHd: scenario.simultaneousHdStreams,
          videoCalls: scenario.simultaneousVideoCalls,
          remoteWorkers: scenario.remoteWorkers,
          gamers: scenario.onlineGamers,
        );
  }

  /// Modeled download demand with headroom applied but *before* rounding to
  /// a purchasable tier. This is the speed a household actually peaks at.
  int _downloadDemandWithHeadroomMbps(HouseholdScenario scenario) {
    final detectedCounts = <DeviceCategory, int>{};
    final maxConfidenceByCategory = <DeviceCategory, ConfidenceScore>{};
    for (final device in scenario.devices) {
      if (device.category == DeviceCategory.unknown) continue;
      detectedCounts.update(device.category, (value) => value + 1, ifAbsent: () => 1);
      final existing = maxConfidenceByCategory[device.category];
      if (existing == null || device.confidence.index > existing.index) {
        maxConfidenceByCategory[device.category] = device.confidence;
      }
    }
    return _withHeadroom(
      _downloadDemandMbps(scenario, detectedCounts, maxConfidenceByCategory),
    );
  }

  /// Upload capacity paired with a download-tier ladder index. The upload
  /// ladder is one rung shorter, so the top download tiers share the top
  /// upload tier.
  static int _uploadCapacityForDownloadTier(int downloadTierIndex) {
    const uploads = BandwidthAssumptions.uploadTiers;
    final index =
        downloadTierIndex < uploads.length ? downloadTierIndex : uploads.length - 1;
    return uploads[index];
  }

  /// Maps an arbitrary advertised speed to its position in the tier ladder
  /// (e.g. 940 Mbps advertises as the 1000 Mbps tier).
  static int _tierIndexFor(List<int> tiers, int mbps) {
    final index = tiers.indexWhere((tier) => mbps <= tier);
    return index < 0 ? tiers.length - 1 : index;
  }

  int _deviceBaselineDownloadWeighted(
    Map<DeviceCategory, ConfidenceScore> maxConfidenceByCategory,
    Map<DeviceCategory, int> counts,
  ) {
    int total = 0;
    for (final entry in counts.entries) {
      final category = entry.key;
      final count = entry.value;
      final profile = category.bandwidthProfile;
      final confidence = maxConfidenceByCategory[category] ?? ConfidenceScore.medium;
      total += profile.mbpsForConfidence(confidence) * count;
    }
    return total;
  }

  int _downloadHabitLoad(LargeDownloadHabit habit) {
    switch (habit) {
      case LargeDownloadHabit.rarely:
        return 0;
      case LargeDownloadHabit.weekly:
        return assumptions.largeDownloadWeeklyMbps;
      case LargeDownloadHabit.daily:
        return assumptions.largeDownloadDailyMbps;
    }
  }

  int _cameraUploadLoad(List<DetectedDevice> devices, int declaredCount) {
    final cameraDevices = devices.where((d) => d.category == DeviceCategory.camera).toList();
    final detectedCameras = cameraDevices.length;
    final totalCameras = detectedCameras > declaredCount ? detectedCameras : declaredCount;
    if (totalCameras == 0) return 0;
    final profile = DeviceCategory.camera.bandwidthProfile;
    // Best detected camera confidence for detected cameras; medium for declared-only
    final detectedConfidence = cameraDevices.isEmpty
        ? ConfidenceScore.medium
        : cameraDevices.fold<ConfidenceScore>(
            cameraDevices.first.confidence, (best, d) =>
                d.confidence.index > best.index ? d.confidence : best);
    final declaredOnlyCount = declaredCount > detectedCameras ? declaredCount - detectedCameras : 0;
    return (profile.mbpsForConfidence(detectedConfidence) * detectedCameras) +
        (profile.mbpsForConfidence(ConfidenceScore.medium) * declaredOnlyCount);
  }

  int _withHeadroom(int value) => (value * assumptions.headroomFactor).ceil();

  int _normalizeDownload(int value) {
    const tiers = BandwidthAssumptions.downloadTiers;
    return tiers.firstWhere((tier) => value <= tier, orElse: () => tiers.last);
  }

  int _normalizeUpload(int value) {
    const tiers = BandwidthAssumptions.uploadTiers;
    return tiers.firstWhere((tier) => value <= tier, orElse: () => tiers.last);
  }

  String _summary(int down, int up) {
    if (down <= 100 && up <= 20) {
      return 'Suitable for lighter households with a few simultaneous streams and calls.';
    }
    if (down <= 300 && up <= 50) {
      return 'A solid fit for most homes without paying for gigabit service.';
    }
    if (down <= 500 && up <= 100) {
      return 'Good for busy homes with multiple streams, calls, and regular downloads.';
    }
    return 'Best for heavy simultaneous usage, many users, or creator-style upload needs.';
  }

  List<String> _buildReasons(
    HouseholdScenario scenario,
    Map<DeviceCategory, int> counts,
    Map<DeviceCategory, ConfidenceScore> maxConfidenceByCategory,
  ) {
    final a = assumptions;
    final concurrencyOverhead = a.concurrencyOverheadMbps(
      streams4k: scenario.simultaneous4kStreams,
      streamsHd: scenario.simultaneousHdStreams,
      videoCalls: scenario.simultaneousVideoCalls,
      remoteWorkers: scenario.remoteWorkers,
      gamers: scenario.onlineGamers,
    );
    final effectiveCameraCount = (counts[DeviceCategory.camera] ?? 0) > scenario.securityCameraCount
        ? counts[DeviceCategory.camera]!
        : scenario.securityCameraCount;
    return [
      if (scenario.simultaneous4kStreams > 0)
        '${scenario.simultaneous4kStreams} simultaneous 4K stream${scenario.simultaneous4kStreams != 1 ? "s" : ""} (${a.stream4kDownloadMbps} Mbps each)',
      if (scenario.simultaneousHdStreams > 0)
        '${scenario.simultaneousHdStreams} simultaneous HD stream${scenario.simultaneousHdStreams != 1 ? "s" : ""} (${a.streamHdDownloadMbps} Mbps each)',
      if (scenario.simultaneousVideoCalls > 0)
        '${scenario.simultaneousVideoCalls} live video call${scenario.simultaneousVideoCalls != 1 ? "s" : ""} (${a.videoCallDownloadMbps} Mbps down / ${a.videoCallUploadMbps} Mbps up)',
      if (scenario.remoteWorkers > 0)
        '${scenario.remoteWorkers} remote worker${scenario.remoteWorkers != 1 ? "s" : ""} (${a.remoteWorkerDownloadMbps} Mbps each)',
      if (scenario.onlineGamers > 0)
        '${scenario.onlineGamers} online gamer${scenario.onlineGamers != 1 ? "s" : ""} (${a.gamerDownloadMbps} Mbps each)',
      if (effectiveCameraCount > 0)
        '$effectiveCameraCount security camera${effectiveCameraCount != 1 ? "s" : ""} uploading footage',
      if (scenario.cloudBackupEnabled)
        'Cloud backup upload headroom included (${a.cloudBackupUploadMbps} Mbps)',
      '${scenario.devices.length} device${scenario.devices.length != 1 ? "s" : ""} on the network',
      if ((counts[DeviceCategory.tv] ?? 0) > 0)
        '${counts[DeviceCategory.tv]} TV/streamer${(counts[DeviceCategory.tv]) != 1 ? "s" : ""} (${_confidenceLabel(maxConfidenceByCategory[DeviceCategory.tv])} ${DeviceCategory.tv.bandwidthProfile.mbpsForConfidence(maxConfidenceByCategory[DeviceCategory.tv] ?? ConfidenceScore.medium)} Mbps each)',
      if (scenario.largeDownloadHabit != LargeDownloadHabit.rarely)
        '${scenario.largeDownloadHabit.label} large downloads (+${_downloadHabitLoad(scenario.largeDownloadHabit)} Mbps)',
      if (concurrencyOverhead > 0)
        'Concurrency overhead: $concurrencyOverhead Mbps for ${scenario.simultaneous4kStreams + scenario.simultaneousHdStreams + scenario.simultaneousVideoCalls + scenario.remoteWorkers + scenario.onlineGamers} simultaneous active streams',
    ];
  }

  String _confidenceLabel(ConfidenceScore? confidence) {
    switch (confidence ?? ConfidenceScore.medium) {
      case ConfidenceScore.high:
        return '~';
      case ConfidenceScore.medium:
        return '~';
      case ConfidenceScore.low:
        return 'at least';
    }
  }

  ConfidenceScore _confidenceFor(
    HouseholdScenario scenario, {
    bool hasMeasuredSpeed = false,
  }) {
    final highConfidenceDevices = scenario.devices.where((d) => d.confidence == ConfidenceScore.high).length;
    final totalDevices = scenario.devices.length;
    final ratio = totalDevices > 0 ? highConfidenceDevices / totalDevices : 0.0;

    final hasExplicitUsage = scenario.simultaneous4kStreams > 0 ||
        scenario.simultaneousHdStreams > 0 ||
        scenario.simultaneousVideoCalls > 0 ||
        scenario.remoteWorkers > 0 ||
        scenario.onlineGamers > 0 ||
        scenario.securityCameraCount > 0 ||
        scenario.cloudBackupEnabled ||
        scenario.largeDownloadHabit != LargeDownloadHabit.rarely;

    if (totalDevices >= 4 && ratio >= 0.6 && hasExplicitUsage) {
      return ConfidenceScore.high;
    }
    // A measured line speed is evidence about the household's actual
    // connection, but it does not corroborate *demand* inputs: throughput
    // says nothing about how many streams or uploads the home runs. So it
    // only promotes an estimate with substantive evidence about the
    // household itself — two or more *classified* devices (unknown-category
    // discoveries are not evidence of what the home runs) or declared heavy
    // usage. A single device or a single declared activity stays at medium.
    final classifiedDeviceCount =
        scenario.devices.where((d) => d.category != DeviceCategory.unknown).length;
    final substantiveUsage =
        (scenario.simultaneous4kStreams +
            scenario.simultaneousHdStreams +
            scenario.simultaneousVideoCalls +
            scenario.remoteWorkers +
            scenario.onlineGamers) >=
            2 ||
        scenario.securityCameraCount > 0 ||
        scenario.cloudBackupEnabled ||
        scenario.largeDownloadHabit != LargeDownloadHabit.rarely;
    if (hasMeasuredSpeed && (classifiedDeviceCount >= 2 || substantiveUsage)) {
      return ConfidenceScore.high;
    }
    if (totalDevices >= 1 || hasExplicitUsage) {
      return ConfidenceScore.medium;
    }
    return ConfidenceScore.low;
  }
}