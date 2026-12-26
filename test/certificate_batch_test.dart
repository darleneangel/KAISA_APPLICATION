import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as im;

import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/organization_admin/certificates/certificate_batch.dart';
import 'package:pdf/widgets.dart' as pw;

void main() {
  final fontBytes = ByteData.sublistView(
    File('assets/fonts/Inter-Report-Bold.ttf').readAsBytesSync(),
  );
  final image = prepareCertificateImage(
    im.encodePng(im.Image(width: 32, height: 32, numChannels: 4)),
  );
  final recipients = List.generate(
    49,
    (index) => 'Synthetic Recipient ${index + 1}',
  );

  test('exports 49 personalized pages and tracks progress', () async {
    final rendered = <String>[];
    final progress = <int>[];
    final font = pw.Font.ttf(fontBytes);
    final batch = CertificatePdfBatch((name) {
      rendered.add(name);
      return pw.Center(
        child: pw.Row(
          children: [
            pw.Image(image, width: 32),
            pw.Text(name, style: pw.TextStyle(font: font)),
          ],
        ),
      );
    });
    final timings = CertificateBatchTimings();
    final bytes = await timings.measure(
      CertificateStage.generation,
      () => batch.make(recipients, onProgress: progress.add),
    );
    final pdf = latin1.decode(bytes);
    expect(pdf, startsWith('%PDF-'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf), hasLength(49));
    expect(rendered, recipients);
    expect(progress, List.generate(49, (index) => index + 1));
    expect(
      timings.duration(CertificateStage.generation),
      greaterThan(Duration.zero),
    );
    // The elapsed value depends on the local runner.
    debugPrint('49-page export: ${timings.finish()}');
  });

  test(
    'issues 49 individual PDFs with at most two recipients in flight',
    () async {
      final font = pw.Font.ttf(fontBytes);
      final batch = CertificatePdfBatch(
        (name) => pw.Row(
          children: [
            pw.Image(image, width: 32),
            pw.Text(name, style: pw.TextStyle(font: font)),
          ],
        ),
      );
      final timings = CertificateBatchTimings();
      final uploads = <String>{};
      final issued = <String>{};
      var active = 0;
      var peak = 0;
      await runCertificateIssuance(
        recipients,
        isActive: () => true,
        issue: (name) async {
          active++;
          if (active > peak) peak = active;
          try {
            final bytes = await timings.measure(
              CertificateStage.generation,
              () => batch.make([name]),
            );
            expect(
              RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(bytes)),
              hasLength(1),
            );
            await timings.measure(CertificateStage.upload, () async {
              await Future<void>.delayed(const Duration(milliseconds: 2));
              expect(uploads.add(name), isTrue);
            });
            await timings.measure(CertificateStage.issuance, () async {
              await Future<void>.delayed(const Duration(milliseconds: 2));
              expect(uploads, contains(name));
              expect(issued.add(name), isTrue);
            });
          } finally {
            active--;
          }
        },
      );
      expect(peak, 2);
      expect(issued, recipients.toSet());
      debugPrint(
        '49 individual PDFs with simulated storage and RPC: ${timings.finish()}',
      );
    },
  );

  test(
    'drains in-flight work after a failure and leaves later work untouched',
    () async {
      final started = <String>[];
      final allowSecond = Completer<void>();
      final failure = StateError('Issuance was denied');
      final run = runCertificateIssuance(
        recipients,
        isActive: () => true,
        issue: (name) async {
          started.add(name);
          if (name == recipients.first) throw failure;
          await allowSecond.future;
        },
      );
      final result = expectLater(run, throwsA(same(failure)));
      allowSecond.complete();
      await result;
      expect(started, recipients.take(2));
    },
  );

  test(
    'retries transient storage errors once and propagates permanent failures',
    () async {
      var attempts = 0;
      final result = await retryCertificateStorage(
        () async {
          if (++attempts == 1) throw TimeoutException('Upload timed out');
          return false; // The first request may already have stored the file.
        },
        isTransient: (error) => error is TimeoutException,
        delay: Duration.zero,
      );
      expect(result, isFalse);
      expect(attempts, 2);

      attempts = 0;
      await expectLater(
        retryCertificateStorage(
          () async {
            attempts++;
            throw StateError('Access denied');
          },
          isTransient: (error) => error is TimeoutException,
          delay: Duration.zero,
        ),
        throwsStateError,
      );
      expect(attempts, 1);
    },
  );
}
