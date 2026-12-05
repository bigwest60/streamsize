import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A persisted snapshot of the optional "current plan" answer: the advertised
/// download tier (Mbps) the user subscribes to and the monthly price they pay.
///
/// Both fields are nullable because the plan question is optional — a user may
/// give a tier without a price, a price without a tier, or skip entirely. A
/// snapshot with no tier carries no usable plan (the core [CurrentPlan] model
/// requires a tier), so [SavedPlan.fromJson] treats it as "nothing saved".
class SavedPlan {
  const SavedPlan({this.downloadMbps, this.monthlyPrice});

  final int? downloadMbps;
  final double? monthlyPrice;

  Map<String, dynamic> toJson() => {
        'version': 1,
        'downloadMbps': downloadMbps,
        'monthlyPrice': monthlyPrice,
      };

  static SavedPlan? fromJson(Map<String, dynamic> json) {
    try {
      final tier = (json['downloadMbps'] as num?)?.toInt();
      if (tier == null) return null;
      final price = (json['monthlyPrice'] as num?)?.toDouble();
      return SavedPlan(downloadMbps: tier, monthlyPrice: price);
    } catch (_) {
      return null;
    }
  }
}

/// Persists the user's optional current-plan answer so it survives restarts,
/// mirroring `ScanCacheService`'s durability rules: atomic writes (temp file +
/// rename), a serialized write chain so the newest snapshot wins intact, and
/// non-fatal failures end to end (the app simply behaves as if no plan was
/// saved — important because `path_provider` is unavailable in widget tests).
///
/// Unlike the scan cache, the plan is not keyed by network and never expires:
/// it is a durable, network-independent preference about the user's
/// subscription, in the same category as the category overrides.
class PlanPreferenceService {
  PlanPreferenceService({Future<Directory> Function()? supportDirProvider})
      : _supportDirProvider =
            supportDirProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirProvider;

  /// Serializes plan writes so overlapping saves can't interleave or let an
  /// older snapshot land last.
  Future<void> _writeChain = Future<void>.value();

  Future<File> _planFile() async {
    final dir = await _supportDirProvider();
    // getApplicationSupportDirectory may return a path that does not exist
    // yet on fresh installs; create it so writes cannot fail silently.
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(p.join(dir.path, 'plan_preference.json'));
  }

  /// Loads the persisted plan. Returns null when nothing was saved, the file
  /// is corrupt, the snapshot has no tier, or storage is unavailable.
  Future<SavedPlan?> loadPlan() async {
    try {
      final file = await _planFile();
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return SavedPlan.fromJson(decoded);
    } catch (e) {
      debugPrint('PlanPreferenceService: loadPlan failed: $e');
      return null;
    }
  }

  /// Queues [plan] for write; writes are serialized and committed atomically
  /// (temp file + rename) so the newest snapshot always wins intact.
  /// Directory-resolution failures are caught too, keeping plan writes
  /// non-fatal end to end.
  Future<void> savePlan(SavedPlan plan) {
    _writeChain = _writeChain.catchError((_) {}).then((_) async {
      try {
        await _writeAtomically(await _planFile(), plan.toJson());
      } catch (e) {
        debugPrint('PlanPreferenceService: savePlan failed: $e');
      }
    });
    return _writeChain;
  }

  Future<void> _writeAtomically(File file, Object json) async {
    try {
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(json), flush: true);
      await temp.rename(file.path);
    } catch (e) {
      debugPrint('PlanPreferenceService: write failed (${file.path}): $e');
    }
  }
}