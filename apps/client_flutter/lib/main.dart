import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:streamsize_core/streamsize_core.dart';
import 'package:streamsize_platform_discovery/streamsize_platform_discovery.dart';
import 'services/export_service.dart';
import 'services/plan_preference_service.dart';
import 'services/scan_cache_service.dart';
import 'services/speed_test_service.dart';
import 'widgets/add_device_modal.dart';
import 'widgets/ambient_glow.dart';
import 'widgets/devices_step.dart';
import 'widgets/flow_card.dart';
import 'widgets/intro_panel.dart';
import 'widgets/results_step.dart';
import 'widgets/usage_step.dart';
import 'widgets/welcome_step.dart';

void main() {
  runApp(const StreamsizeApp());
}

class StreamsizeApp extends StatelessWidget {
  const StreamsizeApp({super.key});

  @override
  Widget build(BuildContext context) {
    final baseTheme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFE07A5F),
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: const Color(0xFFF7F2EB),
      useMaterial3: true,
    );

    return MaterialApp(
      title: 'Streamsize',
      debugShowCheckedModeBanner: false,
      theme: baseTheme.copyWith(
        textTheme: baseTheme.textTheme.apply(bodyColor: const Color(0xFF2D2433)),
        cardTheme: const CardThemeData(
          elevation: 0,
          color: Colors.white,
          margin: EdgeInsets.zero,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      home: const RecommendationFlowPage(),
    );
  }
}

class RecommendationFlowPage extends StatefulWidget {
  const RecommendationFlowPage({
    super.key,
    this.discovery,
    this.planPreference,
  });

  /// Injectable discovery service — leave null for production (uses MDNSDiscoveryService).
  final DiscoveryService? discovery;

  /// Injectable current-plan preference store — leave null for production
  /// (uses PlanPreferenceService backed by the app support directory).
  final PlanPreferenceService? planPreference;

  @override
  State<RecommendationFlowPage> createState() => _RecommendationFlowPageState();
}

class _RecommendationFlowPageState extends State<RecommendationFlowPage> {
  final _engine = RecommendationEngine();
  final _speedTest = SpeedTestService();
  final _scanCache = ScanCacheService();
  late final PlanPreferenceService _planPrefs;
  late final DiscoveryService _discovery;
  late HouseholdScenario _scenario;
  List<DetectedDevice> _devices = [];
  final List<DetectedDevice> _manualDevices = [];

  /// Optional user-reported current plan: advertised tier (Mbps) and monthly
  /// price. When both are set, the results screen shows a savings estimate.
  /// Restored from [PlanPreferenceService] on launch and re-saved on every
  /// edit so the answer survives restarts.
  int? _currentTierMbps;
  double? _currentMonthlyPrice;

  /// True once the user edits the plan this session. A slow persisted-plan
  /// load must not clobber a newer in-memory choice (mirrors the
  /// putIfAbsent guard on category overrides).
  bool _planUserEdited = false;

  /// True until the persisted-plan restore settles. The plan card stays hidden
  /// while loading so a late restore can't desync its controls and an early
  /// edit can't persist a half-restored snapshot over the saved one.
  bool _planLoading = true;

  /// User category corrections keyed by device display name, persisted so
  /// they survive restarts (see TODOS.md: scan results persistence).
  final Map<String, DeviceCategory> _categoryOverrides = {};
  late final Future<void> _overridesLoaded;
  String? _networkKey;

  /// Network the currently displayed scanned devices belong to, used to
  /// revalidate retained results when a later scan fails.
  String? _devicesNetworkKey;

  /// Scan generation whose results are currently displayed. The network
  /// binding may only be updated by the generation that owns the display,
  /// so a superseded scan's late network lookup can't corrupt it.
  int? _renderedGeneration;
  bool _scanCompleted = false;

  /// True when the most recent scan failed (timeout or runtime error) and
  /// no verifiable results are displayed: the UI must not present this as
  /// an authoritative "no devices found" result.
  bool _scanFailed = false;

  /// True when a failed refresh retained the previous (verified) device
  /// list: the devices are shown, but the UI must warn that the list could
  /// not be re-verified and may be stale.
  bool _refreshFailedRetained = false;
  bool _cachedResultsShown = false;

  /// Monotonic scan counter: completions from superseded scans (e.g. an
  /// initial discovery overtaken by an explicit rescan) are ignored.
  int _scanGeneration = 0;
  bool _isScanning = true;
  bool _isSpeedTesting = false;
  bool _platformSupportsScan = true;
  double? _measuredDownloadMbps;
  double? _measuredUploadMbps;
  int _stepIndex = 0;
  int _speedTestRunId = 0;

