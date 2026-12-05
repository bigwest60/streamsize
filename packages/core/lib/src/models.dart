enum DeviceCategory {
  tv('TV / streamer'),
  phone('Phone'),
  tablet('Tablet'),
  laptop('Laptop / desktop'),
  console('Game console'),
  camera('Security camera'),
  smartHome('Smart home / IoT'),
  nas('NAS / storage'),
  printer('Printer'),
  unknown('Unknown');

  const DeviceCategory(this.label);
  final String label;

  DeviceBandwidthProfile get bandwidthProfile {
    switch (this) {
      case DeviceCategory.tv:
        return const DeviceBandwidthProfile(minMbps: 5, typicalMbps: 25, maxMbps: 100);
      case DeviceCategory.phone:
        return const DeviceBandwidthProfile(minMbps: 2, typicalMbps: 10, maxMbps: 50);
      case DeviceCategory.tablet:
        return const DeviceBandwidthProfile(minMbps: 2, typicalMbps: 10, maxMbps: 50);
      case DeviceCategory.laptop:
        return const DeviceBandwidthProfile(minMbps: 5, typicalMbps: 25, maxMbps: 100);
      case DeviceCategory.console:
        return const DeviceBandwidthProfile(minMbps: 5, typicalMbps: 25, maxMbps: 100);
      case DeviceCategory.camera:
        return const DeviceBandwidthProfile(minMbps: 2, typicalMbps: 5, maxMbps: 20);
      case DeviceCategory.smartHome:
        return const DeviceBandwidthProfile(minMbps: 1, typicalMbps: 2, maxMbps: 10);
      case DeviceCategory.nas:
        return const DeviceBandwidthProfile(minMbps: 5, typicalMbps: 10, maxMbps: 50);
      case DeviceCategory.printer:
        return const DeviceBandwidthProfile(minMbps: 1, typicalMbps: 2, maxMbps: 5);
      case DeviceCategory.unknown:
        return const DeviceBandwidthProfile(minMbps: 1, typicalMbps: 3, maxMbps: 10);
    }
  }
}

class DeviceBandwidthProfile {
  const DeviceBandwidthProfile({
    required this.minMbps,
    required this.typicalMbps,
    required this.maxMbps,
  });

  final int minMbps;
  final int typicalMbps;
  final int maxMbps;

  int mbpsForConfidence(ConfidenceScore confidence) {
    switch (confidence) {
      case ConfidenceScore.high:
        return typicalMbps;
      case ConfidenceScore.medium:
        return ((minMbps + typicalMbps) / 2).round();
      case ConfidenceScore.low:
        return minMbps;
    }
  }
}

enum ConfidenceScore { low, medium, high }

enum ConnectionType {
  ethernet('Ethernet'),
  wifi('Wi-Fi'),
  unknown('Unknown');

  const ConnectionType(this.label);
  final String label;
}

enum HomeProfile { small, medium, large }

enum LargeDownloadHabit {
  rarely('Rarely'),
  weekly('Weekly'),
  daily('Daily');

  const LargeDownloadHabit(this.label);
  final String label;
}

class DetectedDevice {
  const DetectedDevice({
    required this.displayName,
    required this.category,
    required this.confidence,
    required this.connection,
  });

  final String displayName;
  final DeviceCategory category;
  final ConfidenceScore confidence;
  final ConnectionType connection;

  DetectedDevice copyWith({
    String? displayName,
    DeviceCategory? category,
    ConfidenceScore? confidence,
    ConnectionType? connection,
  }) {
    return DetectedDevice(
      displayName: displayName ?? this.displayName,
      category: category ?? this.category,
      confidence: confidence ?? this.confidence,
      connection: connection ?? this.connection,
    );
  }
}

class HouseholdScenario {
  const HouseholdScenario({
    required this.homeProfile,
    required this.devices,
    required this.simultaneous4kStreams,
    required this.simultaneousHdStreams,
    required this.simultaneousVideoCalls,
    required this.remoteWorkers,
    required this.onlineGamers,
    required this.cloudBackupEnabled,
    required this.securityCameraCount,
    required this.largeDownloadHabit,
  });

  final HomeProfile homeProfile;
  final List<DetectedDevice> devices;
  final int simultaneous4kStreams;
  final int simultaneousHdStreams;
  final int simultaneousVideoCalls;
  final int remoteWorkers;
  final int onlineGamers;
  final bool cloudBackupEnabled;
  final int securityCameraCount;
  final LargeDownloadHabit largeDownloadHabit;

