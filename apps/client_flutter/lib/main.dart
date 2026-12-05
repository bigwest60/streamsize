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
import 'services/scan_cache_service.dart';
import 'services/speed_test_service.dart';
import 'widgets/add_device_modal.dart';
import 'widgets/results_step.dart';
import 'widgets/spotlight_card.dart';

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
  const RecommendationFlowPage({super.key, this.discovery});

  /// Injectable discovery service — leave null for production (uses MDNSDiscoveryService).
  final DiscoveryService? discovery;

  @override
  State<RecommendationFlowPage> createState() => _RecommendationFlowPageState();
}

class _RecommendationFlowPageState extends State<RecommendationFlowPage> {
  final _engine = RecommendationEngine();
  final _speedTest = SpeedTestService();
  final _scanCache = ScanCacheService();
  late final DiscoveryService _discovery;
  late HouseholdScenario _scenario;
  List<DetectedDevice> _devices = [];
  final List<DetectedDevice> _manualDevices = [];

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
    _scenario = _defaultScenario();
    // Kick off the cache read and a fresh discovery concurrently under the
    // same scan generation. The cache (when it matches the current network)
    // renders immediately; discovery then refreshes the list in the
    // background. Neither blocks the other.
    _overridesLoaded = _loadOverrides();
    unawaited(_loadCachedScan());
    unawaited(_discoverDevices());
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
    final results = await Future.wait([
      _speedTest.measureDownload(),
      _speedTest.measureUpload(),
    ]);
    if (!mounted) return;
    if (runId != _speedTestRunId) return;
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