  static HouseholdScenario _defaultScenario() {
    return HouseholdScenario(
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
  }

  List<DetectedDevice> get _allDevices {
    // Deduplicate: skip manual devices whose display name already appears in scan results.
    final scannedNames =
        _devices.map((d) => d.displayName.toLowerCase().trim()).toSet();
    final uniqueManual = _manualDevices.where(
      (m) => !scannedNames.contains(m.displayName.toLowerCase().trim()),
    );
    return [..._devices, ...uniqueManual];
  }

  @override
  void initState() {
    super.initState();
    _discovery = widget.discovery ?? MDNSDiscoveryService();
    _planPrefs = widget.planPreference ?? PlanPreferenceService();
    _scenario = _defaultScenario();
    // Kick off the cache read and a fresh discovery concurrently under the
    // same scan generation. The cache (when it matches the current network)
    // renders immediately; discovery then refreshes the list in the
    // background. Neither blocks the other.
    _overridesLoaded = _loadOverrides();
    unawaited(_loadCachedScan());
    unawaited(_discoverDevices());
    // Restore the persisted current-plan answer. Non-fatal: when storage is
    // unavailable the plan simply starts empty.
    unawaited(_loadPlan());
  }

  /// Loads persisted category corrections. Corrections the user made while
  /// the read was in flight win (putIfAbsent), so a slow load can't clobber
  /// a newer choice. Loaded corrections are applied to whatever results are
  /// displayed, even when the cache read was superseded by a rescan, so
  /// saved categories are never lost for the session.
  Future<void> _loadOverrides() async {
    final loaded = await _scanCache.loadOverrides();
    if (!mounted) return;
    var added = false;
    for (final entry in loaded.entries) {
      if (!_categoryOverrides.containsKey(entry.key)) {
        _categoryOverrides[entry.key] = entry.value;
        added = true;
      }
    }
    if (!added) return;
    setState(() {
      _devices = _devices.map(_applyOverride).toList();
      _scenario = _scenario.copyWith(devices: _allDevices);
    });
  }

  /// Restores the persisted current-plan answer so return visits pre-fill the
  /// optional plan question instead of starting blank. Non-fatal: a missing,
  /// corrupt, or unreadable store just leaves the plan empty. The plan card is
  /// hidden until this settles (see [_planLoading]), so the restore always
  /// lands before the controls exist; the [_planUserEdited] guard is a
  /// belt-and-braces backstop should that ordering ever change.
  Future<void> _loadPlan() async {
    final plan = await _planPrefs.loadPlan();
    if (!mounted) return;
    setState(() {
      _planLoading = false;
      if (plan != null && !_planUserEdited) {
        _currentTierMbps = _supportedPlanTier(plan.downloadMbps);
        _currentMonthlyPrice = plan.monthlyPrice;
      }
    });
  }

  /// Returns [tier] only when the current-plan dropdown actually offers it.
  /// A corrupted value — or one orphaned by a future change to
  /// kCurrentPlanTierOptions — is treated as "Not sure / skip" (null): the
  /// dropdown asserts when its initialValue matches no item, which would stop
  /// the usage step from rendering, and the savings math should never see a
  /// tier the user cannot actually select.
  int? _supportedPlanTier(int? tier) {
    if (tier == null) return null;
    return kCurrentPlanTierOptions.contains(tier) ? tier : null;
  }

  /// Persists the current in-memory plan answer. Called on every tier/price
  /// edit; the service serializes and commits writes atomically, and failures
  /// are non-fatal.
  void _persistCurrentPlan() {
    unawaited(_planPrefs.savePlan(SavedPlan(
      downloadMbps: _currentTierMbps,
      monthlyPrice: _currentMonthlyPrice,
    )));
  }

  void _onCurrentTierChanged(int? value) {
    _planUserEdited = true;
    setState(() => _currentTierMbps = value);
    _persistCurrentPlan();
  }

  void _onCurrentPriceChanged(double? value) {
    _planUserEdited = true;
    setState(() => _currentMonthlyPrice = value);
    _persistCurrentPlan();
  }

  /// Restore persisted state: category corrections are network-independent
  /// user preferences and are always loaded; the cached device list is shown
  /// only when it matches the current network and no fresh scan has landed
  /// first.
  Future<void> _loadCachedScan() async {
    final generation = _scanGeneration;
    await _overridesLoaded;
    final cached = await _scanCache.loadScan();
    if (!mounted) return;
    // Recheck the network immediately before applying: it can change while
    // the cache read is pending, and cached devices must never be shown on
    // a different network.
    final networkKeyNow = await _scanCache.currentNetworkKey();
    if (!mounted) return;
    _networkKey ??= networkKeyNow;

    final superseded = generation != _scanGeneration;
    if (_scanCompleted ||
        superseded ||
        networkKeyNow == 'unknown' || // Identity unestablished: never a match.
        cached == null ||
        cached.networkKey != networkKeyNow ||
        cached.devices.isEmpty) {
      return;
    }
    setState(() {
      _devices = cached.devices.map(_applyOverride).toList();
      _devicesNetworkKey = networkKeyNow;
      _renderedGeneration = generation;
      _isScanning = false;
      // If the only scan this session already failed, the cached list is
      // unrefreshed: keep the staleness warning visible even though the
      // hard failure card yields to the device list (the point of the
      // cache).
      _refreshFailedRetained = _scanFailed;
      _scanFailed = false;
      _scenario = _scenario.copyWith(devices: _allDevices);
      _cachedResultsShown = true;
    });
    // Announce the cached results: the fresh scan's completion announcement
    // is suppressed once cached results are shown, so screen-reader users
    // would otherwise get no scan feedback on return visits.
    _announceScan(
      'Showing your last scan. ${cached.devices.length} '
      'device${cached.devices.length == 1 ? '' : 's'} found.',
    );
  }

  DetectedDevice _applyOverride(DetectedDevice device) {
    final override = _categoryOverrides[device.displayName];
    if (override == null || override == device.category) return device;
    return device.copyWith(category: override);
  }

  /// Persist the raw scan, bound to the network it was collected on. Runs
  /// unawaited so slow interface enumeration never delays rendering scan
  /// results. Category corrections are stored separately (network-independent)
  /// and are never touched here, so a fast scan can't erase them.
  Future<void> _persistScan(
      int generation, Future<String> collectedOnNetwork) async {
    final collectedKey = await collectedOnNetwork;
    final currentKey = await _scanCache.currentNetworkKey();
    if (!mounted) return;
    if (collectedKey != 'unknown' && generation == _renderedGeneration) {
      // This scan still owns the displayed results (a rescan may have
      // superseded the scan counter, but it hasn't rendered its own
      // results yet): bind the displayed devices to the network they were
      // collected on. A superseded scan whose results are no longer on
      // screen must not touch the binding.
      _devicesNetworkKey = collectedKey;
    }
    if (generation != _scanGeneration) return;
    _networkKey = currentKey;
    if (collectedKey == 'unknown' || currentKey == 'unknown') {
      // Network identity could not be established: skip persistence rather
      // than attributing devices to an unidentified network.
      debugPrint(
          '[main.dart] skipping scan persist: network identity unknown');
      return;
    }
    if (collectedKey != currentKey) {
      // The network changed while this scan was running: the displayed
      // results belong to the old network. Drop them and rescan on the
      // current network instead of recommending stale devices.
      debugPrint(
          '[main.dart] network changed during scan; discarding results and rescanning');
      if (_devicesNetworkKey == collectedKey) {
        setState(() {
          _devices = [];
          _devicesNetworkKey = null;
          _scenario = _scenario.copyWith(devices: _allDevices);
        });
      }
      _rescan();
      return;
    }
    await _scanCache.saveScan(CachedScan(
      networkKey: currentKey,
      savedAt: DateTime.now(),
      devices: _devices,
    ));
  }

  Future<void> _discoverDevices() async {
    final generation = _scanGeneration;
    debugPrint('[main.dart] _discoverDevices called');
    // Capture the network identity at scan start (without blocking discovery)
    // so results can be bound to the network they were collected on.
    final collectedOnNetwork = _scanCache.currentNetworkKey();
    DiscoveryResult? scanned;
    try {
      scanned = await _discovery.discoverVisibleDevices();
    } catch (e) {
      // A discovery implementation threw: treat as a failed scan, not an
      // authoritative empty result.
      debugPrint('[main.dart] discovery failed: $e');
    }
    final result = scanned ??
        const DiscoveryResult(
          devices: [],
          platformSupportsScan: true,
          succeeded: false,
        );
    debugPrint('[main.dart] discovered ${result.devices.length} devices, platformSupportsScan=${result.platformSupportsScan}');
    if (!mounted || generation != _scanGeneration) return; // Superseded.
    if (!result.succeeded) {
      // A failed scan is never authoritative: never persist an empty scan
      // over a valid cache. Revalidate retained results against the current
      // network: if the network changed since they were scanned, drop them
      // instead of recommending devices from the wrong network.
      final currentKey = await _scanCache.currentNetworkKey();
      if (!mounted || generation != _scanGeneration) return;
      // Retained results are kept only when they can be positively verified
      // as belonging to the current network. An unknown binding (e.g. the
      // persist task was superseded before it resolved) or an unknown
      // current identity means the devices cannot be verified: discard them
      // rather than recommending devices from an unverifiable network.
      final stale = _devices.isNotEmpty &&
          (_devicesNetworkKey == null || _devicesNetworkKey != currentKey);
      setState(() {
        if (stale) {
          _devices = [];
          _devicesNetworkKey = null;
          _scenario = _scenario.copyWith(devices: _allDevices);
        }
        _isScanning = false;
        // A failed scan with no verifiable results must be reported as a
        // failure, not as an empty scan.
        _scanFailed = stale || _devices.isEmpty;
        // Retained devices survived a failed refresh: keep them, but warn
        // that the list could not be re-verified and may be stale.
        _refreshFailedRetained = !stale && _devices.isNotEmpty;
      });
      return;
    }
    final previousNames = _devices.map((d) => d.displayName).toSet();
    setState(() {
      _devices = result.devices.map(_applyOverride).toList();
      _platformSupportsScan = result.platformSupportsScan;
      _isScanning = false;
      _scanCompleted = true;
      _scanFailed = false;
      _refreshFailedRetained = false;
      _renderedGeneration = generation;
      // The new results have no verified network binding yet: clear any
      // binding from the previous scan so a failed rescan cannot treat
      // these devices as verified against the old network. The persist
      // task re-establishes the binding once identity is resolved.
      _devicesNetworkKey = null;
      _scenario = _scenario.copyWith(devices: _allDevices);
    });
    unawaited(_persistScan(generation, collectedOnNetwork));
    if (_cachedResultsShown) {
      // Cached results were announced when displayed. Announce the fresh
      // result only when it actually changes the device list, so the
      // background refresh is not silently skipped for screen-reader users.
      final freshNames = result.devices.map((d) => d.displayName).toSet();
      final changed = previousNames.length != freshNames.length ||
          !previousNames.containsAll(freshNames);
      if (changed) {
        _announceScan(_deviceCountMessage(result.devices.length));
      }
      return;
    }
    _announceScan(_deviceCountMessage(result.devices.length));
  }

  /// Announces a scan result to screen readers after the current frame.
  /// No-op when semantics are disabled (e.g. in most widget tests).
  void _announceScan(String message) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!WidgetsBinding.instance.semanticsEnabled) return;
      // ignore: deprecated_member_use
      SemanticsService.announce(message, Directionality.of(context));
    });
  }

  static String _deviceCountMessage(int count) => count == 0
      ? 'Network scan complete. No devices found. You can add devices manually.'
      : 'Network scan complete. $count device${count == 1 ? '' : 's'} found.';

  void _handleNext() {
    if (_stepIndex < 3) {
      setState(() {
        _stepIndex += 1;
      });
    } else {
      _resetFlow();
    }
  }

  void _resetFlow() {
    setState(() {
      _stepIndex = 0;
      _devices = [];
      _devicesNetworkKey = null;
      _renderedGeneration = null;
      _manualDevices.clear();
      _measuredDownloadMbps = null;
      _measuredUploadMbps = null;
      _speedTestRunId++;
      _isSpeedTesting = false;
      _isScanning = true;
      _scanCompleted = false;
      _scanFailed = false;
      _cachedResultsShown = false;
      _refreshFailedRetained = false;
      _scanGeneration++;
      _scenario = _defaultScenario();
      // The current-plan answer is deliberately NOT cleared here: it is a
      // durable preference (like the category overrides), not assessment
      // state, so "Start over" keeps it and the persisted copy stays in sync.
    });
    _discoverDevices();
  }

  /// User-initiated refresh of the device scan (rescan affordance for the
  /// persisted-results fast path). Bumps the scan generation so any older
  /// in-flight discovery or cache read is superseded.
  void _rescan() {
    if (_isScanning) return;
    setState(() {
      _isScanning = true;
      _scanCompleted = false;
      _scanFailed = false;
      // A user-initiated rescan always announces its completion, even when
      // cached results were displayed at startup.
      _cachedResultsShown = false;
      _refreshFailedRetained = false;
      _scanGeneration++;
    });
    _discoverDevices();
  }

  void _onCategoryChanged(DetectedDevice device, DeviceCategory category) {
    _categoryOverrides[device.displayName] = category;
    setState(() {
      final di = _devices.indexWhere((d) => d.displayName == device.displayName);
      if (di >= 0) {
        _devices[di] = device.copyWith(category: category);
      } else {
        final mi = _manualDevices.indexWhere(
            (d) => d.displayName == device.displayName);
        if (mi >= 0) _manualDevices[mi] = device.copyWith(category: category);
      }
      _scenario = _scenario.copyWith(devices: _allDevices);
    });
    // Corrections are network-independent preferences: persist them on
    // their own channel so scan writes can never race them away. Wait for
    // the initial load first so the save includes every persisted entry.
    unawaited(() async {
      await _overridesLoaded;
      await _scanCache.saveOverrides(Map.of(_categoryOverrides));
    }());
  }

  Future<void> _addDeviceManually() async {
    final device = await showAddDeviceModal(context);
    if (device == null || !mounted) return;
    setState(() {
      _manualDevices.add(device);
      _scenario = _scenario.copyWith(devices: _allDevices);
    });
  }

  Future<void> _runSpeedTest() async {
    if (_isSpeedTesting) return;
    final runId = ++_speedTestRunId;
    setState(() => _isSpeedTesting = true);
    // Measure the two directions sequentially: concurrent download and
    // upload transfers compete for the same connection, which can understate
    // the upload result. The upload figure is used as evidence of upload
    // adequacy (and to withhold savings claims), so it must reflect the
    // line's standalone capacity rather than a contention-depressed value.
    final downloadMbps = await _speedTest.measureDownload();
    if (!mounted || runId != _speedTestRunId) return;
    final uploadMbps = await _speedTest.measureUpload();
    if (!mounted || runId != _speedTestRunId) return;
    final results = [downloadMbps, uploadMbps];
    final bothFailed = results[0] == null && results[1] == null;
    setState(() {
      _measuredDownloadMbps = results[0];
      _measuredUploadMbps = results[1];
      _isSpeedTesting = false;
    });
    if (bothFailed && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _speedTest.primaryEndpointUnavailable
                ? 'Speed test endpoint unavailable. Please try again later.'
                : 'Speed test unavailable. Please check your connection.',
          ),
        ),
      );
    } else if (results[1] == null &&
        _speedTest.primaryEndpointUnavailable &&
        mounted) {
      // Download succeeded via the fallback, but upload was skipped because
      // the primary endpoint is down: surface that partial failure too.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Upload could not be measured: speed test endpoint unavailable.',
          ),
        ),
      );
    }
  }

  /// The user-reported current plan, or null when the optional question was
  /// skipped (no speed selected). The price is optional: a speed-only answer
  /// still produces a tier-sizing comparison; only the monetary savings
  /// estimate is suppressed when the price is missing or invalid.
  CurrentPlan? get _currentPlan {
    final tier = _currentTierMbps;
    if (tier == null) return null;
    final price = _currentMonthlyPrice;
    final normalizedPrice = (price != null && price > 0) ? price : null;
    return CurrentPlan(downloadMbps: tier, monthlyPrice: normalizedPrice);
  }

  Future<void> _shareText(PlanRecommendation recommendation) async {
    final text =
        buildShareText(recommendation, _scenario, savings: _savingsFor());
    try {
      await Share.share(text);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Result copied to clipboard')),
        );
      }
    }
  }

  Future<void> _exportPdf(PlanRecommendation recommendation) async {
    try {
      final bytes = await generateResultPdf(
        recommendation,
        _scenario,
        savings: _savingsFor(),
      );
      final tempDir = await getTemporaryDirectory();
      final file = File(p.join(tempDir.path, 'streamsize_recommendation.pdf'));
      await file.writeAsBytes(bytes, flush: true);
      final xfile = XFile(file.path, mimeType: 'application/pdf');
      await Share.shareXFiles([xfile], text: 'My Streamsize internet recommendation');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export PDF. Please try again.')),
        );
      }
    }
  }

  /// Savings estimate for the current scenario, or null when the user has
  /// not (fully) answered the optional current-plan question.
  SavingsEstimate? _savingsFor() {
    final plan = _currentPlan;
    if (plan == null) return null;
    return _engine.estimateSavings(
      _scenario,
      plan,
      measuredDownloadMbps: _measuredDownloadMbps,
      // A measured upload speed is the only establishing evidence we ever
      // get for upload adequacy; feed it in so a matched-tier plan can be
      // declared right-sized without the upload caveat.
      measuredUploadMbps: _measuredUploadMbps,
    );
  }

  @override
  Widget build(BuildContext context) {
    // A measured line speed (from the optional speed test) calibrates the
    // recommendation: it is surfaced as a reason and raises confidence.
    final recommendation = _engine.buildRecommendation(
      _scenario,
      measuredDownloadMbps: _measuredDownloadMbps,
    );
    final savings = _savingsFor();
    final steps = [
      WelcomeStep(recommendation: recommendation, isScanning: _isScanning),
      DevicesStep(
        devices: _allDevices,
        isScanning: _isScanning,
        scanFailed: _scanFailed,
        refreshFailedRetained: _refreshFailedRetained,
        platformSupportsScan: _platformSupportsScan,
        onCategoryChanged: _onCategoryChanged,
        onAddDeviceManually: _addDeviceManually,
        onRescan: _rescan,
      ),
      UsageStep(
        scenario: _scenario,
        onHomeProfileChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(homeProfile: value);
        }),
        onStreams4kChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(simultaneous4kStreams: value);
        }),
        onStreamsHdChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(simultaneousHdStreams: value);
        }),
        onVideoCallsChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(simultaneousVideoCalls: value);
        }),
        onRemoteWorkersChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(remoteWorkers: value);
        }),
        onOnlineGamersChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(onlineGamers: value);
        }),
        onSecurityCamerasChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(securityCameraCount: value);
        }),
        onDownloadHabitChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(largeDownloadHabit: value);
        }),
        onCloudBackupChanged: (value) => setState(() {
          _scenario = _scenario.copyWith(cloudBackupEnabled: value);
        }),
        currentTierMbps: _currentTierMbps,
        currentMonthlyPrice: _currentMonthlyPrice,
        planLoading: _planLoading,
        onCurrentTierChanged: _onCurrentTierChanged,
        onCurrentPriceChanged: _onCurrentPriceChanged,
      ),
      ResultsStep(
        recommendation: recommendation,
        scenario: _scenario,
        savings: savings,
        isSpeedTesting: _isSpeedTesting,
        measuredDownloadMbps: _measuredDownloadMbps,
        measuredUploadMbps: _measuredUploadMbps,
        onRunSpeedTest: _runSpeedTest,
        onShareText: () => unawaited(_shareText(recommendation)),
        onExportPdf: () => unawaited(_exportPdf(recommendation)),
      ),
    ];

    return Scaffold(
      body: Stack(
        children: [
          const Positioned(
            top: -120,
            left: -20,
            child: AmbientGlow(color: Color(0xFFF6C9A9), size: 280),
          ),
          const Positioned(
            right: -90,
            bottom: -40,
            child: AmbientGlow(color: Color(0xFFF5C9A0), size: 260),
          ),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth > 980;
                      return wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: SingleChildScrollView(
                                    child: IntroPanel(
                                      stepIndex: _stepIndex,
                                      recommendation: recommendation,
                                      deviceCount: _allDevices.length,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 28),
                                Expanded(
                                  flex: 5,
                                  child: SingleChildScrollView(
                                    child: FlowCard(
                                      stepIndex: _stepIndex,
                                      onBack: _stepIndex == 0
                                          ? null
                                          : () => setState(() {
                                                _stepIndex -= 1;
                                              }),
                                      onNext: _isScanning
                                          ? null
                                          : _handleNext,
                                      child: steps[_stepIndex],
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : ListView(
                              children: [
                                IntroPanel(
                                  stepIndex: _stepIndex,
                                  recommendation: recommendation,
                                  deviceCount: _allDevices.length,
                                ),
                                const SizedBox(height: 20),
                                FlowCard(
                                  stepIndex: _stepIndex,
                                  onBack: _stepIndex == 0
                                      ? null
                                      : () => setState(() {
                                            _stepIndex -= 1;
                                          }),
                                  onNext: _isScanning
                                      ? null
                                      : _handleNext,
                                  child: steps[_stepIndex],
                                ),
                              ],
                            );
                    },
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