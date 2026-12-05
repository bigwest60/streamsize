import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:streamsize_core/streamsize_core.dart';

/// A previously persisted scan result, keyed by network so stale device
/// lists are not shown when the user moves to a different network.
class CachedScan {
  const CachedScan({
    required this.networkKey,
    required this.savedAt,
    required this.devices,
    required this.overrides,
  });

  final String networkKey;
  final DateTime savedAt;
  final List<DetectedDevice> devices;

  /// User category corrections keyed by device display name.
  final Map<String, DeviceCategory> overrides;

  Map<String, dynamic> toJson() => {
        'version': 1,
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
        'overrides': overrides.map((k, v) => MapEntry(k, v.name)),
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

      final overridesJson =
          json['overrides'] as Map<String, dynamic>? ?? const {};
      final overrides = <String, DeviceCategory>{};
      overridesJson.forEach((key, value) {
        overrides[key] = DeviceCategory.values.byName(value as String);
      });

      return CachedScan(
        networkKey: json['networkKey'] as String? ?? '',
        savedAt: DateTime.tryParse(json['savedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        devices: devices,
        overrides: overrides,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Persists the last scan result + user category corrections to a local JSON
/// file so return visits can show results immediately while a background
/// refresh runs. All failures are non-fatal: the app simply behaves as if
/// no cache exists.
class ScanCacheService {
  ScanCacheService({Future<Directory> Function()? supportDirProvider})
      : _supportDirProvider =
            supportDirProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirProvider;

  Future<File> _cacheFile() async {
    final dir = await _supportDirProvider();
    return File(p.join(dir.path, 'scan_cache.json'));
  }

  /// Returns the /24 prefix of the first non-loopback IPv4 address
  /// (e.g. "192.168.1"), or "unknown" when no interface is available.
  Future<String> currentNetworkKey() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: false,
        type: InternetAddressType.IPv4,
      );
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          final parts = address.address.split('.');
          if (parts.length == 4) return parts.take(3).join('.');
        }
      }
    } catch (_) {
      // Fall through to "unknown".
    }
    return 'unknown';
  }

  Future<CachedScan?> load() async {
    try {
      final file = await _cacheFile();
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return CachedScan.fromJson(decoded);
    } catch (e) {
      debugPrint('ScanCacheService: load failed: $e');
      return null;
    }
  }

  Future<void> save(CachedScan scan) async {
    try {
      final file = await _cacheFile();
      await file.writeAsString(jsonEncode(scan.toJson()), flush: true);
    } catch (e) {
      debugPrint('ScanCacheService: save failed: $e');
    }
  }
}