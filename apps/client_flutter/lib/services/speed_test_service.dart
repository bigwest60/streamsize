import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

const _kPrimaryDownload =
    'https://speed.cloudflare.com/__down?measId=0&bytes=10000000';
const _kFallbackDownload = 'https://proof.ovh.net/files/10Mb.dat';
const _kPrimaryUpload = 'https://speed.cloudflare.com/__up';

/// Internal time budget the download isolate gives itself. It cancels its own
/// streams when this elapses so the isolate always finishes promptly — the
/// outer timeout in measureDownload() is a slightly larger safety net. This
/// keeps a timed-out download from still running (and contending for
/// bandwidth) when the upload measurement starts.
const _kDownloadBudget = Duration(seconds: 28);

/// Lightweight HEAD probe used to verify the Cloudflare endpoint contract
/// still holds before spending 30s of measurement traffic on it.
const _kSmokeUrl = 'https://speed.cloudflare.com/__down?measId=0&bytes=0';

/// Measures real download/upload throughput against Cloudflare's speed test
/// endpoints. Returns Mbps as a plain double, or null on any error
/// (timeout, VPN, captive portal, HTTP error).
class SpeedTestService {
  /// Provide [client] in tests to avoid real network calls and skip isolates.
  SpeedTestService({
    http.Client? client,
    this.uploadRecoveryTimeout = const Duration(seconds: 15),
  }) : _testClient = client;

  final http.Client? _testClient;

  /// Bound for the single upload recovery attempt made after a failed probe.
  final Duration uploadRecoveryTimeout;

  /// Session-cached smoke-test success for the Cloudflare primary endpoint.
  /// Only successes are cached; transient failures (offline, timeout) are
  /// retried on the next measurement.
  bool? _primaryEndpointOk;
  bool _lastSmokeFailed = false;
  Future<bool>? _smokeInFlight;

  /// True when the most recent smoke test confirmed the primary endpoint is
  /// down. Callers can use this to show a specific "endpoint unavailable"
  /// message instead of a generic failure.
  bool get primaryEndpointUnavailable => _lastSmokeFailed;

  /// GET request against the primary endpoint; caches success for the
  /// session. Uses GET (not HEAD) so the probe matches the endpoint's real
  /// request contract — a proxy that rejects HEAD must not be treated as
  /// proof the endpoint is down. Concurrent callers share one in-flight
  /// probe, so download and upload can't reach divergent conclusions and a
  /// stale failure can't override a cached success.
  Future<bool> _smokeTest(http.Client client) {
    if (_primaryEndpointOk == true) return Future.value(true);
    return _joinSmokeProbe(() => _runSmokeTest(client));
  }

  /// Runs the smoke test with a short-lived client (isolate path).
  Future<bool> _smokeTestEphemeral() {
    if (_primaryEndpointOk == true) return Future.value(true);
    final client = http.Client();
    if (_smokeInFlight != null) {
      // Another probe is already running; don't leak our client.
      client.close();
      return _smokeInFlight!;
    }
    return _joinSmokeProbe(() async {
      try {
        return await _runSmokeTest(client);
      } finally {
        client.close();
      }
    });
  }

  Future<bool> _joinSmokeProbe(Future<bool> Function() start) {
    final inFlight = _smokeInFlight ??=
        start().whenComplete(() => _smokeInFlight = null);
    return inFlight;
  }

  Future<bool> _runSmokeTest(http.Client client) async {
    try {
      final request = http.Request('GET', Uri.parse(_kSmokeUrl));
      // Bound the entire probe — headers and body stream — so a server that
      // sends headers but never completes can't hang the speed test.
      final statusCode = await (() async {
        final response = await client.send(request);
        await response.stream.drain<void>();
        return response.statusCode;
      }()).timeout(const Duration(seconds: 5));
      if (statusCode == 200) {
        _primaryEndpointOk = true;
        _lastSmokeFailed = false;
        return true;
      }
      debugPrint(
          'SpeedTestService: endpoint smoke-test failed: $statusCode');
    } catch (e) {
      debugPrint('SpeedTestService: endpoint smoke-test failed: $e');
    }
    _lastSmokeFailed = true;
    return false;
  }

