import 'package:material_ui/material_ui.dart';
import 'package:streamsize_core/streamsize_core.dart';

import 'category_icon.dart';
import 'feature_chip.dart';
import 'metric_tile.dart';

/// Step 2: review the scanned devices, correct categories, add devices
/// manually, or rescan.
class DevicesStep extends StatelessWidget {
  const DevicesStep({
    super.key,
    required this.devices,
    required this.isScanning,
    required this.scanFailed,
    required this.refreshFailedRetained,
    required this.platformSupportsScan,
    required this.onCategoryChanged,
    required this.onAddDeviceManually,
    required this.onRescan,
  });

  final List<DetectedDevice> devices;
  final bool isScanning;
  final bool scanFailed;

  /// True when a failed refresh retained the previous device list; the UI
  /// shows a staleness warning alongside the retained devices.
  final bool refreshFailedRetained;
  final bool platformSupportsScan;
  final void Function(DetectedDevice device, DeviceCategory category) onCategoryChanged;
  final VoidCallback onAddDeviceManually;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final highConfidence = devices.where((device) => device.confidence == ConfidenceScore.high).length;
    final wiredCount = devices.where((device) => device.connection == ConnectionType.ethernet).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Review your home scan', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 12),
        Text(
          'We found a few likely devices on the network and grouped them by what they appear to be. You can fine-tune anything that looks off before we make the recommendation.',
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
        ),
        const SizedBox(height: 24),
        if (scanFailed && !isScanning) ...[
          Semantics(
            label:
                'The network scan could not be completed. Check your connection and try again, or add your devices manually below.',
            container: true,
            child: ExcludeSemantics(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7F0),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFFF0E3D8)),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.wifi_off_rounded,
                        size: 40, color: Color(0xFFE07A5F)),
                    const SizedBox(height: 12),
                    Text('Scan could not be completed',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      'The network scan timed out or failed, so we cannot confirm what is on your network. Tap "Rescan network" to try again, or add your devices manually below — the recommendation will still be accurate.',
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (refreshFailedRetained && !isScanning && devices.isNotEmpty) ...[
          Semantics(
            label:
                'The scan could not be refreshed. Showing your last scan; devices may have joined or left since then. Tap Rescan network to try again.',
            container: true,
            child: ExcludeSemantics(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        size: 24, color: Color(0xFFD97706)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Showing your last scan',
                              style: theme.textTheme.titleSmall),
                          const SizedBox(height: 4),
                          Text(
                            'The scan could not be refreshed, so we kept your last results. Devices may have joined or left your network since then. Tap "Rescan network" to try again.',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(height: 1.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (devices.isEmpty && !isScanning && !scanFailed) ...[
          Semantics(
            label: platformSupportsScan
                ? 'No devices detected. The scan finished but found nothing. Add your devices manually below.'
                : 'Network scan not available on this device. Add your devices manually below.',
            container: true,
            child: ExcludeSemantics(
              child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7F0),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFFF0E3D8)),
              ),
              child: Column(
                children: [
                  const Icon(Icons.wifi_find_rounded, size: 40, color: Color(0xFFE07A5F)),
                  const SizedBox(height: 12),
                  Text(
                    platformSupportsScan ? 'No devices detected' : 'Network scan not available',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    platformSupportsScan
                        ? 'The scan finished but found nothing. This can happen on networks with mDNS isolation. Tap "Add a device manually" below to list your devices — the recommendation will still be accurate.'
                        : 'Automatic network scanning is not available on this device. Tap "Add a device manually" below to list your devices — the recommendation will still be accurate.',
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (devices.isNotEmpty || isScanning) ...[
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFFF7F0), Color(0xFFF5E9DC)],
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Scan confidence looks good', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  '$highConfidence of ${devices.length} devices were recognized with high confidence, and $wiredCount appear to be on Ethernet.',
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: MetricTile(
                        label: 'Devices found',
                        value: '${devices.length}',
                        icon: Icons.router_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: MetricTile(
                        label: 'High confidence',
                        value: '$highConfidence',
                        icon: Icons.verified_rounded,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          const Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FeatureChip(label: 'Grouped by device type'),
              FeatureChip(label: 'Connection hints included'),
              FeatureChip(label: 'Editable before scoring'),
            ],
          ),
          const SizedBox(height: 24),
          ...devices.map(
            (device) => DeviceInsightCard(
              device: device,
              onCategoryChanged: (category) => onCategoryChanged(device, category),
            ),
          ),
        ],
        // "Add manually" text link — macOS-native feel; FABs are mobile-native.
        Builder(builder: (context) {
          const addLabel = 'Add a device that the scan may have missed';
          return Tooltip(
            message: addLabel,
            child: TextButton.icon(
              onPressed: onAddDeviceManually,
              icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
              label: Semantics(
                label: addLabel,
                child: const Text('Add a device manually'),
              ),
            ),
          );
        }),
        Builder(builder: (context) {
          const rescanLabel = 'Run the network scan again';
          return Tooltip(
            message: rescanLabel,
            child: TextButton.icon(
              onPressed: isScanning ? null : onRescan,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Semantics(
                label: rescanLabel,
                child: Text(isScanning ? 'Scanning...' : 'Rescan network'),
              ),
            ),
          );
        }),
      ],
    );
  }
}

/// One scanned device: icon, narrative, confidence badge, and a category
/// override dropdown.
class DeviceInsightCard extends StatelessWidget {
  const DeviceInsightCard({
    super.key,
    required this.device,
    required this.onCategoryChanged,
  });

  final DetectedDevice device;
  final ValueChanged<DeviceCategory> onCategoryChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '${device.displayName}, ${device.category.label}, ${device.connection.label}, ${deviceConfidenceCopy(device.confidence)}',
      container: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBF8),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFF0E3D8)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0A000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CategoryIcon(category: device.category, large: true),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(device.displayName, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(deviceNarrative(device), style: theme.textTheme.bodyMedium?.copyWith(height: 1.4)),
                    ],
                  ),
                ),
                DeviceConfidenceBadge(confidence: device.confidence),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _MiniInfoPill(icon: Icons.wifi_rounded, label: device.connection.label),
                _MiniInfoPill(icon: Icons.category_rounded, label: device.category.label),
                _MiniInfoPill(icon: Icons.insights_rounded, label: deviceConfidenceCopy(device.confidence)),
              ],
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<DeviceCategory>(
              initialValue: device.category,
              decoration: const InputDecoration(labelText: 'Looks more like'),
              items: DeviceCategory.values
                  .map(
                    (category) => DropdownMenuItem(
                      value: category,
                      child: Text(category.label),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) {
                  onCategoryChanged(value);
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Colored pill showing a device's classification confidence.
class DeviceConfidenceBadge extends StatelessWidget {
  const DeviceConfidenceBadge({super.key, required this.confidence});

  final ConfidenceScore confidence;

  @override
  Widget build(BuildContext context) {
    final color = switch (confidence) {
      ConfidenceScore.high => const Color(0xFF3FA56A),
      ConfidenceScore.medium => const Color(0xFFE09A3E),
      ConfidenceScore.low => const Color(0xFFC26A5A),
    };

    return Semantics(
      label: 'Confidence: ${confidence.name}',
      container: true,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            confidence.name,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      ),
    );
  }
}

class _MiniInfoPill extends StatelessWidget {
  const _MiniInfoPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: const Color(0xFFE07A5F)),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }
}

