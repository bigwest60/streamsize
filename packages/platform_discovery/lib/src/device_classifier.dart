import 'package:streamsize_core/streamsize_core.dart';

/// Shared device-classification logic used by both [MDNSDiscoveryService]
/// (macOS Swift plugin) and [DartMDNSDiscoveryService] (pure-Dart fallback).
///
/// Parses a Bonjour service name of the form `hostname._type._tcp[.local]`
/// and returns a [DetectedDevice] with the appropriate category, confidence,
/// and default Wi-Fi connection type.
DetectedDevice classifyDevice(String serviceName) {
  final hostname = _serviceInstanceName(serviceName);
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

/// Extracts the service instance name from a Bonjour service name of the
/// form `<instance>._<service-type>._<tcp|udp>[.domain]`.
///
/// The instance name is everything before the first `._` that begins the
/// service-type token. This preserves dots *within* the instance name, so
/// `Office.Printer` and `Office.TV` stay distinct. The previous
/// `split('.').first` heuristic truncated both to `Office`, which made two
/// distinct devices collide on display name and get merged by
/// [deduplicateDevices] — understating the device count. Falls back to the
/// first dot-separated component when no `._` marker is present.
String _serviceInstanceName(String serviceName) {
  final marker = serviceName.indexOf('._');
  if (marker > 0) {
    return serviceName.substring(0, marker);
  }
  return serviceName.split('.').first;
}

/// Deduplicates devices that advertise more than one Bonjour service type.
///
/// A single physical device can respond on several service types at once
/// (a printer on `_ipp` and `_printer`, an Apple TV on `_airplay` and
/// `_raop`). Each response would otherwise become its own [DetectedDevice]
/// and be counted multiple times in the recommendation — even though the
/// service types classify the same host into different categories (e.g.
/// `_airplay` → tv vs `_raop` → smartHome).
///
/// Resolution is deterministic and independent of discovery timing: records
/// are grouped by host name (case-insensitive) and the most informative
/// classification wins, ranked by [_categorySpecificityRank] then by
/// confidence. For same-host collisions this prefers `tv` over `smartHome`
/// (an Apple TV seen on `_raop` before `_airplay` is still a TV); devices
/// whose service types use different host names (e.g. Sonos) are not
/// collapsed — see the limitation below.
///
/// Limitation: this matches on the advertised host name, not a resolved
/// device identity (IP address). Two services of one device that use
/// different host names are not collapsed, and two distinct devices sharing
/// a host name would be. Full identity dedup requires A/AAAA resolution on
/// both discovery paths (including the native Swift plugin) — see TODOS.md.
///
/// Retaining same-name records whose categories differ — instead of merging
/// them — was considered and rejected: a single multi-endpoint device (an
/// Apple TV on `_airplay` + `_raop`, a Sonos on `_sonos` + `_airplay`) would
/// be split into phantom devices, inflating the count and showing the user a
/// device they do not own. A genuinely distinct TV-and-speaker pair sharing
/// one name is category-indistinguishable from those single devices, so no
/// heuristic short of a resolved identity can separate the two cases; we
/// merge on the advertised name and accept the residual ambiguity.
List<DetectedDevice> deduplicateDevices(Iterable<DetectedDevice> devices) {
  // Specificity rank: lower is more informative for a same-host collision.
  // TV/streamer and storage/compute devices carry more meaningful load
  // profiles than generic smart-home IoT; unknown is least informative.
  int rank(DeviceCategory category) => switch (category) {
        DeviceCategory.tv => 0,
        DeviceCategory.nas => 1,
        DeviceCategory.laptop => 2,
        DeviceCategory.console => 3,
        DeviceCategory.printer => 4,
        DeviceCategory.camera => 5,
        DeviceCategory.phone => 6,
        DeviceCategory.tablet => 7,
        DeviceCategory.smartHome => 8,
        DeviceCategory.unknown => 9,
      };

  final byHost = <String, DetectedDevice>{};
  for (final device in devices) {
    final key = device.displayName.trim().toLowerCase();
    final existing = byHost[key];
    if (existing == null ||
        rank(device.category) < rank(existing.category) ||
        (rank(device.category) == rank(existing.category) &&
            device.confidence.index > existing.confidence.index)) {
      byHost[key] = device;
    }
  }
  return byHost.values.toList();
}