  Future<double?> measureDownload() async {
    final client = _testClient;
    if (client != null) {
      // In tests: run directly with injected client, no isolate.
      final primaryOk = await _smokeTest(client);
      return _downloadWithClient(client, _kPrimaryDownload, _kFallbackDownload,
          usePrimary: primaryOk);
    }
    final primaryOk = await _smokeTestEphemeral();
    // The isolate bounds itself with an internal deadline slightly under the
    // outer safety-net timeout, so it cancels its own streams and finishes
    // before measureUpload() starts: a timed-out download must not still be
    // consuming bandwidth when the upload is measured, which would depress
    // the upload result and wrongly suppress savings or trigger a warning.
    return compute(_downloadIsolate, primaryOk)
        .timeout(_kDownloadBudget + const Duration(seconds: 4),
            onTimeout: () => null)
        .catchError((_) => null as double?);
  }

  Future<double?> measureUpload() async {
    final client = _testClient;
    if (client != null) {
      final primaryOk = await _smokeTest(client);
      return _uploadWithClient(client, _kPrimaryUpload,
          usePrimary: primaryOk, recoveryTimeout: uploadRecoveryTimeout);
    }
    final primaryOk = await _smokeTestEphemeral();
    return compute(_uploadIsolate, primaryOk)
        .timeout(const Duration(seconds: 30), onTimeout: () => null)
        .catchError((_) => null as double?);
  }
}

// -- Isolate entry points: top-level functions; create their own http.Client
// and always close it so sockets/file handles don't leak. --

Future<double?> _downloadIsolate(bool usePrimary) async {
  final client = http.Client();
  try {
    return await _downloadWithClient(
        client, _kPrimaryDownload, _kFallbackDownload,
        usePrimary: usePrimary,
        deadline: DateTime.now().add(_kDownloadBudget));
  } finally {
    client.close();
  }
}

Future<double?> _uploadIsolate(bool usePrimary) async {
  final client = http.Client();
  try {
    return await _uploadWithClient(client, _kPrimaryUpload,
        usePrimary: usePrimary);
  } finally {
    client.close();
  }
}

// -- Shared measurement logic --