/// Plain-language confidence label for a device classification.
String deviceConfidenceCopy(ConfidenceScore confidence) {
  return switch (confidence) {
    ConfidenceScore.high => 'Strong match',
    ConfidenceScore.medium => 'Likely match',
    ConfidenceScore.low => 'Needs review',
  };
}

/// One-sentence description of what a detected device appears to be.
String deviceNarrative(DetectedDevice device) {
  final categoryText = switch (device.category) {
    DeviceCategory.tv => 'This looks like a streaming or TV device.',
    DeviceCategory.phone => 'This looks like a phone that joins over Wi-Fi.',
    DeviceCategory.tablet => 'This appears to be a tablet-style device.',
    DeviceCategory.laptop => 'This appears to be a laptop or desktop computer.',
    DeviceCategory.console => 'This resembles a gaming console.',
    DeviceCategory.camera => 'This looks like a camera that may add upload traffic.',
    DeviceCategory.smartHome => 'This appears to be a smart home accessory or speaker.',
    DeviceCategory.nas => 'This appears to be a NAS or network storage device.',
    DeviceCategory.printer => 'This appears to be a printer or multifunction device.',
    DeviceCategory.unknown => 'We found something on the network but could not confidently classify it.',
  };
  return '$categoryText ${deviceConfidenceCopy(device.confidence)} based on the scan.';
}