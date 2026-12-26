import 'dart:async';
import 'dart:typed_data';

import 'package:image/image.dart' as im;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

pw.ImageProvider prepareCertificateImage(Uint8List bytes) {
  // Keep JPEGs embedded directly and decode other formats only once per batch.
  if (im.JpegDecoder().isValidFile(bytes)) return pw.MemoryImage(bytes);
  final decoded = im.decodeImage(bytes);
  if (decoded == null) {
    throw StateError('Unable to decode a certificate image.');
  }
  return pw.ImageImage(decoded);
}

class CertificatePdfBatch {
  const CertificatePdfBatch(this.buildPage);

  final pw.Widget Function(String recipient) buildPage;

  Future<Uint8List> make(
    List<String> recipients, {
    void Function(int completed)? onProgress,
  }) async {
    final document = pw.Document(compress: true);
    for (var index = 0; index < recipients.length; index++) {
      final name = recipients[index];
      document.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: pw.EdgeInsets.zero,
          build: (_) => buildPage(name),
        ),
      );
      onProgress?.call(index + 1);
      if (onProgress != null && (index + 1) % 4 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return document.save(enableEventLoopBalancing: recipients.length > 4);
  }
}

enum CertificateStage { generation, upload, download, preview, issuance }

class CertificateBatchTimings {
  final _elapsed = Stopwatch()..start();
  final _durations = <CertificateStage, Duration>{};

  Future<T> measure<T>(CertificateStage stage, Future<T> Function() run) async {
    final timer = Stopwatch()..start();
    try {
      return await run();
    } finally {
      _durations[stage] = duration(stage) + timer.elapsed;
    }
  }

  Duration duration(CertificateStage stage) =>
      _durations[stage] ?? Duration.zero;

  String finish() {
    _elapsed.stop();
    final stages = _durations.entries
        .map((entry) => '${entry.key.name}=${entry.value.inMilliseconds} ms')
        .join(', ');
    return 'wall=${_elapsed.elapsedMilliseconds} ms; cumulative stages [$stages]';
  }
}

/// Drain in-flight work after a failure without scheduling more recipients.
Future<void> runCertificateIssuance<T>(
  List<T> recipients, {
  required bool Function() isActive,
  required Future<void> Function(T recipient) issue,
}) async {
  var next = 0;
  Object? failure;
  StackTrace? trace;

  Future<void> worker() async {
    while (failure == null && isActive() && next < recipients.length) {
      final recipient = recipients[next++];
      try {
        await issue(recipient);
      } catch (error, stack) {
        failure ??= error;
        trace ??= stack;
      }
    }
  }

  // Keep full-size PDFs and raster previews in memory for at most two people.
  await Future.wait([worker(), worker()]);
  if (failure case final error?) Error.throwWithStackTrace(error, trace!);
}

Future<T> retryCertificateStorage<T>(
  Future<T> Function() operation, {
  required bool Function(Object error) isTransient,
  Duration delay = const Duration(milliseconds: 350),
}) async {
  try {
    return await operation();
  } catch (error) {
    if (!isTransient(error)) rethrow;
    await Future<void>.delayed(delay);
    return operation();
  }
}
