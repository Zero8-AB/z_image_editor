import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:z_image_editor/image_editor.dart';
import 'package:z_image_editor/src/frame/frame_crop_view.dart';
import 'package:z_image_editor/src/theme/themed_controls.dart';

import '../helpers.dart';
import 'frame_crop_view_test.dart' show SlowDetector, rect;
import 'frame_size_tools_test.dart' show label, sizeButton, sizeTheme;

class _Step {
  final detector = SlowDetector();
  final results = <FrameCropResult>[];
}

/// 300 x 400 photo, detection held open until the test completes it.
Future<_Step> _pumpDetecting(WidgetTester tester, {ZArtworkSize? known}) async {
  final s = _Step();
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await tester.pumpWidget(
      MaterialApp(
        home: FrameCropView(
          imageBytes: testPng(w: 300, h: 400),
          detector: s.detector,
          theme: sizeTheme,
          sizeTools: true,
          knownSize: known,
          onCancel: () {},
          onContinue: s.results.add,
          warp: (b, c) async => Uint8List.fromList([1]),
        ),
      ),
    );
  });
  // The photo is decoded; the detector still runs.
  await settleAsync(tester);
  return s;
}

void _expectNoSize(WidgetTester tester) {
  expect(find.text('Finding the edges…'), findsOneWidget);
  expect(find.byKey(const Key('z_frame_size')), findsNothing);
  expect(find.byType(FrameMeasurementLines), findsNothing);
  expect(find.byKey(const Key('z_frame_height_line')), findsNothing);
  expect(find.byKey(const Key('z_frame_width_line')), findsNothing);
  expect(find.byKey(const Key('z_frame_height_label')), findsNothing);
  expect(find.byKey(const Key('z_frame_width_label')), findsNothing);
  expect(find.textContaining('cm'), findsNothing);
  expect(find.textContaining('Check'), findsNothing);
}

Future<void> _finishDetection(WidgetTester tester, _Step s) async {
  s.detector.completer.complete([rect('With frame', 0.1)]);
  await settleAsync(tester, 3);
  expect(find.text('Finding the edges…'), findsNothing);
}

void main() {
  group('no size while the outline is searched for', () {
    testWidgets('estimate: nothing during detection, then as before', (
      tester,
    ) async {
      final s = await _pumpDetecting(tester);
      _expectNoSize(tester);
      // Next can't hand out a size of the provisional outline either.
      await tester.tap(find.byKey(const Key('z_frame_continue')));
      await settleAsync(tester, 3);
      expect(s.results, isEmpty);
      _expectNoSize(tester);

      await _finishDetection(tester, s);
      expect(sizeButton(tester).label, '≈ 40 × 30 cm · Check');
      expect(label(tester, 'z_frame_height_label'), '≈ 40 cm');
      expect(label(tester, 'z_frame_width_label'), '≈ 30 cm');
      expect(find.byKey(const Key('z_frame_height_line')), findsOneWidget);
      expect(find.byKey(const Key('z_frame_width_line')), findsOneWidget);
      expect(s.results, isEmpty);
    });

    testWidgets('measured size: nothing during detection, then exact', (
      tester,
    ) async {
      final s = await _pumpDetecting(
        tester,
        known: const ZArtworkSize(
          heightCm: 40,
          widthCm: 30,
          source: ZSizeSource.measured,
        ),
      );
      _expectNoSize(tester);

      await _finishDetection(tester, s);
      expect(sizeButton(tester).label, '40 × 30 cm');
      expect(sizeButton(tester).icon, ZLineIconKind.sizeConfirmed);
      expect(label(tester, 'z_frame_height_label'), '40 cm');
      expect(label(tester, 'z_frame_width_label'), '30 cm');
    });

    testWidgets('unknown size: nothing during detection, then "unknown"', (
      tester,
    ) async {
      final s = await _pumpDetecting(tester, known: ZArtworkSize.unknown);
      _expectNoSize(tester);
      expect(
        find.text(const ZFrameCropLabels().sizeUnknownLabel),
        findsNothing,
      );

      await _finishDetection(tester, s);
      expect(
        sizeButton(tester).label,
        const ZFrameCropLabels().sizeUnknownLabel,
      );
      expect(find.byType(FrameMeasurementLines), findsNothing);
    });

    testWidgets('Next after detection hands out the detected outline’s size', (
      tester,
    ) async {
      final s = await _pumpDetecting(tester);
      await _finishDetection(tester, s);
      await tester.tap(find.byKey(const Key('z_frame_continue')));
      await settleAsync(tester, 3);
      expect(s.results, hasLength(1));
      expect(s.results.single.shownSize?.hwText, '40 × 30');
    });
  });
}
