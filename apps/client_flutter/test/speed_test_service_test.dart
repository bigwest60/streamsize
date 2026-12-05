import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streamsize_client/services/speed_test_service.dart';

/// The smoke probe is a GET to the download endpoint with bytes=0; identify
/// it by URL so it can be told apart from real measurements.
bool isProbe(http.Request request) =>
    request.url.toString().contains('measId=0&bytes=0');

/// Minimal client whose primary download streams valid chunks (so elapsed
/// time is measurable) and whose probe fails.
class _RecoveryClient extends http.BaseClient {
  _RecoveryClient();

  final requested = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requested.add('${request.method} ${request.url}');
    if (request.url.toString().contains('measId=0&bytes=0')) {
      return http.StreamedResponse(const Stream<List<int>>.empty(), 500);
    }
    Stream<List<int>> chunks() async* {
      for (var i = 0; i < 10; i++) {
        yield List.filled(10000, 48);
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
    }

    return http.StreamedResponse(chunks(), 200, contentLength: 100000);
  }
}

/// Exercises the fallback-after-partial-primary path: the probe succeeds, one
/// of the three primary streams succeeds quickly, the other two fail only
/// after a long delay (so the fallback starts well after the successful
/// primary stream finished), and the fallback then succeeds quickly. If the
/// fallback sample were aggregated together with the lone primary sample over
/// a single earliest-start-to-latest-end window, the idle gap between the two
/// batches would be counted as elapsed time and drag the result down.
class _SlowPartialPrimaryClient extends http.BaseClient {
  int _primaryRequests = 0;

