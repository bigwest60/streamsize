import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streamsize_core/streamsize_core.dart';
import 'package:streamsize_platform_discovery/streamsize_platform_discovery.dart';
import 'package:streamsize_platform_discovery/src/device_classifier.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('classifyDevice', () {
    test('_airplay._tcp → tv / high', () {
      final d = classifyDevice('AppleTV._airplay._tcp.local');
      expect(d.category, DeviceCategory.tv);
      expect(d.confidence, ConfidenceScore.high);
      expect(d.displayName, 'AppleTV');
    });

    test('_googlecast._tcp → tv / high', () {
      final d = classifyDevice('Chromecast._googlecast._tcp.local');
      expect(d.category, DeviceCategory.tv);
      expect(d.confidence, ConfidenceScore.high);
    });

    test('_raop._tcp → smartHome / high (AirPlay speaker / HomePod)', () {
      final d = classifyDevice('HomePod._raop._tcp.local');
      expect(d.category, DeviceCategory.smartHome);
      expect(d.confidence, ConfidenceScore.high);
    });

    test('_hap._tcp → smartHome / high (HomeKit accessory)', () {
      final d = classifyDevice('BridgeLamp._hap._tcp.local');
      expect(d.category, DeviceCategory.smartHome);
      expect(d.confidence, ConfidenceScore.high);
    });

    test('_smb._tcp → laptop / medium (Mac with File Sharing)', () {
      final d = classifyDevice("Bill's MacBook Pro._smb._tcp.local");
      expect(d.category, DeviceCategory.laptop);
      expect(d.confidence, ConfidenceScore.medium);
    });

    test('_nas._tcp → nas / low (Swift NAS heuristic)', () {
      final d = classifyDevice('Synology._nas._tcp.local');
      expect(d.category, DeviceCategory.nas);
      expect(d.confidence, ConfidenceScore.low);
    });

    test('_rokus._tcp → tv / high (Roku player)', () {
      final d = classifyDevice('RokuExpress._rokus._tcp.local');
      expect(d.category, DeviceCategory.tv);
      expect(d.confidence, ConfidenceScore.high);
    });

    test('_sonos._tcp → smartHome / high (Sonos speaker)', () {
      final d = classifyDevice('KitchenSonos._sonos._tcp.local');
      expect(d.category, DeviceCategory.smartHome);
      expect(d.confidence, ConfidenceScore.high);
    });

    test('_ipp._tcp → printer / high', () {
      final d = classifyDevice('OfficePrinter._ipp._tcp.local');
      expect(d.category, DeviceCategory.printer);
      expect(d.confidence, ConfidenceScore.high);
    });

    test('_printer._tcp → printer / high', () {
      final d = classifyDevice('OldPrinter._printer._tcp.local');
      expect(d.category, DeviceCategory.printer);
      expect(d.confidence, ConfidenceScore.high);
    });

    test('_pdl-datastream._tcp → printer / high', () {
      final d = classifyDevice('LaserJet._pdl-datastream._tcp.local');
      expect(d.category, DeviceCategory.printer);
      expect(d.confidence, ConfidenceScore.high);
    });

    test('unknown service type → unknown / low', () {
      final d = classifyDevice('SomeDevice._http._tcp.local');
      expect(d.category, DeviceCategory.unknown);
      expect(d.confidence, ConfidenceScore.low);
    });

    test('preserves dots within the service instance name', () {
      // The instance name is everything before the `._<type>` marker; dots
      // inside it must survive so distinct devices do not collide.
      final d = classifyDevice('Office.Printer._ipp._tcp.local');
      expect(d.displayName, 'Office.Printer');
      expect(d.category, DeviceCategory.printer);
    });
  });

  group('DartMDNSDiscoveryService.serviceTypes', () {
    test('includes every printer service type the classifier recognizes', () {
      // The scan list must stay in sync with classifyDevice: a type the
      // classifier recognizes but the scan never subscribes to is dead code.
      const recognized = [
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
      for (final type in recognized) {
        expect(DartMDNSDiscoveryService.serviceTypes, contains(type),
            reason: 'scan list is missing $type');
      }
    });
  });

  group('DartMDNSDiscoveryService.isPlatformSupported', () {
    test('returns bool', () {
      expect(DartMDNSDiscoveryService.isPlatformSupported, isA<bool>());
    });
  });

  group('deduplicateDevices', () {
    test('collapses one device advertising multiple service types', () {
      // A printer responding on both _ipp and _printer must count once.
      final devices = [
        classifyDevice('OfficePrinter._ipp._tcp.local'),
        classifyDevice('OfficePrinter._printer._tcp.local'),
        classifyDevice('LivingRoomAppleTV._airplay._tcp.local'),
      ];
      final deduped = deduplicateDevices(devices);
      expect(deduped.length, 2);
      expect(deduped.where((d) => d.category == DeviceCategory.printer).length, 1);
    });

    test('resolves competing classifications deterministically, not by scan order', () {
      // An Apple TV seen on _raop (smartHome) before _airplay (tv) must
      // still be a TV regardless of which lookup returned first.
      final raopFirst = deduplicateDevices([
        classifyDevice('AppleTV._raop._tcp.local'),
        classifyDevice('AppleTV._airplay._tcp.local'),
      ]);
      final airplayFirst = deduplicateDevices([
        classifyDevice('AppleTV._airplay._tcp.local'),
        classifyDevice('AppleTV._raop._tcp.local'),
      ]);
      expect(raopFirst.single.category, DeviceCategory.tv);
      expect(airplayFirst.single.category, DeviceCategory.tv);
    });

    test('keeps distinct devices with similar names', () {
      final devices = [
        classifyDevice('Printer._ipp._tcp.local'),
        classifyDevice('OfficePrinter._ipp._tcp.local'),
      ];
      expect(deduplicateDevices(devices).length, 2);
    });

    test('matches host names case-insensitively', () {
      final devices = [
        classifyDevice('OfficePrinter._ipp._tcp.local'),
        classifyDevice('officeprinter._printer._tcp.local'),
      ];
      expect(deduplicateDevices(devices).length, 1);
    });

    test('does not collapse services of one device under different host names', () {
      // Documented limitation: Sonos advertises _sonos as "Sonos-Kitchen"
      // but its AirPlay endpoint as "Kitchen". Host-name dedup cannot see
      // through that; resolved-IP dedup is tracked in TODOS.md.
      final devices = [
        classifyDevice('Sonos-Kitchen._sonos._tcp.local'),
        classifyDevice('Kitchen._airplay._tcp.local'),
      ];
      expect(deduplicateDevices(devices).length, 2);
    });

    test('keeps distinct devices whose instance names share a dot prefix', () {
      // Regression: `Office.Printer` and `Office.TV` used to truncate to the
      // same display name ("Office") and merge into one device. The full
      // instance name is now preserved, so they stay distinct.
      final devices = [
        classifyDevice('Office.Printer._ipp._tcp.local'),
        classifyDevice('Office.TV._airplay._tcp.local'),
      ];
      final deduped = deduplicateDevices(devices);
      expect(deduped.length, 2);
      expect(deduped.map((d) => d.displayName).toSet(), {'Office.Printer', 'Office.TV'});
    });
  });

  group('DartMDNSDiscoveryService.discoverVisibleDevices', () {
    test('returns platformSupportsScan=false on macos', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final sut = DartMDNSDiscoveryService();
      final result = await sut.discoverVisibleDevices();
      expect(result.platformSupportsScan, isFalse);
      expect(result.devices, isEmpty);
    });

    test('returns platformSupportsScan=false on non-desktop platforms', () async {
      // Default platform is android; isPlatformSupported is false.
      final sut = DartMDNSDiscoveryService();
      final result = await sut.discoverVisibleDevices();
      expect(result.platformSupportsScan, isFalse);
      expect(result.devices, isEmpty);
    });
  });
}
