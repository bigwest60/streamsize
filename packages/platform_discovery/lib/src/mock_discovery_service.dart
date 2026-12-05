import 'package:flutter/foundation.dart';
import 'package:streamsize_core/streamsize_core.dart';

import 'discovery_service.dart';

/// Deterministic sample device list used by widget tests and demo runs.
///
/// Marked [visibleForTesting] so it can never be wired into a production
/// scan path by accident: real scans go through [MDNSDiscoveryService].
@visibleForTesting
class MockDiscoveryService implements DiscoveryService {
  const MockDiscoveryService();

  @override
  Future<DiscoveryResult> discoverVisibleDevices() async {
    return const DiscoveryResult(
      devices: [
        DetectedDevice(
          displayName: 'Living Room Apple TV',
          category: DeviceCategory.tv,
          confidence: ConfidenceScore.high,
          connection: ConnectionType.ethernet,
        ),
        DetectedDevice(
          displayName: 'Office MacBook Pro',
          category: DeviceCategory.laptop,
          confidence: ConfidenceScore.high,
          connection: ConnectionType.wifi,
        ),
        DetectedDevice(
          displayName: 'Hallway Camera',
          category: DeviceCategory.camera,
          confidence: ConfidenceScore.medium,
          connection: ConnectionType.wifi,
        ),
        DetectedDevice(
          displayName: 'Bedroom iPhone',
          category: DeviceCategory.phone,
          confidence: ConfidenceScore.medium,
          connection: ConnectionType.wifi,
        ),
        DetectedDevice(
          displayName: 'Kitchen Speaker',
          category: DeviceCategory.smartHome,
          confidence: ConfidenceScore.low,
          connection: ConnectionType.wifi,
        ),
      ],
      platformSupportsScan: true,
    );
  }
}
