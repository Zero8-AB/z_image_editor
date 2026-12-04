import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:z_image_editor/z_image_editor.dart';

import '../helpers.dart';
import 'frame_crop_view_test.dart' show FakeDetector, rect;

/// Reopening the editor on the same photo with the frame step as it was
/// left ([ZImageEditor.onFrameStateChanged] →
/// [ZImageEditor.initialFrameStates]).
void main() {
  List<ZFrameCandidate> candidates() => [
        rect('Artwork', 0.3),
        rect('No frame', 0.2),
        rect('With frame', 0.1),
      ];

  Future<FakeDetector> open(
    WidgetTester tester, {
    FrameCropResult? state,
    required void Function(FrameCropResult) onState,
    List<Offset>? outline,
  }) async {
    final detector = FakeDetector(candidates());
    await pumpEditor(
      tester,
      ZImageEditor(
        key: UniqueKey(),
        imageBytesList: [testPng(w: 300, h: 400)],
        frameDetector: detector,
        initialFrameStates: [state],
        initialFrameOutlines: outline == null ? null : [outline],
        onFrameStateChanged: (index, s) {
          expect(index, 0);
          onState(s);
        },
        onSaveAll: (_) {},
        onCancel: () {},
      ),
    );
    return detector;
  }

  Offset handleAt(WidgetTester tester, int i) =>
      tester.getCenter(find.byKey(Key('z_frame_handle_$i')));

  testWidgets(
      'a chosen chip is reported and reopens selected, without '
      'detecting again', (tester) async {
    FrameCropResult? last;
    final first = await open(tester, onState: (s) => last = s);
    expect(first.calls, 1);
    // Detection finishing is reported, with the detector's default.
    expect(last, isNotNull);
    expect(last!.detectionDone, isTrue);
    expect(last!.baseCandidate, 0);
    expect(last!.outputBytes, isNull);

    await tester.ensureVisible(find.byKey(const Key('z_frame_chip_2')));
    await tester.tap(find.byKey(const Key('z_frame_chip_2')));
    await tester.pump();
    expect(last!.baseCandidate, 2);
    expect(last!.edited, isFalse);
    final corner = handleAt(tester, 0);

    final again = await open(tester, state: last, onState: (s) => last = s);
    expect(again.calls, 0);
    expect(handleAt(tester, 0), corner);
    expect(find.byKey(const Key('z_frame_reset')), findsOneWidget);
  });

  testWidgets(
      'a dragged outline is reported when the drag ends and '
      'reopens as dragged; Reset returns to the default', (tester) async {
    FrameCropResult? last;
    var reports = 0;
    await open(tester, onState: (s) {
      last = s;
      reports++;
    });
    final before = reports;
    final from = handleAt(tester, 0);
    final g = await tester.startGesture(from);
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(3, 2));
      await tester.pump();
    }
    // Nothing while the corner moves.
    expect(reports, before);
    await g.up();
    await tester.pump();
    expect(reports, greaterThan(before));
    expect(last!.edited, isTrue);
    final dragged = handleAt(tester, 0);
    expect(dragged, isNot(from));

    await open(tester, state: last, onState: (s) => last = s);
    expect(handleAt(tester, 0), dragged);

    await tester.tap(find.byKey(const Key('z_frame_reset')));
    await tester.pump();
    expect(handleAt(tester, 0), from);
    expect(last!.edited, isFalse);
    expect(last!.baseCandidate, 0);
  });

  testWidgets('"Full photo" is remembered too, ahead of an initial outline',
      (tester) async {
    FrameCropResult? last;
    await open(tester, onState: (s) => last = s);
    await tester.tap(find.byKey(const Key('z_frame_full')));
    await tester.pump();
    expect(last!.baseCandidate, isNull);
    expect(ZQuadMath.isFullImage(last!.corners), isTrue);
    final corner = handleAt(tester, 0);

    await open(
      tester,
      state: last,
      onState: (s) => last = s,
      outline: const [
        Offset(0.2, 0.15),
        Offset(0.85, 0.2),
        Offset(0.8, 0.9),
        Offset(0.15, 0.85),
      ],
    );
    expect(handleAt(tester, 0), corner);
  });

  testWidgets(
      'Next reports the state with the straightened image; '
      'withoutOutput drops only that', (tester) async {
    final reports = <FrameCropResult>[];
    await open(tester, onState: reports.add);
    await tester.ensureVisible(find.byKey(const Key('z_frame_chip_1')));
    await tester.tap(find.byKey(const Key('z_frame_chip_1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await settleAsync(tester, 60);
    final next = reports.lastWhere((r) => r.outputBytes != null);
    final small = next.withoutOutput();
    expect(small.outputBytes, isNull);
    expect(small.baseCandidate, 1);
    expect(small.corners, next.corners);
    expect(small.candidates, next.candidates);
    expect(small.detectionDone, isTrue);
    expect(small.withoutOutput(), same(small));
  });
}
