import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:z_image_editor/image_editor.dart';
import 'package:z_image_editor/src/frame/frame_crop_view.dart';
import 'package:z_image_editor/src/theme/themed_controls.dart';

import '../helpers.dart';
import 'frame_crop_view_test.dart' show SlowDetector, handle, rect;
import 'frame_size_tools_test.dart' show sizeButton, sizeTheme;

/// An outline a little off-centre, so it differs from every [rect].
const outline = [
  Offset(0.2, 0.15),
  Offset(0.85, 0.2),
  Offset(0.8, 0.9),
  Offset(0.15, 0.85),
];

class _Step {
  final detector = SlowDetector();
  FrameCropResult? result;
  List<Offset>? warped;
}

/// 300 x 400 photo; the detector waits until the test completes it.
Future<_Step> _pump(
  WidgetTester tester, {
  List<Offset>? initialOutline,
  bool detector = true,
  ZArtworkSize? known,
}) async {
  final s = _Step();
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await tester.pumpWidget(MaterialApp(
      home: FrameCropView(
        imageBytes: testPng(w: 300, h: 400),
        detector: detector ? s.detector : null,
        theme: sizeTheme,
        sizeTools: true,
        knownSize: known,
        initialOutline: initialOutline,
        onCancel: () {},
        onContinue: (r) => s.result = r,
        warp: (b, c) async {
          s.warped = c;
          return Uint8List.fromList([1]);
        },
      ),
    ));
  });
  await settleAsync(tester);
  return s;
}

/// Where the photo (300 x 400) is drawn on the canvas.
Rect _photoRect(WidgetTester tester) {
  final c = tester.getRect(find.byKey(const Key('z_frame_canvas')));
  final pad = sizeTheme.canvasPadding;
  final padX = math.max(pad, 24.0);
  final scale =
      math.min((c.width - 2 * padX) / 300, (c.height - 2 * pad) / 400);
  final w = 300 * scale, h = 400 * scale;
  return Rect.fromLTWH(
      c.left + (c.width - w) / 2, c.top + (c.height - h) / 2, w, h);
}

void _expectHandlesAt(WidgetTester tester, List<Offset> quad) {
  final r = _photoRect(tester);
  for (var i = 0; i < 4; i++) {
    final want =
        Offset(r.left + quad[i].dx * r.width, r.top + quad[i].dy * r.height);
    final got = handle(tester, i);
    expect(got.dx, closeTo(want.dx, 0.5), reason: 'handle $i x');
    expect(got.dy, closeTo(want.dy, 0.5), reason: 'handle $i y');
  }
}

List<Offset> _inset(double d) => rect('', d).corners;

ZPrimaryButton _next(WidgetTester tester) =>
    tester.widget<ZPrimaryButton>(find.byKey(const Key('z_frame_continue')));

Future<void> _complete(
    WidgetTester tester, _Step s, List<ZFrameCandidate> found) async {
  s.detector.completer.complete(found);
  await settleAsync(tester, 3);
  expect(find.text('Finding the edges…'), findsNothing);
}