  Stream<List<int>> _fastChunks() async* {
    for (var i = 0; i < 10; i++) {
      yield List.filled(10000, 48);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url.toString();
    if (url.contains('measId=0&bytes=0')) {
      return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
    }
    if (url.contains('bytes=10000000')) {
      _primaryRequests++;
      if (_primaryRequests == 1) {
        return http.StreamedResponse(_fastChunks(), 200,
            contentLength: 100000);
      }
      // Fail only after a long delay so the idle gap before the fallback is
      // large enough to be observable in the aggregate.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return http.StreamedResponse(const Stream<List<int>>.empty(), 500);
    }
    // Fallback endpoint.
    return http.StreamedResponse(_fastChunks(), 200, contentLength: 100000);
  }
}

void main() {
  test('download demotes primary to one bounded attempt when probe fails',
      () async {
    final requested = <String>[];
    final service = SpeedTestService(
      client: MockClient((request) async {
        requested.add('${request.method} ${request.url}');
        if (isProbe(request)) return http.Response('', 500);
        if (request.url.toString().contains('bytes=10000000')) {
          return http.Response('', 500); // recovery attempt also fails
        }
        return http.Response('0' * 1000, 200);
      }),
    );

    await service.measureDownload();

    expect(service.primaryEndpointUnavailable, isTrue);
    expect(
      requested.where((r) => r.contains('bytes=10000000')).length,
      lessThanOrEqualTo(1),
      reason: 'a failed probe must not trigger the full primary measurement',
    );
    expect(
      requested.any((r) => r.contains('proof.ovh.net')),
      isTrue,
      reason: 'OVH fallback should still be attempted',
    );
  });

  test('successful recovery download is returned without waiting for '
      'fallback', () async {
    final client = _RecoveryClient();
    final service = SpeedTestService(client: client);

    final result = await service.measureDownload();

    expect(result, isNotNull, reason: 'the successful recovery measurement '
        'must not be discarded');
    expect(
      client.requested.any((r) => r.contains('proof.ovh.net')),
      isFalse,
      reason: 'a stalled fallback must not be awaited after a successful '
          'recovery',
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

  test('fallback download is aggregated on its own rather than combined with '
      'the primary batch across the idle gap', () async {
    final service = SpeedTestService(client: _SlowPartialPrimaryClient());

    final result = await service.measureDownload();

    expect(result, isNotNull,
        reason: 'the successful fallback measurement should be returned');
    // One primary stream succeeds quickly and the other two fail only after a
    // ~500ms delay, then the fallback succeeds quickly. Aggregating the
    // fallback together with the lone primary sample over a single
    // earliest-start-to-latest-end window would count that idle gap as
    // elapsed time and drag the result down to ~2-3 Mbps; the fallback's own
    // aggregate is far higher.
    expect(result!, greaterThan(6),
        reason: 'the result should reflect the fallback\'s own throughput, '
            'not an average diluted by the idle gap before it');
  });

  test('upload recovery attempt after a failed probe is bounded and returns '
      'null on failure', () async {
    final service = SpeedTestService(
      uploadRecoveryTimeout: const Duration(milliseconds: 200),
      client: MockClient((request) async {
        if (isProbe(request)) return http.Response('', 500);
        if (request.method == 'POST') return http.Response('', 503);
        return http.Response('0' * 1000, 200);
      }),
    );

    // The probe is advisory: the service still makes one bounded attempt at
    // the real upload endpoint. With no fallback URL, an unsuccessful
    // attempt must return null rather than hang.
    final result = await service.measureUpload();
    expect(result, isNull);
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
      requested.where((r) => r.contains('measId=0&bytes=0')).length,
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
        if (isProbe(request)) {
          return http.Response('', endpointOk ? 200 : 500);
        }
        return http.Response('0' * 1000, 200);
      }),
    );

    await service.measureDownload(); // offline: probe fails
    expect(
        requested.where((r) => r.contains('measId=0&bytes=0')).length, 1);

    endpointOk = true; // connectivity returns
    await service.measureDownload();
    expect(
      requested.where((r) => r.contains('measId=0&bytes=0')).length,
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
    var probeCount = 0;
    final service = SpeedTestService(
      client: MockClient((request) async {
        if (isProbe(request)) {
          probeCount++;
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
      probeCount,
      1,
      reason: 'concurrent callers must not run divergent probes',
    );
  });

  group('aggregateUploadCapacityMbps', () {
    DateTime t(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

    // 1,250,000 bytes = 10 megabits, so three streams over one second = 30
    // Mbps; the math stays in whole numbers.
    const bytes = 1250000;

    test('divides total bytes by the common window', () {
      final result = aggregateUploadCapacityMbps(
        bytesPerStream: bytes,
        streams: [
          (start: t(0), end: t(1000), success: true),
          (start: t(0), end: t(1000), success: true),
          (start: t(0), end: t(1000), success: true),
        ],
      );
      // 3 * 10 Mbit over 1s = 30 Mbps.
      expect(result, closeTo(30.0, 0.001));
    });

    test('uses the common window, not summed per-stream rates, when streams '
        'finish at different times', () {
      // Stream A finishes early; B and C run to 1000ms. Summing per-stream
      // rates would overstate capacity (A alone is 10 Mbit / 0.4s = 25
      // Mbps); the aggregate is total bytes over the 0..1000ms window.
      final result = aggregateUploadCapacityMbps(
        bytesPerStream: bytes,
        streams: [
          (start: t(0), end: t(400), success: true),
          (start: t(0), end: t(1000), success: true),
          (start: t(0), end: t(1000), success: true),
        ],
      );
      expect(result, closeTo(30.0, 0.001));
    });

    test('counts only successful streams', () {
      final result = aggregateUploadCapacityMbps(
        bytesPerStream: bytes,
        streams: [
          (start: t(0), end: t(1000), success: true),
          (start: t(0), end: t(1000), success: true),
          (start: t(0), end: t(1000), success: false),
        ],
      );
      // 2 * 10 Mbit over 1s = 20 Mbps.
      expect(result, closeTo(20.0, 0.001));
    });

    test('returns null when every stream fails', () {
      final result = aggregateUploadCapacityMbps(
        bytesPerStream: bytes,
        streams: [
          (start: t(0), end: t(1000), success: false),
          (start: t(0), end: t(1000), success: false),
        ],
      );
      expect(result, isNull);
    });

    test('returns null for a zero-duration window', () {
      final result = aggregateUploadCapacityMbps(
        bytesPerStream: bytes,
        streams: [
          (start: t(500), end: t(500), success: true),
        ],
      );
      expect(result, isNull);
    });
  });

  group('aggregateDownloadMbps', () {
    DateTime t(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

    // 1,250,000 bytes = 10 megabits, so three streams over one second = 30
    // Mbps; the math stays in whole numbers.
    test('divides total measured bytes by the common window', () {
      final result = aggregateDownloadMbps([
        (measuredBytes: 1250000, start: t(0), end: t(1000)),
        (measuredBytes: 1250000, start: t(0), end: t(1000)),
        (measuredBytes: 1250000, start: t(0), end: t(1000)),
      ]);
      // 3 * 10 Mbit over 1s = 30 Mbps.
      expect(result, closeTo(30.0, 0.001));
    });

    test('uses the common window, not the median, when streams finish at '
        'different times', () {
      // The median of the three per-stream rates would be ~10 Mbps (the
      // early stream's rate); the aggregate is total bytes over the window.
      final result = aggregateDownloadMbps([
        (measuredBytes: 1250000, start: t(0), end: t(400)),
        (measuredBytes: 1250000, start: t(0), end: t(1000)),
        (measuredBytes: 1250000, start: t(0), end: t(1000)),
      ]);
      expect(result, closeTo(30.0, 0.001));
    });

    test('returns null when there are no samples', () {
      expect(aggregateDownloadMbps([]), isNull);
    });

    test('returns null for a zero-duration window', () {
      final result = aggregateDownloadMbps([
        (measuredBytes: 1250000, start: t(500), end: t(500)),
      ]);
      expect(result, isNull);
    });
  });
}