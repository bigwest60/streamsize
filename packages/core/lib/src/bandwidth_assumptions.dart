import 'models.dart';

/// Every bandwidth number used by the recommendation model, in one
/// documented place.
///
/// The recommendation engine is intentionally transparent: it never hides a
/// magic number inside a calculation. Each constant here carries its
/// rationale and (where published) its source so users and contributors can
/// audit — or challenge — the model.
///
/// Sources for the streaming/call figures are the providers' own published
/// recommendations (Netflix, YouTube, Zoom) plus a conservative headroom
/// factor. The price-delta figure is a rough typical-value estimate for US
/// residential ISP tier steps and is deliberately conservative.
class BandwidthAssumptions {
  const BandwidthAssumptions({
    this.stream4kDownloadMbps = 25,
    this.streamHdDownloadMbps = 8,
    this.videoCallDownloadMbps = 6,
    this.videoCallUploadMbps = 4,
    this.remoteWorkerDownloadMbps = 10,
    this.remoteWorkerUploadMbps = 5,
    this.gamerDownloadMbps = 3,
    this.cloudBackupUploadMbps = 20,
    this.nasUploadMbps = 5,
    this.largeDownloadWeeklyMbps = 25,
    this.largeDownloadDailyMbps = 75,
    this.headroomFactor = 1.3,
    this.typicalMonthlyPriceDeltaPerTierStep = 15.0,
    this.advertisedSpeedEquivalenceTolerance = 0.10,
  });

  /// Download demand of one simultaneous 4K stream.
  ///
  /// Netflix recommends 15 Mbps for 4K, YouTube recommends ~20 Mbps, and
  /// Apple TV+ can peak near 36-40 Mbps. 25 Mbps is a conservative typical
  /// value that covers most services without assuming the worst case.
  final int stream4kDownloadMbps;

  /// Download demand of one simultaneous HD (720p/1080p) stream.
  ///
  /// Netflix recommends 3-5 Mbps for HD and YouTube ~5 Mbps for 1080p;
  /// 8 Mbps leaves room for multi-bitrate audio and adaptive-bitrate spikes.
  final int streamHdDownloadMbps;

  /// Download demand of one simultaneous live video call.
  ///
  /// Zoom recommends 3.8 Mbps down for HD group calls; 6 Mbps covers HD
  /// group calls plus a little headroom.
  final int videoCallDownloadMbps;

  /// Upload demand of one simultaneous live video call (your own camera and
  /// microphone stream). Zoom recommends 3.8 Mbps up for HD group calls.
  final int videoCallUploadMbps;

  /// Download demand per remote worker (work calls, cloud apps, file sync).
  final int remoteWorkerDownloadMbps;

  /// Upload demand per remote worker (screen sharing, file uploads).
  final int remoteWorkerUploadMbps;

  /// Download demand per online gamer. Competitive gaming itself uses only
  /// ~1-3 Mbps; this covers the gaming traffic while downloads happen
  /// alongside it.
  final int gamerDownloadMbps;

  /// Extra upload headroom when cloud backup / always-on sync is enabled
  /// (photo backup bursts, NAS sync, creator uploads).
  final int cloudBackupUploadMbps;

  /// Upload demand per detected NAS device (backup jobs, media serving).
  final int nasUploadMbps;

  /// Download headroom for households that download large files weekly
  /// (game patches, OS updates, large media).
  final int largeDownloadWeeklyMbps;

  /// Download headroom for households that download large files daily.
  final int largeDownloadDailyMbps;

  /// Safety multiplier applied to total demand before tier normalization.
  ///
  /// 30% headroom absorbs adaptive-bitrate spikes, background updates, and
  /// measurement error — a common engineering practice for capacity
  /// planning.
  final double headroomFactor;

  /// Typical additional monthly cost of one ISP tier step (e.g. 300 → 500
  /// Mbps) in US residential markets.
  ///
  /// Used ONLY to estimate savings when a user reports they are on a faster
  /// tier than they need. It is a rough typical value (~$10-30 per step is
  /// common) and the UI must present savings as an estimate.
  final double typicalMonthlyPriceDeltaPerTierStep;

  /// Fractional tolerance (0-1) within which an advertised speed counts as
  /// its tier's nominal speed.
  ///
  /// ISPs market near-tier speeds ("940 Mbps" is the gigabit tier), so a
  /// current plan within 10% below a tier's nominal speed is treated as
  /// that tier and not flagged as undersized. Speeds further below the
  /// nominal (a real 50 Mbps plan on the 100 Mbps rung) are compared
  /// literally, so genuinely slower plans are still flagged.
  final double advertisedSpeedEquivalenceTolerance;

  /// Common residential download plan tiers, ascending (Mbps).
  static const List<int> downloadTiers = [100, 300, 500, 1000, 2000, 5000, 10000];

  /// Common residential upload plan tiers, ascending (Mbps).
  static const List<int> uploadTiers = [20, 50, 100, 200, 500, 1000];

  /// Concurrency overhead (Mbps) added on top of per-activity demand,
  /// based on how many simultaneous active streams the household runs.
  ///
  /// Simultaneous activity competes for buffers and causes adaptive-bitrate
  /// churn; the overhead grows with the number of active streams.
  int concurrencyOverheadMbps({
    required int streams4k,
    required int streamsHd,
    required int videoCalls,
    required int remoteWorkers,
    required int gamers,
  }) {
    final active = streams4k + streamsHd + videoCalls + remoteWorkers + gamers;
    if (active <= 2) return 0;
    if (active <= 5) return 10;
    if (active <= 8) return 20;
    return 30;
  }

  /// Baseline download allowance by household size (Mbps).
  ///
  /// Larger homes have more casual/background traffic (phones idling,
  /// updates, browsing) that questionnaires miss.
  int homeProfileDownloadMbps(HomeProfile profile) => switch (profile) {
        HomeProfile.small => 10,
        HomeProfile.large => 50,
        HomeProfile.medium => 25,
      };

  /// Baseline upload allowance by household size (Mbps).
  int homeProfileUploadMbps(HomeProfile profile) => switch (profile) {
        HomeProfile.small => 5,
        HomeProfile.large => 20,
        HomeProfile.medium => 10,
      };

  /// Human-readable one-line explanation of an assumption, for the
  /// "Why these numbers?" UI surface.
  static List<String> explainAll() => const [
        '4K stream: 25 Mbps (Netflix recommends 15, YouTube ~20; Apple TV+ can peak near 40)',
        'HD stream: 8 Mbps (Netflix/YouTube recommend 3-5, plus headroom)',
        'Video call: 6 Mbps down / 4 Mbps up (Zoom recommends ~3.8 each way for HD)',
        'Remote worker: 10 Mbps down / 5 Mbps up (calls + cloud apps + sync)',
        'Online gamer: 3 Mbps (gameplay is light; this is for headroom)',
        'Cloud backup: +20 Mbps upload headroom when always-on sync is on',
        '30% headroom on total demand absorbs bitrate spikes and background updates',
        'Savings estimate uses ~\$15/mo per ISP tier step — typical US pricing, your mileage varies',
        'Advertised speeds within 10% of a tier count as that tier (940 Mbps is the gigabit tier)',
      ];
}