void main() {
  group('initialOutline', () {
    testWidgets('is shown with its handles while the detector runs',
        (tester) async {
      await _pump(tester, initialOutline: outline);
      expect(find.text('Finding the edges…'), findsOneWidget);
      _expectHandlesAt(tester, outline);
      // Still nothing that depends on the outlines: no chips, no size,
      // no lines, no Reset, and Next waits.
      expect(find.byType(ZChip), findsNothing);
      expect(find.byKey(const Key('z_frame_size')), findsNothing);
      expect(find.byType(FrameMeasurementLines), findsNothing);
      expect(find.byKey(const Key('z_frame_reset')), findsNothing);
      expect(_next(tester).onPressed, isNull);
      final full =
          tester.widget<ZToolButton>(find.byKey(const Key('z_frame_full')));
      expect(full.active, isFalse);
    });

    testWidgets('is replaced by the detector’s pre-selected outline',
        (tester) async {
      final s = await _pump(tester, initialOutline: outline);
      await _complete(tester, s, [
        rect('With frame', 0.1),
        ZFrameCandidate(
          corners: _inset(0.2),
          label: 'Painting',
          preselected: true,
        ),
      ]);
      _expectHandlesAt(tester, _inset(0.2));
      expect(
          tester
              .widget<ZChip>(find.byKey(const Key('z_frame_chip_1')))
              .selected,
          isTrue);
      expect(find.byKey(const Key('z_frame_reset')), findsNothing);
      expect(find.byKey(const Key('z_frame_size')), findsOneWidget);
      expect(find.byType(FrameMeasurementLines), findsOneWidget);
    });

    testWidgets('stays selected when the detector finds nothing',
        (tester) async {
      final s = await _pump(tester, initialOutline: outline);
      await _complete(tester, s, const []);
      _expectHandlesAt(tester, outline);
      expect(find.text('Drag the corners to the edges you want to keep.'),
          findsOneWidget);
      expect(find.byKey(const Key('z_frame_reset')), findsNothing);
      expect(find.byKey(const Key('z_frame_size')), findsOneWidget);

      // Full photo, then Reset returns to the outline.
      await tester.tap(find.byKey(const Key('z_frame_full')));
      await tester.pump();
      _expectHandlesAt(tester, ZQuadMath.fullImage);
      await tester.tap(find.byKey(const Key('z_frame_reset')));
      await tester.pump();
      _expectHandlesAt(tester, outline);
      expect(find.byKey(const Key('z_frame_reset')), findsNothing);

      await tester.tap(find.byKey(const Key('z_frame_continue')));
      await settleAsync(tester, 3);
      expect(s.result, isNotNull);
      expect(s.result!.baseCandidate, isNull);
      expect(s.result!.candidates, isEmpty);
      expect(ZQuadMath.isSame(s.result!.corners, outline), isTrue);
      expect(ZQuadMath.isSame(s.warped!, outline), isTrue);
    });

    testWidgets('a measured size belongs to it when nothing is found',
        (tester) async {
      final s = await _pump(tester,
          initialOutline: outline,
          known: const ZArtworkSize(
              heightCm: 70, widthCm: 50, source: ZSizeSource.measured));
      await _complete(tester, s, const []);
      expect(sizeButton(tester).label, '70 × 50 cm');
    });

    testWidgets('is the start without a detector', (tester) async {
      await _pump(tester, initialOutline: outline, detector: false);
      _expectHandlesAt(tester, outline);
      expect(find.byKey(const Key('z_frame_reset')), findsNothing);
      expect(_next(tester).onPressed, isNotNull);
    });

    testWidgets('a drag during detection is kept, as with the full photo',
        (tester) async {
      final s = await _pump(tester, initialOutline: outline);
      final from = handle(tester, 0);
      await dragStepwise(tester, from, const Offset(10, 10));
      final moved = handle(tester, 0);
      expect(moved, isNot(from));
      await _complete(tester, s, [rect('With frame', 0.1)]);
      expect(handle(tester, 0), moved);
    });

    testWidgets('absent: the full photo, as before', (tester) async {
      final s = await _pump(tester);
      _expectHandlesAt(tester, ZQuadMath.fullImage);
      await _complete(tester, s, const []);
      _expectHandlesAt(tester, ZQuadMath.fullImage);
      expect(find.byKey(const Key('z_frame_reset')), findsNothing);
    });

    final invalid = <String, List<Offset>>{
      'three points': outline.sublist(0, 3),
      'not finite': [const Offset(double.nan, 0.1), ...outline.skip(1)],
      'not finite (infinity)': [
        const Offset(0.2, double.infinity),
        ...outline.skip(1),
      ],
      'clearly outside 0..1': [const Offset(-0.1, 0.1), ...outline.skip(1)],
      'just beyond the tolerance': [
        const Offset(0.2, 0.15),
        const Offset(1.021, 0.2),
        ...outline.skip(2),
      ],
      'counter-clockwise': outline.reversed.toList(),
      'too small': [
        const Offset(0.5, 0.5),
        const Offset(0.51, 0.5),
        const Offset(0.51, 0.51),
        const Offset(0.5, 0.51),
      ],
      'degenerate': [
        const Offset(0.1, 0.1),
        const Offset(0.5, 0.5),
        const Offset(0.9, 0.9),
        const Offset(0.1, 0.9),
      ],
    };
    testWidgets('slightly outside 0..1: moved onto the edge and used',
        (tester) async {
      const given = [
        Offset(-0.001, -0.01),
        Offset(1.015, 0.2),
        Offset(1.0, 1.02),
        Offset(0.15, 0.85),
      ];
      const clamped = [
        Offset(0, 0),
        Offset(1, 0.2),
        Offset(1, 1),
        Offset(0.15, 0.85),
      ];
      final s = await _pump(tester, initialOutline: given);
      _expectHandlesAt(tester, clamped);
      await _complete(tester, s, const []);
      _expectHandlesAt(tester, clamped);
      expect(find.byKey(const Key('z_frame_reset')), findsNothing);
      await tester.tap(find.byKey(const Key('z_frame_continue')));
      await settleAsync(tester, 3);
      expect(ZQuadMath.isSame(s.result!.corners, clamped), isTrue);
    });

    for (final e in invalid.entries) {
      testWidgets('invalid (${e.key}): ignored', (tester) async {
        final s = await _pump(tester, initialOutline: e.value);
        _expectHandlesAt(tester, ZQuadMath.fullImage);
        await _complete(tester, s, const []);
        _expectHandlesAt(tester, ZQuadMath.fullImage);
      });
    }
  });

  testWidgets('ZImageEditor passes each image its initialFrameOutlines entry',
      (tester) async {
    final detector = SlowDetector();
    await pumpEditor(
      tester,
      ZImageEditor(
        imageBytesList: [testPng(w: 300, h: 400)],
        frameDetector: detector,
        initialFrameOutlines: const [outline],
        onSaveAll: (_) {},
        onCancel: () {},
      ),
    );
    final view = tester.widget<FrameCropView>(find.byType(FrameCropView));
    expect(view.initialOutline, outline);
    expect(find.text('Finding the edges…'), findsOneWidget);
    detector.completer.complete(const []);
    await settleAsync(tester, 3);
  });
}