/// Runs 3 parallel download requests using StreamedResponse.
/// Skips the first 20% of bytes received (TCP slow-start avoidance).
/// Returns the aggregate throughput — total measured bytes divided by the
/// common window the streams spanned; if fewer than 2 primary requests
/// succeed, the fallback URL is tried once. Returns null only when no
/// request succeeds.
Future<double?> _downloadWithClient(
    http.Client client, String primary, String fallback,
    {bool usePrimary = true, DateTime? deadline}) async {
  // Collects each successful stream's measured bytes and timing so the
  // aggregate throughput can be computed over the common window they spanned
  // (see [aggregateDownloadMbps]). Shared across the concurrent streams;
  // appends happen on this isolate's event loop, so no locking is needed.
  final samples = <DownloadStreamSample>[];

  Future<double?> singleRequest(String url,
      {bool Function()? cancelRequested,
      void Function(StreamSubscription<List<int>> sub)?
          onSubscription,
      DateTime? deadline}) async {
    if (deadline != null && !deadline.isAfter(DateTime.now())) return null;
    try {
      final request = http.Request('GET', Uri.parse(url));
      // Bound the wait for response headers by the overall deadline so a
      // server that never responds can't keep this isolate alive past the
      // point the caller has given up on the whole measurement.
      final response = deadline != null
          ? await client
              .send(request)
              .timeout(deadline.difference(DateTime.now()))
          : await client.send(request);
      if (cancelRequested != null && cancelRequested()) {
        // Timed out before the body was consumed: cancel the response
        // stream so it can't keep consuming bandwidth while the fallback
        // is measured.
        await response.stream.listen(null).cancel();
        return null;
      }
      if (response.statusCode != 200) return null;

      final contentLength = response.contentLength ?? 10 * 1024 * 1024;
      final skipBytes = (contentLength * 0.2).toInt();
      var totalReceived = 0;
      var measuredBytes = 0;
      DateTime? startTime;

      final completer = Completer<double?>();
      Timer? deadlineTimer;
      late final StreamSubscription<List<int>> sub;
      sub = response.stream.listen(
        (chunk) {
          totalReceived += chunk.length;
          if (totalReceived > skipBytes) {
            startTime ??= DateTime.now();
            final alreadyCounted = measuredBytes;
            measuredBytes += chunk.length;
            if (alreadyCounted == 0 && totalReceived > skipBytes) {
              // Credit only the bytes past the skip threshold in this chunk.
              measuredBytes = totalReceived - skipBytes;
            }
          }
        },
        onDone: () {
          deadlineTimer?.cancel();
          if (completer.isCompleted) return;
          final start = startTime;
          if (start == null || measuredBytes == 0) {
            completer.complete(null);
            return;
          }
          final end = DateTime.now();
          final elapsedMs = end.difference(start).inMilliseconds;
          if (elapsedMs <= 0) {
            completer.complete(null);
            return;
          }
          samples.add((
            measuredBytes: measuredBytes,
            start: start,
            end: end,
          ));
          completer.complete((measuredBytes * 8) / (elapsedMs / 1000) / 1e6);
        },
        onError: (Object _) {
          deadlineTimer?.cancel();
          if (!completer.isCompleted) completer.complete(null);
        },
        cancelOnError: true,
      );
      if (deadline != null) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          await sub.cancel();
          return null;
        }
        // Tear this stream down if it is still running when the overall
        // deadline passes, so the isolate can finish instead of lingering
        // and contending with the upload measurement that follows it.
        deadlineTimer = Timer(remaining, () async {
          // Unblock the measurement first so the isolate can finish even if
          // the stream teardown errors, then tear the stream down.
          if (!completer.isCompleted) completer.complete(null);
          try {
            await sub.cancel();
          } catch (_) {
            // Teardown errors are not actionable here.
          }
        });
      }
      onSubscription?.call(sub);
      return await completer.future;
    } catch (_) {
      return null;
    }
  }

  // Try primary; fall back on failure. When the smoke probe flagged primary
  // down, the probe is still a different request shape and can be wrong
  // (e.g. a proxy that rejects it), so demote primary to a single bounded
  // recovery attempt instead of skipping it entirely.
  final results = <double?>[];
  if (usePrimary) {
    results.addAll(await Future.wait(
      [
        singleRequest(primary, deadline: deadline),
        singleRequest(primary, deadline: deadline),
        singleRequest(primary, deadline: deadline),
      ],
      eagerError: false,
    ));
  } else {
    // The probe failed, but it's only advisory: make one bounded attempt
    // at the real endpoint anyway (a proxy that rejects the probe request
    // would otherwise suppress working measurements). On timeout, cancel
    // the response stream so it can't keep consuming bandwidth while the
    // fallback is measured.
    var cancelRequested = false;
    StreamSubscription<List<int>>? recoverySub;
    try {
      results.add(await singleRequest(
        primary,
        cancelRequested: () => cancelRequested,
        onSubscription: (sub) {
          recoverySub = sub;
          if (cancelRequested) sub.cancel(); // Timed out while connecting.
        },
      ).timeout(const Duration(seconds: 8)));
    } on TimeoutException {
      // Cancel the active subscription immediately so a stalled stream
      // can't consume bandwidth concurrently with the fallback measurement.
      cancelRequested = true;
      recoverySub?.cancel();
    } catch (_) {
      // Recovery attempt failed; fall through to the fallback URL.
    }
  }

  final valid = results.whereType<double>().toList();

  if (!usePrimary && valid.isNotEmpty) {
    // The bounded recovery attempt against the real endpoint succeeded: the
    // probe was wrong. Return this measurement immediately — waiting on the
    // fallback could stall and let the outer timeout discard a good result.
    return aggregateDownloadMbps(samples);
  }

  if (valid.length < 2) {
    // Primary failed or insufficient; try fallback once. The fallback runs
    // alone after the primary batch has finished, so it must not be
    // aggregated together with the primary samples over a single
    // earliest-start-to-latest-end window: the idle gap between the two
    // batches would be counted as elapsed time and understate the result
    // (e.g. one fast primary success, two slow failures, then a fast
    // fallback). Compute the fallback's own aggregate instead.
    final samplesBeforeFallback = samples.length;
    final fb = await singleRequest(fallback, deadline: deadline);
    if (fb != null) {
      valid.add(fb);
      return aggregateDownloadMbps(samples.sublist(samplesBeforeFallback));
    }
  }

  if (valid.isEmpty) return null;
  return aggregateDownloadMbps(samples);
}

