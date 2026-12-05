import 'package:material_ui/material_ui.dart';
import 'package:streamsize_core/streamsize_core.dart';

/// Category glyph in a rounded tile.
class CategoryIcon extends StatelessWidget {
  const CategoryIcon({super.key, required this.category, this.large = false});

  final DeviceCategory category;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final icon = switch (category) {
      DeviceCategory.tv => Icons.tv_rounded,
      DeviceCategory.phone => Icons.smartphone_rounded,
      DeviceCategory.tablet => Icons.tablet_mac_rounded,
      DeviceCategory.laptop => Icons.laptop_mac_rounded,
      DeviceCategory.console => Icons.sports_esports_rounded,
      DeviceCategory.camera => Icons.videocam_rounded,
      DeviceCategory.smartHome => Icons.lightbulb_outline_rounded,
      DeviceCategory.nas => Icons.storage_rounded,
      DeviceCategory.printer => Icons.print_rounded,
      DeviceCategory.unknown => Icons.device_unknown_rounded,
    };

    final size = large ? 52.0 : 42.0;
    final radius = large ? 18.0 : 14.0;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFF3E7D8),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(icon, color: const Color(0xFFE07A5F), size: large ? 26 : 22),
    );
  }
}