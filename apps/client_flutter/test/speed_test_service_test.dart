import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streamsize_client/services/speed_test_service.dart';

void main() {
  test('download skips Cloudflare primary when smoke test fails', () async {
    final requested = <String>[];
    final service = SpeedTestService(
      client: MockClient((request) async {
        requested.add('${request.method} ${request.url}');
        if (request.method == 'HEAD') {
          return http.Response('', 500);
        }
        return http.Response('0' * 1000, 200);
      }),
    );

    await service.measureDownload();

    expect(service.primaryEndpointUnavailable, isTrue);
    expect(
      requested.any((r) => r.contains('__down?measId=0&bytes=10000000')),
      isFalse,
      reason: 'primary measurement must be skipped when endpoint is down',
    );
    expect(
      requested.any((r) => r.contains('proof.ovh.net')),
      isTrue,
      reason: 'OVH fallback should still be attempted',
    );
  });

  test('download uses Cloudflare primary when smoke test passes', () async {
    final requested = <String>[];
    final service = SpeedTestService(
      client: MockClient((request) async {
        requested.add('${request.method} ${request.url}');
        return http.Response('0' * 1000, 200);
      }),
    );

    await service.measureDownload();

    expect(service.primaryEndpointUnavailable, isFalse);
    expect(
      requested.any((r) =>
          r.startsWith('GET https://speed.cloudflare.com/__down') &&
          r.contains('bytes=10000000')),
      isTrue,
    );
  });

  test('upload returns null without hitting Cloudflare when endpoint is down',
      () async {
    final requested = <String>[];
    final service = SpeedTestService(
      client: MockClient((request) async {
        requested.add('${request.method} ${request.url}');
        if (request.method == 'HEAD') {
          return http.Response('', 500);
        }
        return http.Response('0' * 1000, 200);
      }),
    );

    final result = await service.measureUpload();

    expect(result, isNull);
    expect(requested.any((r) => r.startsWith('POST')), isFalse);
  });

  test('smoke test success is cached for the session', () async {
    final requested = <String>[];
    final service = SpeedTestService(
      client: MockClient((request) async {
        requested.add('${request.method} ${request.url}');
        return http.Response('0' * 1000, 200);
      }),
    );

    await service.measureDownload();
    await service.measureDownload();

    expect(
      requested.where((r) => r.startsWith('HEAD')).length,
      1,
      reason: 'successful smoke test should run once per session',
    );
  });

  test('transient probe failures are retried on the next measurement',
      () async {
    final requested = <String>[];
    var endpointOk = false;
    final service = SpeedTestService(
      client: MockClient((request) async {
        requested.add('${request.method} ${request.url}');
        if (request.method == 'HEAD') {
          return http.Response('', endpointOk ? 200 : 500);
        }
        return http.Response('0' * 1000, 200);
      }),
    );

    await service.measureDownload(); // offline: probe fails
    expect(requested.where((r) => r.startsWith('HEAD')).length, 1);

    endpointOk = true; // connectivity returns
    await service.measureDownload();
    expect(
      requested.where((r) => r.startsWith('HEAD')).length,
      2,
      reason: 'failures must not be cached permanently',
    );
    expect(
      requested.any((r) => r.contains('bytes=10000000')),
      isTrue,
      reason: 'primary measurement should run once the endpoint recovers',
    );
  });

  test('concurrent measurements share a single endpoint probe', () async {
    var headCount = 0;
    final service = SpeedTestService(
      client: MockClient((request) async {
        if (request.method == 'HEAD') {
          headCount++;
          return http.Response('', 200);
        }
        return http.Response('0' * 1000, 200);
      }),
    );

    // Two concurrent measurements enter the probe before either completes;
    // they must share one in-flight probe rather than running divergent ones.
    // (Downloads are used because MockClient cannot consume the upload body.)
    await Future.wait([service.measureDownload(), service.measureDownload()]);

    expect(
      headCount,
      1,
      reason: 'concurrent callers must not run divergent probes',
    );
  });
}