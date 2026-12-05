import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:multicast_dns/multicast_dns.dart';
import 'device_classifier.dart';
import 'discovery_service.dart';

/// Pure-Dart mDNS discovery for Windows and Linux desktops.
///
/// Uses the [multicast_dns] package to browse the same five Bonjour
/// service types as the macOS Swift plugin.  On non-macOS platforms
/// that support the `multicast_dns` package (Windows, Linux), this
/// provides real network discovery without native code.
///
/// TXT-record inspection (the NAS heuristic) is not available through
/// [multicast_dns], so all `_smb` responders are classified as `laptop`
/// with medium confidence — the same safe default the macOS plugin uses
/// when the `model=` TXT key is absent.
class DartMDNSDiscoveryService implements DiscoveryService {
  /// Service types to scan, matching the macOS Swift plugin. Public so
  /// tests can assert the scan list stays in sync with the classifier's
  /// recognized types.
  static const serviceTypes = [
    '_airplay._tcp',
    '_googlecast._tcp',
    '_hap._tcp',
    '_raop._tcp',
    '_smb._tcp',
    '_rokus._tcp',
    '_sonos._tcp',
    '_ipp._tcp',
    '_printer._tcp',
    '_pdl-datastream._tcp',
    '_uscan._tcp',
  ];

  /// Per-lookup timeout for each mDNS service-type query.
  static const _lookupTimeout = Duration(seconds: 5);

  /// Overall scan deadline. Must exceed [_lookupTimeout] with margin so the
  /// per-lookup streams can close normally (fire `onDone`) after their own
  /// timers expire. Without margin, scheduling jitter can let the overall
  /// deadline win the race, marking a healthy scan as failed
  /// (`succeeded: false`) and discarding its devices.
  static const _overallDeadline = Duration(seconds: 6);

  /// Whether the current platform supports the [multicast_dns] package.
  /// This is false on macOS (which uses the native Swift plugin) and on
  /// the web; true on Windows and Linux.
  static bool get isPlatformSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
       defaultTargetPlatform == TargetPlatform.linux);

  @override
  Future<DiscoveryResult> discoverVisibleDevices() async {
    if (!isPlatformSupported) {
      return const DiscoveryResult(devices: [], platformSupportsScan: false);
    }

    final client = MDnsClient();
    try {
      await client.start();

      final seen = <String>{};
      final List<String> serviceNames = [];
      final subscriptions = <StreamSubscription<PtrResourceRecord>>[];
      final completer = Completer<void>();
      var pending = serviceTypes.length;
      var lookupErrors = 0;
      var completedNormally = false;

      // Run all service-type lookups concurrently.
      for (final serviceType in serviceTypes) {
        final sub = client
            .lookup<PtrResourceRecord>(
              ResourceRecordQuery.serverPointer('$serviceType.local'),
              timeout: _lookupTimeout,
            )
            .listen(
              (ptr) {
                final name = ptr.domainName;
                if (seen.add(name)) {
                  serviceNames.add(name);
                }
              },
              onDone: () {
                pending--;
                if (pending == 0 && !completer.isCompleted) {
                  completer.complete();
                }
              },
              onError: (_) {
                // An individual lookup error means the device list for
                // that service type is incomplete: track it so the result
                // is not reported as authoritative.
                lookupErrors++;
                pending--;
                if (pending == 0 && !completer.isCompleted) {
                  completer.complete();
                }
              },
              cancelOnError: true,
            );
        subscriptions.add(sub);
      }

      // Wait for all lookups to complete, or the overall deadline (which
      // carries margin past the per-lookup timeout so healthy scans are not
      // discarded — see [_overallDeadline]).
      await Future.any([
        completer.future.then((_) => completedNormally = true),
        Future<void>.delayed(_overallDeadline),
      ]);

      await Future.wait(subscriptions.map((sub) => sub.cancel()));

      return DiscoveryResult(
        // Deduplicate: one physical device can advertise several service
        // types (e.g. a printer on _ipp and _printer) and must be counted
        // once, not once per service type.
        devices: deduplicateDevices(serviceNames.map(classifyDevice)),
        platformSupportsScan: true,
        // The result is authoritative only when every lookup completed
        // without error and within the deadline; otherwise the device list
        // is partial and must not replace valid cached results.
        succeeded: lookupErrors == 0 && completedNormally,
      );
    } catch (_) {
      // Platform supports scan but the operation failed at runtime.
      // Return empty devices with platformSupportsScan=true so the UI
      // shows "no devices found" rather than "scan not available",
      // but flag the failure so callers can keep cached results.
      return const DiscoveryResult(
        devices: [],
        platformSupportsScan: true,
        succeeded: false,
      );
    } finally {
      client.stop();
    }
  }
}
