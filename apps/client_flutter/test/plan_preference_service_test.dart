import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:streamsize_client/services/plan_preference_service.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plan_pref_test');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  PlanPreferenceService service() =>
      PlanPreferenceService(supportDirProvider: () async => tempDir);

  test('round-trips tier and price', () async {
    await service().savePlan(const SavedPlan(downloadMbps: 300, monthlyPrice: 70));
    final loaded = await service().loadPlan();
    expect(loaded, isNotNull);
    expect(loaded!.downloadMbps, 300);
    expect(loaded.monthlyPrice, 70);
  });

  test('round-trips a tier-only plan (price omitted)', () async {
    await service().savePlan(const SavedPlan(downloadMbps: 940));
    final loaded = await service().loadPlan();
    expect(loaded, isNotNull);
    expect(loaded!.downloadMbps, 940);
    expect(loaded.monthlyPrice, isNull);
  });

  test('returns null when no plan file exists', () async {
    expect(await service().loadPlan(), isNull);
  });

  test('returns null on a corrupt plan file', () async {
    await File('${tempDir.path}/plan_preference.json').writeAsString('{bad json');
    expect(await service().loadPlan(), isNull);
  });

  test('returns null when the snapshot has no tier', () async {
    // A price without a tier is not a usable plan (the core CurrentPlan model
    // requires a tier), so it must load as "nothing saved".
    await File('${tempDir.path}/plan_preference.json')
        .writeAsString('{"version":1,"downloadMbps":null,"monthlyPrice":70}');
    expect(await service().loadPlan(), isNull);
  });

  test('fromJson returns null when tier or price has the wrong type', () {
    // Strict parse (mirrors CachedScan.fromJson): any wrong-typed field fails
    // the cast and the whole snapshot loads as "nothing saved".
    expect(SavedPlan.fromJson({'downloadMbps': 'fast'}), isNull);
    expect(
      SavedPlan.fromJson({'downloadMbps': 300, 'monthlyPrice': 'lots'}),
      isNull,
    );
  });

  test('is non-fatal when the support directory is unavailable', () async {
    // Mirrors path_provider being unavailable (e.g. in widget tests): loads
    // must return null and saves must not throw.
    final svc = PlanPreferenceService(
      supportDirProvider: () async => throw FileSystemException('nope'),
    );
    expect(await svc.loadPlan(), isNull);
    await svc.savePlan(const SavedPlan(downloadMbps: 300, monthlyPrice: 70));
    // Reaching here without throwing is the assertion.
  });

  test('creates missing support directories before writing', () async {
    final nested = Directory('${tempDir.path}/does/not/exist');
    final svc = PlanPreferenceService(supportDirProvider: () async => nested);
    await svc.savePlan(const SavedPlan(downloadMbps: 500, monthlyPrice: 80));
    final loaded = await svc.loadPlan();
    expect(loaded, isNotNull);
    expect(loaded!.downloadMbps, 500);
  });

  test('concurrent saves serialize with the newest snapshot winning',
      () async {
    final svc = service();
    await Future.wait([
      svc.savePlan(const SavedPlan(downloadMbps: 100, monthlyPrice: 50)),
      svc.savePlan(const SavedPlan(downloadMbps: 1000, monthlyPrice: 120)),
    ]);
    final loaded = await svc.loadPlan();
    expect(loaded, isNotNull);
    expect(loaded!.downloadMbps, 1000,
        reason: 'the last queued save must commit last');
    expect(loaded.monthlyPrice, 120);
  });
}