  Future<void> _shareText(PlanRecommendation recommendation) async {
    final text = buildShareText(recommendation, _scenario);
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
      final bytes = await generateResultPdf(recommendation, _scenario);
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

  @override
  Widget build(BuildContext context) {
    final recommendation = _engine.buildRecommendation(_scenario);
    final steps = [
      _WelcomeStep(recommendation: recommendation, isScanning: _isScanning),
      _DevicesStep(
        devices: _allDevices,
        isScanning: _isScanning,
        scanFailed: _scanFailed,
        refreshFailedRetained: _refreshFailedRetained,
        platformSupportsScan: _platformSupportsScan,
        onCategoryChanged: _onCategoryChanged,
        onAddDeviceManually: _addDeviceManually,
        onRescan: _rescan,
      ),
      _UsageStep(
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
      ),
      ResultsStep(
        recommendation: recommendation,
        scenario: _scenario,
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
            child: _AmbientGlow(color: Color(0xFFF6C9A9), size: 280),
          ),
          const Positioned(
            right: -90,
            bottom: -40,
            child: _AmbientGlow(color: Color(0xFFF5C9A0), size: 260),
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
                                    child: _IntroPanel(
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
                                    child: _FlowCard(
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
                                _IntroPanel(
                                  stepIndex: _stepIndex,
                                  recommendation: recommendation,
                                  deviceCount: _allDevices.length,
                                ),
                                const SizedBox(height: 20),
                                _FlowCard(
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

class _IntroPanel extends StatelessWidget {
  const _IntroPanel({
    required this.stepIndex,
    required this.recommendation,
    required this.deviceCount,
  });

  final int stepIndex;
  final PlanRecommendation recommendation;
  final int deviceCount;

  static const _stepTitles = [
    'Welcome',
    'Check devices',
    'Peak usage',
    'Recommendation',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(30),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(36),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF3D7BC), Color(0xFFF9EAD8), Color(0xFFF7F2EB)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 32,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: 'Streamsize guide: helps you find the right internet plan for your home.',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text('Streamsize guide'),
            ),
          ),
          const SizedBox(height: 26),
          Text(
            'Find the plan your home actually needs.',
            style: theme.textTheme.displaySmall?.copyWith(
              fontWeight: FontWeight.w700,
              height: 1.05,
            ),
            semanticsLabel: 'Streamsize: find the internet plan your home actually needs.',
          ),
          const SizedBox(height: 12),
          Text(
            'Answer three quick questions — check your devices, describe peak usage, and get a recommendation sized to your household.',
            style: theme.textTheme.titleMedium?.copyWith(height: 1.45),
          ),
          const SizedBox(height: 30),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('What we already know', style: theme.textTheme.titleMedium),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _MetricTile(
                        label: 'Visible devices',
                        value: '$deviceCount',
                        icon: Icons.devices_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _MetricTile(
                        label: 'Current estimate',
                        value: '${recommendation.downloadMbps} Mbps',
                        icon: Icons.speed_rounded,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
          ...List.generate(
            _stepTitles.length,
            (index) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Semantics(
                label: 'Step ${index + 1}: ${_stepTitles[index]}${index < stepIndex ? ' (completed)' : index == stepIndex ? ' (current)' : ''}',
                container: true,
                child: ExcludeSemantics(
                  child: Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: index <= stepIndex ? const Color(0xFFE07A5F) : Colors.white,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '${index + 1}',
                          style: TextStyle(
                            color: index <= stepIndex ? Colors.white : const Color(0xFF5C5468),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(_stepTitles[index], style: theme.textTheme.titleMedium),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 30),
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: const Color(0xFF2D1E2F),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'A gentle nudge',
                  style: TextStyle(color: Color(0xFFF0E0F8)),
                ),
                const SizedBox(height: 8),
                Text(
                  'Most households with your profile do not need gigabit.',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'We will show you what is truly necessary and what is just sales pressure.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: const Color(0xFFF0E0F8),
                    height: 1.45,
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

class _FlowCard extends StatelessWidget {
  const _FlowCard({
    required this.stepIndex,
    required this.child,
    this.onBack,
    this.onNext,
  });

  final int stepIndex;
  final Widget child;
  final VoidCallback? onBack;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final isLast = stepIndex == 3;
    return Container(
      padding: const EdgeInsets.all(30),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(36),
        border: Border.all(color: Colors.white.withValues(alpha: 0.8)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 36,
            offset: Offset(0, 16),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ProgressHeader(stepIndex: stepIndex),
          const SizedBox(height: 28),
          child,
          const SizedBox(height: 28),
          Row(
            children: [
              if (onBack != null)
                Builder(builder: (context) {
                  final backLabel = 'Back to step $stepIndex of 4';
                  return Tooltip(
                    message: backLabel,
                    child: OutlinedButton(
                      onPressed: onBack,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      child: Semantics(
                        label: backLabel,
                        child: const Text('Back'),
                      ),
                    ),
                  );
                }),
              const Spacer(),
              Builder(builder: (context) {
                final nextLabel = isLast ? 'Start over from the beginning' : 'Continue to step ${stepIndex + 2} of 4';
                return Tooltip(
                  message: nextLabel,
                  child: FilledButton(
                    onPressed: onNext,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: Semantics(
                      label: nextLabel,
                      child: Text(isLast ? 'Start over' : 'Continue'),
                    ),
                  ),
                );
              }),
            ],
          ),
        ],
      ),
    );
  }
}

class _WelcomeStep extends StatelessWidget {
  const _WelcomeStep({required this.recommendation, required this.isScanning});

  final PlanRecommendation recommendation;
  final bool isScanning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('A simpler way to size your internet', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 12),
        Text(
          'We will walk you through three quick steps: check what is on your network, tell us about your busiest moments, and get a plain-English recommendation.',
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
        ),
        const SizedBox(height: 26),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: const [
            _FeatureChip(label: 'Quick device check'),
            _FeatureChip(label: 'Peak usage questions'),
            _FeatureChip(label: 'Plain-English results'),
          ],
        ),
        if (isScanning) ...[
          const SizedBox(height: 20),
          Semantics(
            label: 'Scanning your network for devices. Please wait.',
            container: true,
            child: ExcludeSemantics(
              child: Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Text('Scanning your network...', style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 28),
        Semantics(
          label: 'You are close to an answer. Right now tracking toward ${recommendation.planLabel}.',
          container: true,
          child: ExcludeSemantics(
            child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFFF7F0), Color(0xFFF5EDE4)],
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE07A5F),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.wifi_tethering_rounded, color: Colors.white),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('You are already close to an answer', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Text(
                        'Right now, your sample household is tracking toward ${recommendation.planLabel}. Tap Continue to refine that over the next few screens.',
                        style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ),
        ),
      ],
    );
  }
}

class _DevicesStep extends StatelessWidget {
  const _DevicesStep({
    required this.devices,
    required this.isScanning,
    required this.scanFailed,
    required this.refreshFailedRetained,
    required this.platformSupportsScan,
    required this.onCategoryChanged,
    required this.onAddDeviceManually,
    required this.onRescan,
  });

  final List<DetectedDevice> devices;
  final bool isScanning;
  final bool scanFailed;

  /// True when a failed refresh retained the previous device list; the UI
  /// shows a staleness warning alongside the retained devices.
  final bool refreshFailedRetained;
  final bool platformSupportsScan;
  final void Function(DetectedDevice device, DeviceCategory category) onCategoryChanged;
  final VoidCallback onAddDeviceManually;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final highConfidence = devices.where((device) => device.confidence == ConfidenceScore.high).length;
    final wiredCount = devices.where((device) => device.connection == ConnectionType.ethernet).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Review your home scan', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 12),
        Text(
          'We found a few likely devices on the network and grouped them by what they appear to be. You can fine-tune anything that looks off before we make the recommendation.',
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
        ),
        const SizedBox(height: 24),
        if (scanFailed && !isScanning) ...[
          Semantics(
            label:
                'The network scan could not be completed. Check your connection and try again, or add your devices manually below.',
            container: true,
            child: ExcludeSemantics(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7F0),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFFF0E3D8)),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.wifi_off_rounded,
                        size: 40, color: Color(0xFFE07A5F)),
                    const SizedBox(height: 12),
                    Text('Scan could not be completed',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      'The network scan timed out or failed, so we cannot confirm what is on your network. Tap "Rescan network" to try again, or add your devices manually below — the recommendation will still be accurate.',
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (refreshFailedRetained && !isScanning && devices.isNotEmpty) ...[
          Semantics(
            label:
                'The scan could not be refreshed. Showing your last scan; devices may have joined or left since then. Tap Rescan network to try again.',
            container: true,
            child: ExcludeSemantics(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        size: 24, color: Color(0xFFD97706)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Showing your last scan',
                              style: theme.textTheme.titleSmall),
                          const SizedBox(height: 4),
                          Text(
                            'The scan could not be refreshed, so we kept your last results. Devices may have joined or left your network since then. Tap "Rescan network" to try again.',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(height: 1.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (devices.isEmpty && !isScanning && !scanFailed) ...[
          Semantics(
            label: platformSupportsScan
                ? 'No devices detected. The scan finished but found nothing. Add your devices manually below.'
                : 'Network scan not available on this device. Add your devices manually below.',
            container: true,
            child: ExcludeSemantics(
              child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7F0),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFFF0E3D8)),
              ),
              child: Column(
                children: [
                  const Icon(Icons.wifi_find_rounded, size: 40, color: Color(0xFFE07A5F)),
                  const SizedBox(height: 12),
                  Text(
                    platformSupportsScan ? 'No devices detected' : 'Network scan not available',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    platformSupportsScan
                        ? 'The scan finished but found nothing. This can happen on networks with mDNS isolation. Tap "Add a device manually" below to list your devices — the recommendation will still be accurate.'
                        : 'Automatic network scanning is not available on this device. Tap "Add a device manually" below to list your devices — the recommendation will still be accurate.',
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (devices.isNotEmpty || isScanning) ...[
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFFF7F0), Color(0xFFF5E9DC)],
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Scan confidence looks good', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  '$highConfidence of ${devices.length} devices were recognized with high confidence, and $wiredCount appear to be on Ethernet.',
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _MetricTile(
                        label: 'Devices found',
                        value: '${devices.length}',
                        icon: Icons.router_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _MetricTile(
                        label: 'High confidence',
                        value: '$highConfidence',
                        icon: Icons.verified_rounded,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _FeatureChip(label: 'Grouped by device type'),
              _FeatureChip(label: 'Connection hints included'),
              _FeatureChip(label: 'Editable before scoring'),
            ],
          ),
          const SizedBox(height: 24),
          ...devices.map(
            (device) => _DeviceInsightCard(
              device: device,
              onCategoryChanged: (category) => onCategoryChanged(device, category),
            ),
          ),
        ],
        // "Add manually" text link — macOS-native feel; FABs are mobile-native.
        Builder(builder: (context) {
          const addLabel = 'Add a device that the scan may have missed';
          return Tooltip(
            message: addLabel,
            child: TextButton.icon(
              onPressed: onAddDeviceManually,
              icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
              label: Semantics(
                label: addLabel,
                child: const Text('Add a device manually'),
              ),
            ),
          );
        }),
        Builder(builder: (context) {
          const rescanLabel = 'Run the network scan again';
          return Tooltip(
            message: rescanLabel,
            child: TextButton.icon(
              onPressed: isScanning ? null : onRescan,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Semantics(
                label: rescanLabel,
                child: Text(isScanning ? 'Scanning...' : 'Rescan network'),
              ),
            ),
          );
        }),
      ],
    );
  }
}

class _UsageStep extends StatelessWidget {
  const _UsageStep({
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
        _QuestionCounter(
          label: '4K streams at the same time',
          helper: 'Think Netflix, Apple TV+, or sports in ultra HD.',
          value: scenario.simultaneous4kStreams,
          onChanged: onStreams4kChanged,
        ),
        _QuestionCounter(
          label: 'HD streams at the same time',
          helper: 'For TVs or tablets that are not usually streaming in 4K.',
          value: scenario.simultaneousHdStreams,
          onChanged: onStreamsHdChanged,
        ),
        _QuestionCounter(
          label: 'Live video calls',
          helper: 'Zoom, FaceTime, Teams, and similar apps.',
          value: scenario.simultaneousVideoCalls,
          onChanged: onVideoCallsChanged,
        ),
        _QuestionCounter(
          label: 'People working from home',
          helper: 'Includes work calls, cloud apps, and large file sync.',
          value: scenario.remoteWorkers,
          onChanged: onRemoteWorkersChanged,
        ),
        _QuestionCounter(
          label: 'Online gamers',
          helper: 'Gaming does not use huge bandwidth, but it benefits from headroom.',
          value: scenario.onlineGamers,
          onChanged: onOnlineGamersChanged,
        ),
        _QuestionCounter(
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
      ],
    );
  }
}
class _AmbientGlow extends StatelessWidget {
  const _AmbientGlow({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color.withValues(alpha: 0.55), color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}

class _ProgressHeader extends StatelessWidget {
  const _ProgressHeader({required this.stepIndex});

  final int stepIndex;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step ${stepIndex + 1} of 4',
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Text('Step ${stepIndex + 1} of 4', style: Theme.of(context).textTheme.labelLarge),
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(
              4,
              (index) => Expanded(
                child: Container(
                  margin: EdgeInsets.only(right: index == 3 ? 0 : 10),
                  height: 8,
                  decoration: BoxDecoration(
                    color: index <= stepIndex ? const Color(0xFFE07A5F) : const Color(0xFFEFE4D7),
                    borderRadius: BorderRadius.circular(999),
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

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label: $value',
      container: true,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: const Color(0xFFE07A5F)),
              const SizedBox(height: 12),
              Text(label, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 4),
              Text(value, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}


class _DeviceInsightCard extends StatelessWidget {
  const _DeviceInsightCard({
    required this.device,
    required this.onCategoryChanged,
  });

  final DetectedDevice device;
  final ValueChanged<DeviceCategory> onCategoryChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '${device.displayName}, ${device.category.label}, ${device.connection.label}, ${_confidenceCopy(device.confidence)}',
      container: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBF8),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFF0E3D8)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0A000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _CategoryIcon(category: device.category, large: true),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(device.displayName, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(_deviceNarrative(device), style: theme.textTheme.bodyMedium?.copyWith(height: 1.4)),
                    ],
                  ),
                ),
                _ConfidenceBadge(confidence: device.confidence),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _MiniInfoPill(icon: Icons.wifi_rounded, label: device.connection.label),
                _MiniInfoPill(icon: Icons.category_rounded, label: device.category.label),
                _MiniInfoPill(icon: Icons.insights_rounded, label: _confidenceCopy(device.confidence)),
              ],
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<DeviceCategory>(
              initialValue: device.category,
              decoration: const InputDecoration(labelText: 'Looks more like'),
              items: DeviceCategory.values
                  .map(
                    (category) => DropdownMenuItem(
                      value: category,
                      child: Text(category.label),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) {
                  onCategoryChanged(value);
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfidenceBadge extends StatelessWidget {
  const _ConfidenceBadge({required this.confidence});

  final ConfidenceScore confidence;

  @override
  Widget build(BuildContext context) {
    final color = switch (confidence) {
      ConfidenceScore.high => const Color(0xFF3FA56A),
      ConfidenceScore.medium => const Color(0xFFE09A3E),
      ConfidenceScore.low => const Color(0xFFC26A5A),
    };

    return Semantics(
      label: 'Confidence: ${confidence.name}',
      container: true,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            confidence.name,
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

class _MiniInfoPill extends StatelessWidget {
  const _MiniInfoPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: const Color(0xFFE07A5F)),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }
}

String _confidenceCopy(ConfidenceScore confidence) {
  return switch (confidence) {
    ConfidenceScore.high => 'Strong match',
    ConfidenceScore.medium => 'Likely match',
    ConfidenceScore.low => 'Needs review',
  };
}

String _deviceNarrative(DetectedDevice device) {
  final categoryText = switch (device.category) {
    DeviceCategory.tv => 'This looks like a streaming or TV device.',
    DeviceCategory.phone => 'This looks like a phone that joins over Wi-Fi.',
    DeviceCategory.tablet => 'This appears to be a tablet-style device.',
    DeviceCategory.laptop => 'This appears to be a laptop or desktop computer.',
    DeviceCategory.console => 'This resembles a gaming console.',
    DeviceCategory.camera => 'This looks like a camera that may add upload traffic.',
    DeviceCategory.smartHome => 'This appears to be a smart home accessory or speaker.',
    DeviceCategory.nas => 'This appears to be a NAS or network storage device.',
    DeviceCategory.unknown => 'We found something on the network but could not confidently classify it.',
  };
  return '$categoryText ${_confidenceCopy(device.confidence)} based on the scan.';
}

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      container: true,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(999),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0F000000),
                blurRadius: 14,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Text(label),
        ),
      ),
    );
  }
}

class _QuestionCounter extends StatelessWidget {
  const _QuestionCounter({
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

class _CategoryIcon extends StatelessWidget {
  const _CategoryIcon({required this.category, this.large = false});

  final DeviceCategory category;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final icon = switch (category) {
      DeviceCategory.tv => Icons.tv_rounded,
      DeviceCategory.phone => Icons.smartphone_rounded,
      DeviceCategory.tablet => Icons.tablet_mac_rounded,
      DeviceCategory.laptop => Icons.laptop_mac_rounded,
      DeviceCategory.console => Icons.sports_esports_rounded,
      DeviceCategory.camera => Icons.videocam_rounded,
      DeviceCategory.smartHome => Icons.lightbulb_outline_rounded,
      DeviceCategory.nas => Icons.storage_rounded,
      DeviceCategory.unknown => Icons.device_unknown_rounded,
    };

    final size = large ? 52.0 : 42.0;
    final radius = large ? 18.0 : 14.0;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFF3E7D8),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(icon, color: const Color(0xFFE07A5F), size: large ? 26 : 22),
    );
  }
}
