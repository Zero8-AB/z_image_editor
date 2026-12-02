import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:z_image_editor/image_editor.dart';
import 'package:z_image_editor/src/theme/themed_controls.dart';

import '../helpers.dart';
import 'frame_crop_view_test.dart' show FakeDetector, rect;
import 'frame_size_tools_test.dart'
    show label, pumpSizeStep, sizeButton, sizeTheme;
import 'nested_size_test.dart' show next, pumpStep, saturn, selectChip, shownCm;

// A known size that is not exact (an estimate from outside, e.g. measured
// with some uncertainty): the scale of the pre-selected outline, shown
// with "≈", ahead of the guess from the photo's shape.

const rough = ZArtworkSize(
  heightCm: 25,
  widthCm: 20,
  source: ZSizeSource.estimated,
);

String field(WidgetTester t, String name) => t
    .widget<EditableText>(find.descendant(
        of: find.byKey(Key('z_size_field_$name')),
        matching: find.byType(EditableText)))
    .controller
    .text;

void main() {
  const phone = Size(390, 844);

  testWidgets('shown with "≈" instead of the shape\'s common size',
      (tester) async {
    // The outline is 4 : 3: without a known size "≈ 40 × 30 cm · Check".
    await pumpSizeStep(tester, phone, known: rough);
    final b = sizeButton(tester);
    expect(b.label, '≈ 25 × 20 cm · Check');
    expect(b.icon, ZLineIconKind.edit);
    expect(b.active, isFalse);
    expect(label(tester, 'z_frame_height_label'), '≈ 25 cm');
    expect(label(tester, 'z_frame_width_label'), '≈ 20 cm');
  });

  testWidgets(
      'one that lies the other way than the outline is not used: the '
      'shape\'s estimate', (tester) async {
    // The outline is upright (4 : 3); 40 × 60 is a lying size.
    await pumpSizeStep(tester, phone,
        known: const ZArtworkSize(
            heightCm: 40, widthCm: 60, source: ZSizeSource.estimated));
    expect(sizeButton(tester).label, '≈ 40 × 30 cm · Check');
    expect(label(tester, 'z_frame_height_label'), '≈ 40 cm');
  });

  testWidgets('a near-square one on an upright outline is still used',
      (tester) async {
    await pumpSizeStep(tester, phone,
        known: const ZArtworkSize(
            heightCm: 30, widthCm: 30, source: ZSizeSource.estimated));
    expect(sizeButton(tester).label, '≈ 30 × 30 cm · Check');
  });

  testWidgets('without one: the shape\'s estimate, as before', (tester) async {
    await pumpSizeStep(tester, phone);
    expect(sizeButton(tester).label, '≈ 40 × 30 cm · Check');
  });

  testWidgets('an exact known size: unchanged (no ≈, locked)', (tester) async {
    await pumpSizeStep(tester, phone,
        known: const ZArtworkSize(
            heightCm: 25, widthCm: 20, source: ZSizeSource.measured));
    final b = sizeButton(tester);
    expect(b.label, '25 × 20 cm');
    expect(b.icon, ZLineIconKind.sizeConfirmed);
    expect(b.active, isTrue);
  });

  testWidgets(
      'Next: reported as the shown estimate, not as an exact size; the '
      'image keeps the shape seen in the photo', (tester) async {
    final h = await pumpSizeStep(tester, phone, known: rough);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('z_frame_continue')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    final r = h.result!;
    expect(r.size, isNull);
    expect(r.shownSize, rough);
    expect(r.shownSize!.isExact, isFalse);
    // 240 × 320 px, 3 : 4 (width / height); 25 × 20 would be 0.8.
    expect(r.outputAspectWH, closeTo(0.75, 0.02));
    // Kept with its outline for when the step is reopened.
    expect(r.anchorSize, rough);
    expect(r.anchorCorners, isNotNull);
  });

  testWidgets('the sheet opens with it as an estimate; Confirm makes it exact',
      (tester) async {
    await pumpSizeStep(tester, phone, known: rough);
    await tester.tap(find.byKey(const Key('z_frame_size')));
    await tester.pumpAndSettle();
    expect(field(tester, 'height'), '≈ 25');
    expect(field(tester, 'width'), '≈ 20');
    await tester.ensureVisible(find.byKey(const Key('z_size_confirm')));
    await tester.tap(find.byKey(const Key('z_size_confirm')));
    await tester.pumpAndSettle();
    final b = sizeButton(tester);
    expect(b.label, '25 × 20 cm');
    expect(b.icon, ZLineIconKind.sizeConfirmed);
  });

  group('nested outlines', () {
    // The pre-selected outline is the frame ("With frame").
    const frame =
        ZArtworkSize(heightCm: 71, widthCm: 51, source: ZSizeSource.estimated);

    testWidgets(
        'it belongs to the pre-selected outline; the others are '
        'scaled from it', (tester) async {
      await pumpStep(tester, saturn(), known: frame);
      expect(sizeButton(tester).label, '≈ 71 × 51 cm · Check');
      await selectChip(tester, 0);
      expect(sizeButton(tester).label, startsWith('≈ '));
      final artwork = shownCm(tester);
      // The print is ~87 % of the frame's height and ~83 % of its width.
      expect(artwork.$1, closeTo(0.87 * 71, 1.5));
      expect(artwork.$2, closeTo(0.83 * 51, 1.5));
      await selectChip(tester, 2);
      expect(sizeButton(tester).label, '≈ 71 × 51 cm · Check');
    });

    testWidgets(
        'the full photo is not an outline of the object: its own '
        'estimate', (tester) async {
      await pumpStep(tester, saturn(), known: frame);
      await tester.tap(find.byKey(const Key('z_frame_full')));
      await tester.pump();
      // 270 × 480 px: about 16 : 9, no common size.
      expect(sizeButton(tester).label, '≈ 60 × 35 cm · Check');
    });

    testWidgets('reopening keeps it on its outline', (tester) async {
      final h = await pumpStep(tester, saturn(), known: frame);
      await selectChip(tester, 0);
      final artwork = shownCm(tester);
      final r = await next(tester, h);
      expect(r.size, isNull);
      expect(r.shownSize!.heightCm, artwork.$1);
      expect(r.anchorSize, frame);

      await tester.pumpWidget(const SizedBox());
      await pumpStep(tester, saturn(), known: frame, previous: r);
      expect(shownCm(tester), artwork);
      await selectChip(tester, 2);
      expect(sizeButton(tester).label, '≈ 71 × 51 cm · Check');
    });

    testWidgets('a size confirmed in the sheet replaces it', (tester) async {
      await pumpStep(tester, saturn(), known: frame);
      await tester.tap(find.byKey(const Key('z_frame_size')));
      await tester.pumpAndSettle();
      await tester
          .ensureVisible(find.byKey(const Key('z_size_preset_70 × 50')));
      await tester.tap(find.byKey(const Key('z_size_preset_70 × 50')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('z_size_confirm')));
      await tester.tap(find.byKey(const Key('z_size_confirm')));
      await tester.pumpAndSettle();
      expect(sizeButton(tester).label, '70 × 50 cm');
    });
  });

  testWidgets('no outline found: the full photo keeps its own estimate',
      (tester) async {
    await pumpSizeStep(tester, phone, known: rough, candidates: const []);
    // 300 × 400 px, 4 : 3.
    expect(sizeButton(tester).label, '≈ 40 × 30 cm · Check');
  });

  testWidgets('editor: reported through onArtworkSize, never as confirmed',
      (tester) async {
    final shown = <ZArtworkSize>[];
    ZArtworkSize? confirmed;
    await pumpEditor(
      tester,
      ZImageEditor(
        imageBytesList: [testPng(w: 300, h: 400)],
        frameDetector: FakeDetector([rect('With frame', 0.1)]),
        enableSizeTools: true,
        artworkSize: rough,
        theme: sizeTheme,
        onArtworkSize: shown.add,
        onArtworkSizeConfirmed: (s) => confirmed = s,
        onSaveAll: (_) {},
        onCancel: () {},
      ),
    );
    expect(sizeButton(tester).label, '≈ 25 × 20 cm · Check');
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await settleAsync(tester, 60);
    expect(shown, [rough]);
    expect(confirmed, isNull);
  });
}