/// Sends 3 parallel 5 MB POSTs and measures upload throughput.
/// Returns the connection's aggregate upload capacity — total bytes
/// successfully uploaded divided by the common window the streams spanned —
/// or null if all requests fail. Note: no upload fallback URL; a Cloudflare
/// failure returns null.
Future<double?> _uploadWithClient(http.Client client, String url,
    {bool usePrimary = true,
    Duration recoveryTimeout = const Duration(seconds: 15)}) async {
  final payload = Uint8List(5 * 1024 * 1024); // 5 MB of zeros

  // Runs one upload stream and reports when it ran and whether it succeeded.
  // Timing is captured per stream so the caller can compute the aggregate
  // over a common window instead of summing non-concurrent per-stream rates.
  Future<UploadStreamResult> runUpload() async {
    final start = DateTime.now();
    try {
      final request = http.StreamedRequest('POST', Uri.parse(url));
      request.headers['Content-Type'] = 'application/octet-stream';
      request.headers['Content-Length'] = payload.length.toString();

      request.sink.add(payload);
      await request.sink.close();

      final response = await client.send(request);
      await response.stream.drain<void>();

      return (
        start: start,
        end: DateTime.now(),
        success: response.statusCode == 200,
      );
    } catch (_) {
      return (start: start, end: DateTime.now(), success: false);
    }
  }

  if (!usePrimary) {
    // The probe flagged the endpoint down, but it is a different request
    // contract and can be wrong (e.g. a proxy that rejects it). There is no
    // upload fallback URL, so make one bounded attempt at the real request
    // before giving up — the actual measurement is authoritative. A single
    // stream's own rate is the measurement here.
    final UploadStreamResult result;
    try {
      result = await runUpload().timeout(recoveryTimeout);
    } on TimeoutException {
      return null;
    }
    if (!result.success) return null;
    final elapsedMs = result.end.difference(result.start).inMilliseconds;
    if (elapsedMs <= 0) return null;
    return (payload.length * 8) / (elapsedMs / 1000) / 1e6;
  }

  final results = await Future.wait(
    [runUpload(), runUpload(), runUpload()],
    eagerError: false,
  );

  return aggregateUploadCapacityMbps(
    bytesPerStream: payload.length,
    streams: results,
  );
}

/// One upload stream's outcome: when it ran and whether it succeeded.
typedef UploadStreamResult = ({
  DateTime start,
  DateTime end,
  bool success,
});

/// Computes the connection's aggregate upload capacity from concurrent
/// stream results.
///
/// Capacity is the total bytes the successful streams uploaded divided by
/// the common window they spanned (earliest start to latest end) — *not*
/// the sum of their individual average rates. The streams share one
/// connection, so when they finish at different times a stream that finishes
/// later can use bandwidth freed by an earlier one; their full-duration
/// averages are then not concurrent and summing them overstates capacity.
/// Total bytes over the common window is conservative and never exceeds the
/// true capacity, which matters because the savings logic treats the result
/// as definitive evidence of upload adequacy.
@visibleForTesting
double? aggregateUploadCapacityMbps({
  required int bytesPerStream,
  required List<UploadStreamResult> streams,
}) {
  final successful = streams.where((s) => s.success).toList();
  if (successful.isEmpty) return null;

  var windowStart = successful.first.start;
  var windowEnd = successful.first.end;
  for (final s in successful.skip(1)) {
    if (s.start.isBefore(windowStart)) windowStart = s.start;
    if (s.end.isAfter(windowEnd)) windowEnd = s.end;
  }

  final elapsedMs = windowEnd.difference(windowStart).inMilliseconds;
  if (elapsedMs <= 0) return null;

  final totalBytes = bytesPerStream * successful.length;
  return (totalBytes * 8) / (elapsedMs / 1000) / 1e6;
}

/// One download stream's measurement: the bytes counted (past the slow-start
/// skip) and the window over which they were received.
typedef DownloadStreamSample = ({
  int measuredBytes,
  DateTime start,
  DateTime end,
});

/// Computes the connection's aggregate download throughput from the
/// successful streams' samples.
///
/// As with upload, capacity is the total measured bytes divided by the common
/// window the streams spanned (earliest start to latest end) — not the median
/// or the sum of per-stream rates. Three parallel streams share one
/// connection, so on a saturated link each measures roughly a fraction of the
/// available bandwidth; the median would understate capacity ~3x and could
/// wrongly tell the user their line is "below the recommendation" when it is
/// in fact sufficient.
@visibleForTesting
double? aggregateDownloadMbps(List<DownloadStreamSample> samples) {
  if (samples.isEmpty) return null;

  var windowStart = samples.first.start;
  var windowEnd = samples.first.end;
  for (final s in samples.skip(1)) {
    if (s.start.isBefore(windowStart)) windowStart = s.start;
    if (s.end.isAfter(windowEnd)) windowEnd = s.end;
  }

  final elapsedMs = windowEnd.difference(windowStart).inMilliseconds;
  if (elapsedMs <= 0) return null;

  final totalBytes = samples.fold<int>(0, (sum, s) => sum + s.measuredBytes);
  return (totalBytes * 8) / (elapsedMs / 1000) / 1e6;
}
