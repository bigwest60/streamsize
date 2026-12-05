import 'package:streamsize_core/streamsize_core.dart';

/// Result of a device discovery scan, carrying both the found devices
/// and metadata about whether the platform supports native scanning.
class DiscoveryResult {
  const DiscoveryResult({
    required this.devices,
    required this.platformSupportsScan,
    this.succeeded = true,
  });

  /// Devices found during the scan.
  final List<DetectedDevice> devices;

  /// Whether the current platform supports native mDNS scanning.
  /// When false, [devices] will always be empty and the UI should
  /// prompt the user to add devices manually.
  final bool platformSupportsScan;

  /// Whether the scan completed successfully. False means the scan failed
  /// (e.g. a transient mDNS error); an empty device list with
  /// `succeeded: true` is a genuine "no devices found" result. Callers
  /// should not treat failures as authoritative empty scans.
  final bool succeeded;
}

abstract class DiscoveryService {
  Future<DiscoveryResult> discoverVisibleDevices();
}
