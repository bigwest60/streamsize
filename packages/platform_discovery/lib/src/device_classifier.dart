import 'package:streamsize_core/streamsize_core.dart';

/// Shared device-classification logic used by both [MDNSDiscoveryService]
/// (macOS Swift plugin) and [DartMDNSDiscoveryService] (pure-Dart fallback).
///
/// Parses a Bonjour service name of the form `hostname._type._tcp[.local]`
/// and returns a [DetectedDevice] with the appropriate category, confidence,
/// and default Wi-Fi connection type.
DetectedDevice classifyDevice(String serviceName) {
  final hostname = serviceName.split('.').first;
  DeviceCategory category;
  ConfidenceScore confidence;

  if (serviceName.contains('_airplay._tcp') ||
      serviceName.contains('_googlecast._tcp') ||
      serviceName.contains('_rokus._tcp')) {
    // Apple TV / AirPlay receivers, Chromecast / Android TV, Roku.
    category = DeviceCategory.tv;
    confidence = ConfidenceScore.high;
  } else if (serviceName.contains('_raop._tcp') ||
      serviceName.contains('_sonos._tcp')) {
    // AirPlay audio (HomePod, speakers) and Sonos players.
    category = DeviceCategory.smartHome;
    confidence = ConfidenceScore.high;
  } else if (serviceName.contains('_hap._tcp')) {
    category = DeviceCategory.smartHome;
    confidence = ConfidenceScore.high;
  } else if (serviceName.contains('_ipp._tcp') ||
      serviceName.contains('_ipps._tcp') ||
      serviceName.contains('_printer._tcp') ||
      serviceName.contains('_pdl-datastream._tcp') ||
      serviceName.contains('_uscan._tcp')) {
    // Internet Printing Protocol and friends: printers and multfunction devices.
    category = DeviceCategory.printer;
    confidence = ConfidenceScore.high;
  } else if (serviceName.contains('_nas._tcp')) {
    category = DeviceCategory.nas;
    confidence = ConfidenceScore.low;
  } else if (serviceName.contains('_smb._tcp')) {
    category = DeviceCategory.laptop;
    confidence = ConfidenceScore.medium;
  } else {
    category = DeviceCategory.unknown;
    confidence = ConfidenceScore.low;
  }

  return DetectedDevice(
    displayName: hostname,
    category: category,
    confidence: confidence,
    connection: ConnectionType.wifi,
  );
}

/// Deduplicates devices that advertise more than one Bonjour service type.
///
/// A single physical device can respond on several service types at once
/// (a printer on `_ipp` and `_printer`, a Sonos player on `_sonos` and
/// `_airplay`, an Apple TV on `_airplay` and `_raop`). Each response would
/// otherwise become its own [DetectedDevice] and be counted multiple times
/// in the recommendation — even though the service types classify the same
/// host into different categories (e.g. `_airplay` → tv vs `_raop` →
/// smartHome). Keeps the first record per host name, matched
/// case-insensitively.
///
/// Limitation: this matches on the advertised host name, not a resolved
/// device identity (IP address). Two services of one device that use
/// different host names (e.g. Sonos on `_sonos` vs its AirPlay name) are
/// not collapsed, and two distinct devices sharing a host name would be.
/// Full identity dedup requires A/AAAA resolution on both discovery paths
/// (including the native Swift plugin) — see TODOS.md.
List<DetectedDevice> deduplicateDevices(Iterable<DetectedDevice> devices) {
  final seen = <String>{};
  final result = <DetectedDevice>[];
  for (final device in devices) {
    final key = device.displayName.trim().toLowerCase();
    if (seen.add(key)) {
      result.add(device);
    }
  }
  return result;
}
