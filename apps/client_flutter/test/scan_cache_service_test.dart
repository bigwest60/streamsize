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
    savedAt: DateTime.now().subtract(const Duration(hours: 1)),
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

  test('expires stale device lists but keeps category corrections',
      () async {
    final stale = CachedScan(
      networkKey: '192.168.1',
      savedAt: DateTime.now().subtract(ScanCacheService.cacheMaxAge +
          const Duration(hours: 1)),
      devices: scan.devices,
      overrides: const {'Living Room TV': DeviceCategory.console},
    );
    await service().save(stale);
    final loaded = await service().load();
    expect(loaded, isNotNull);
    expect(loaded!.devices, isEmpty,
        reason: 'stale device lists must not be displayed');
    expect(loaded.overrides['Living Room TV'], DeviceCategory.console,
        reason: 'user corrections are durable and must survive expiry');
  });

  test('concurrent saves serialize with the newest snapshot winning',
      () async {
    final older = CachedScan(
      networkKey: '192.168.1',
      savedAt: DateTime.now(),
      devices: scan.devices,
      overrides: const {'Living Room TV': DeviceCategory.phone},
    );
    // Both saves queue on the same service instance; the second must commit
    // last and the file must remain valid JSON.
    final svc = service();
    await Future.wait([svc.save(older), svc.save(scan)]);
    final loaded = await service().load();
    expect(loaded, isNotNull);
    expect(loaded!.overrides['Living Room TV'], DeviceCategory.console);
  });
}