  HouseholdScenario copyWith({
    HomeProfile? homeProfile,
    List<DetectedDevice>? devices,
    int? simultaneous4kStreams,
    int? simultaneousHdStreams,
    int? simultaneousVideoCalls,
    int? remoteWorkers,
    int? onlineGamers,
    bool? cloudBackupEnabled,
    int? securityCameraCount,
    LargeDownloadHabit? largeDownloadHabit,
  }) {
    return HouseholdScenario(
      homeProfile: homeProfile ?? this.homeProfile,
      devices: devices ?? this.devices,
      simultaneous4kStreams: simultaneous4kStreams ?? this.simultaneous4kStreams,
      simultaneousHdStreams: simultaneousHdStreams ?? this.simultaneousHdStreams,
      simultaneousVideoCalls: simultaneousVideoCalls ?? this.simultaneousVideoCalls,
      remoteWorkers: remoteWorkers ?? this.remoteWorkers,
      onlineGamers: onlineGamers ?? this.onlineGamers,
      cloudBackupEnabled: cloudBackupEnabled ?? this.cloudBackupEnabled,
      securityCameraCount: securityCameraCount ?? this.securityCameraCount,
      largeDownloadHabit: largeDownloadHabit ?? this.largeDownloadHabit,
    );
  }
}

class PlanRecommendation {
  const PlanRecommendation({
    required this.downloadMbps,
    required this.uploadMbps,
    required this.planLabel,
    required this.summary,
    required this.reasons,
    required this.confidence,
  });

  final int downloadMbps;
  final int uploadMbps;
  final String planLabel;
  final String summary;
  final List<String> reasons;
  final ConfidenceScore confidence;
}

/// The internet plan the user says they currently pay for.
///
/// Optional input: when provided together with a monthly price, the engine
/// can estimate how much money the household would save (or need) to move
/// to the recommended tier.
class CurrentPlan {
  const CurrentPlan({
    required this.downloadMbps,
    this.monthlyPrice,
  });

  /// Advertised download speed of the current plan (Mbps).
  final int downloadMbps;

  /// Monthly price the user pays (whole dollars or cents, user-entered).
  ///
  /// Optional: the tier-sizing comparison (undersized / right-sized /
  /// above-recommended) works without it; only the monetary savings estimate
  /// requires a price.
  final double? monthlyPrice;
}

/// Estimated financial impact of moving from the user's current plan to the
/// recommended tier.
///
/// Savings are estimated from [BandwidthAssumptions
/// .typicalMonthlyPriceDeltaPerTierStep] — a rough typical US ISP price
/// delta per tier step — so they are an estimate, never a quote. The
/// estimate is also capped at the user's current monthly price.
class SavingsEstimate {
  const SavingsEstimate({
    required this.recommendedDownloadMbps,
    required this.currentDownloadMbps,
    this.currentMonthlyPrice,
    required this.estimatedMonthlySavings,
    this.downgradeBlockedByUpload = false,
    this.needsUpgrade = false,
    this.matchedTierUploadUnverified = false,
    this.measuredUploadShortfall = false,
    this.isAboveRecommendedTier = false,
  });

  final int recommendedDownloadMbps;
  final int currentDownloadMbps;

  /// The user's current monthly price, or null when they answered the
  /// current-plan question with a speed only. The monetary savings estimate
  /// is suppressed when this is null.
  final double? currentMonthlyPrice;

  /// Estimated monthly saving from downsizing. Zero when the current plan
  /// already matches or undershoots the recommendation.
  final double estimatedMonthlySavings;

  /// True when the current plan is above the recommended tier (so a
  /// downgrade would likely cost less) but the cheaper tier's *assumed*
  /// upload capacity does not cover the household's upload demand. In that
  /// case no saving is claimed: the user should verify a cheaper plan's
  /// upload speed before switching.
  final bool downgradeBlockedByUpload;

  /// True when the current plan's speed falls below the household's
  /// *modeled* download demand (pre-tier). Judged against actual demand,
  /// not the rounded-up purchasable tier, so a 200 Mbps plan that covers a
  /// 155 Mbps peak is not flagged just because the tier is 300. A
  /// near-equivalence tolerance keeps a 940 Mbps plan from being flagged
  /// against the 1000 Mbps tier.
  final bool needsUpgrade;

  /// True when the current plan matches the recommended download tier but
  /// the household declares upload drivers (cameras, calls, backups, NAS,
  /// remote work) and no measured upload speed establishes adequacy. An
  /// assumed tier pairing is not proof of upload capacity, so the plan
  /// cannot be declared fully right-sized without this caveat.
  final bool matchedTierUploadUnverified;

  /// True when the current plan sits above the recommended tier (a downgrade
  /// is possible) *and* a speed test measured an upload speed below the
  /// household's modeled upload demand. In that case the savings claim is
  /// withheld: the connection already fails its upload requirement, so
  /// "downsize and save" would be misleading. The UI surfaces an upload
  /// warning instead.
  final bool measuredUploadShortfall;

  /// True when the current plan sits above the recommended download tier on
  /// the ladder (a cheaper tier would fit). This is the raw tier signal,
  /// independent of price and upload gating: it lets the UI tell a user who
  /// omitted their price that they are on a larger plan than they need,
  /// even though no dollar savings can be estimated.
  final bool isAboveRecommendedTier;

  double get estimatedAnnualSavings => estimatedMonthlySavings * 12;

  /// True when the recommended tier is slower (and cheaper) than the
  /// current plan.
  bool get isOverpaying => estimatedMonthlySavings > 0;
}
