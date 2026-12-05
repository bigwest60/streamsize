import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:streamsize_core/streamsize_core.dart';

/// A persisted scan result, keyed by network so stale device lists are not
/// shown when the user moves to a different network.
///
/// User category corrections live in a separate file (see
/// [ScanCacheService.saveOverrides]): they are network-independent
/// preferences and must never be discarded because a device list expired or
/// a network key changed.
class CachedScan {
  const CachedScan({
    required this.networkKey,
    required this.savedAt,
    required this.devices,
  });

  final String networkKey;
  final DateTime savedAt;
  final List<DetectedDevice> devices;

  Map<String, dynamic> toJson() => {
        'version': 2,
        'networkKey': networkKey,
        'savedAt': savedAt.toIso8601String(),
        'devices': devices
            .map((d) => {
                  'displayName': d.displayName,
                  'category': d.category.name,
                  'confidence': d.confidence.name,
                  'connection': d.connection.name,
                })
            .toList(),
      };

  static CachedScan? fromJson(Map<String, dynamic> json) {
    try {
      final devicesJson = json['devices'] as List<dynamic>? ?? const [];
      final devices = devicesJson.map((raw) {
        final map = raw as Map<String, dynamic>;
        return DetectedDevice(
          displayName: map['displayName'] as String,
          category: DeviceCategory.values.byName(map['category'] as String),
          confidence: ConfidenceScore.values.byName(map['confidence'] as String),
          connection: ConnectionType.values.byName(map['connection'] as String),
        );
      }).toList();

      return CachedScan(
        networkKey: json['networkKey'] as String? ?? '',
        savedAt: DateTime.tryParse(json['savedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        devices: devices,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Persists the last scan result and, separately, the user's category
/// corrections so return visits can show results immediately while a
/// background refresh runs. All failures are non-fatal: the app simply
/// behaves as if no cache exists.
class ScanCacheService {
  ScanCacheService({Future<Directory> Function()? supportDirProvider})
      : _supportDirProvider =
            supportDirProvider ?? getApplicationSupportDirectory;

  /// Cached scans older than this are ignored: mDNS visibility changes and
  /// households reconfigure, so stale device lists must not linger forever.
  static const cacheMaxAge = Duration(days: 7);

  final Future<Directory> Function() _supportDirProvider;

  /// Serializes scan writes so overlapping saves can't interleave or let an
  /// older snapshot land last.
  Future<void> _scanWriteChain = Future<void>.value();

  /// Serializes override writes the same way.
  Future<void> _overrideWriteChain = Future<void>.value();

  Future<File> _scanFile() async {
    final dir = await _supportDirProvider();
    // getApplicationSupportDirectory may return a path that does not exist
    // yet on fresh installs; create it so writes cannot fail silently.
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(p.join(dir.path, 'scan_cache.json'));
  }

  Future<File> _overridesFile() async {
    final dir = await _supportDirProvider();
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(p.join(dir.path, 'scan_overrides.json'));
  }

  /// Identifies the current network as the sorted set of /24 subnets in use
  /// (e.g. "192.168.1.0/24,10.0.0.0/24"), or "unknown" when no interface is
  /// available. Subnet granularity is stable across DHCP host-address changes
  /// and avoids misattributing a cached scan when a VPN or virtual adapter
  /// enumerates first.
  ///
  /// Limitation: two networks sharing the same subnet (common on consumer
  /// routers) still share a key; a platform SSID channel would be needed to
  /// distinguish them.
  Future<String> currentNetworkKey() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: false,
        type: InternetAddressType.IPv4,
      );
      final subnets = <String>{};
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          final parts = address.address.split('.');
          if (parts.length == 4) {
            subnets.add('${parts.take(3).join('.')}.0/24');
          }
        }
      }
      if (subnets.isNotEmpty) {
        final sorted = subnets.toList()..sort();
        return sorted.join(',');
      }
    } catch (_) {
      // Fall through to "unknown".
    }
    return 'unknown';
  }

  /// Loads the persisted scan. Expired scans keep their identity but drop
  /// the device list (too stale to display).
  Future<CachedScan?> loadScan() async {
    try {
      final file = await _scanFile();
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final scan = CachedScan.fromJson(decoded);
      if (scan == null) return null;
      if (DateTime.now().difference(scan.savedAt) > cacheMaxAge) {
        return CachedScan(
          networkKey: scan.networkKey,
          savedAt: scan.savedAt,
          devices: const [],
        );
      }
      return scan;
    } catch (e) {
      debugPrint('ScanCacheService: loadScan failed: $e');
      return null;
    }
  }

  /// Queues [scan] for write; writes are serialized and committed atomically
  /// (temp file + rename) so the newest snapshot always wins intact.
  /// Directory-resolution failures are caught too, keeping cache writes
  /// non-fatal end to end.
  Future<void> saveScan(CachedScan scan) {
    _scanWriteChain = _scanWriteChain.catchError((_) {}).then((_) async {
      try {
        await _writeAtomically(await _scanFile(), scan.toJson());
      } catch (e) {
        debugPrint('ScanCacheService: saveScan failed: $e');
      }
    });
    return _scanWriteChain;
  }

  /// Loads user category corrections. Never expires and is not keyed by
  /// network: these are durable preferences about device names.
  Future<Map<String, DeviceCategory>> loadOverrides() async {
    try {
      final file = await _overridesFile();
      if (!await file.exists()) return {};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return {};
      final result = <String, DeviceCategory>{};
      decoded.forEach((key, value) {
        try {
          result[key] = DeviceCategory.values.byName(value as String);
        } catch (_) {
          // Skip unrecognized entries.
        }
      });
      return result;
    } catch (e) {
      debugPrint('ScanCacheService: loadOverrides failed: $e');
      return {};
    }
  }

  /// Queues [overrides] for write, serialized and atomic like [saveScan].
  Future<void> saveOverrides(Map<String, DeviceCategory> overrides) {
    _overrideWriteChain = _overrideWriteChain.catchError((_) {}).then(
      (_) async {
        try {
          await _writeAtomically(
              await _overridesFile(),
              overrides.map((k, v) => MapEntry(k, v.name)));
        } catch (e) {
          debugPrint('ScanCacheService: saveOverrides failed: $e');
        }
      },
    );
    return _overrideWriteChain;
  }

  Future<void> _writeAtomically(File file, Object json) async {
    try {
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(json), flush: true);
      await temp.rename(file.path);
    } catch (e) {
      debugPrint('ScanCacheService: write failed (${file.path}): $e');
    }
  }
}