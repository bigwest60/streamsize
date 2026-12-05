import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:streamsize_client/services/scan_cache_service.dart';
import 'package:streamsize_core/streamsize_core.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('scan_cache_test');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  ScanCacheService service() =>
      ScanCacheService(supportDirProvider: () async => tempDir);

  final scan = CachedScan(
    networkKey: '192.168.1',
    savedAt: DateTime.parse('2026-01-01T00:00:00Z'),
    devices: [
      DetectedDevice(
        displayName: 'Living Room TV',
        category: DeviceCategory.tv,
        confidence: ConfidenceScore.high,
        connection: ConnectionType.wifi,
      ),
      DetectedDevice(
        displayName: 'Office NAS',
        category: DeviceCategory.nas,
        confidence: ConfidenceScore.medium,
        connection: ConnectionType.ethernet,
      ),
    ],
    overrides: {'Living Room TV': DeviceCategory.console},
  );

  test('round-trips devices and overrides', () async {
    await service().save(scan);
    final loaded = await service().load();
    expect(loaded, isNotNull);
    expect(loaded!.networkKey, '192.168.1');
    expect(loaded.devices.length, 2);
    expect(loaded.devices.first.displayName, 'Living Room TV');
    expect(loaded.devices.first.category, DeviceCategory.tv);
    expect(loaded.devices.last.connection, ConnectionType.ethernet);
    expect(loaded.overrides['Living Room TV'], DeviceCategory.console);
  });

  test('returns null when no cache file exists', () async {
    expect(await service().load(), isNull);
  });

  test('returns null on corrupt cache file', () async {
    final file = File('${tempDir.path}/scan_cache.json');
    await file.writeAsString('{not valid json');
    expect(await service().load(), isNull);
  });

  test('fromJson returns null for invalid enum values', () {
    final parsed = CachedScan.fromJson({
      'devices': [
        {
          'displayName': 'x',
          'category': 'not-a-category',
          'confidence': 'high',
          'connection': 'wifi',
        },
      ],
    });
    expect(parsed, isNull);
  });
}