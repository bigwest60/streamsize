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
    networkKey: '192.168.1.0/24',
    savedAt: DateTime.now().subtract(const Duration(hours: 1)),
    devices: const [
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
  );

  test('round-trips scan devices', () async {
    await service().saveScan(scan);
    final loaded = await service().loadScan();
    expect(loaded, isNotNull);
    expect(loaded!.networkKey, '192.168.1.0/24');
    expect(loaded.devices.length, 2);
    expect(loaded.devices.first.displayName, 'Living Room TV');
    expect(loaded.devices.first.category, DeviceCategory.tv);
    expect(loaded.devices.last.connection, ConnectionType.ethernet);
  });

  test('round-trips category overrides', () async {
    await service()
        .saveOverrides(const {'Living Room TV': DeviceCategory.console});
    final loaded = await service().loadOverrides();
    expect(loaded['Living Room TV'], DeviceCategory.console);
  });

  test('returns defaults when no cache files exist', () async {
    expect(await service().loadScan(), isNull);
    expect(await service().loadOverrides(), isEmpty);
  });

  test('returns defaults on corrupt cache files', () async {
    await File('${tempDir.path}/scan_cache.json').writeAsString('{bad json');
    await File('${tempDir.path}/scan_overrides.json').writeAsString('nope');
    expect(await service().loadScan(), isNull);
    expect(await service().loadOverrides(), isEmpty);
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
      networkKey: '192.168.1.0/24',
      savedAt: DateTime.now().subtract(ScanCacheService.cacheMaxAge +
          const Duration(hours: 1)),
      devices: scan.devices,
    );
    await service().saveScan(stale);
    await service()
        .saveOverrides(const {'Living Room TV': DeviceCategory.console});

    final loaded = await service().loadScan();
    expect(loaded, isNotNull);
    expect(loaded!.devices, isEmpty,
        reason: 'stale device lists must not be displayed');
    expect(await service().loadOverrides(),
        {'Living Room TV': DeviceCategory.console},
        reason: 'user corrections are durable and must survive expiry');
  });

  test('creates missing support directories before writing', () async {
    final nested = Directory('${tempDir.path}/does/not/exist');
    final svc = ScanCacheService(supportDirProvider: () async => nested);
    await svc.saveScan(scan);
    await svc.saveOverrides(const {'Living Room TV': DeviceCategory.console});
    expect(await svc.loadScan(), isNotNull);
    expect((await svc.loadOverrides())['Living Room TV'], DeviceCategory.console);
  });

  test('concurrent scan saves serialize with the newest snapshot winning',
      () async {
    final older = CachedScan(
      networkKey: '192.168.1.0/24',
      savedAt: DateTime.now(),
      devices: const [
        DetectedDevice(
          displayName: 'Old Device',
          category: DeviceCategory.unknown,
          confidence: ConfidenceScore.low,
          connection: ConnectionType.unknown,
        ),
      ],
    );
    // Both saves queue on the same service instance; the second must commit
    // last and the file must remain valid JSON.
    final svc = service();
    await Future.wait([svc.saveScan(older), svc.saveScan(scan)]);
    final loaded = await svc.loadScan();
    expect(loaded, isNotNull);
    expect(loaded!.devices.first.displayName, 'Living Room TV');
  });
}