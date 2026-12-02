import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:z_image_editor/image_editor.dart';
import 'package:z_image_editor/src/theme/themed_controls.dart';

import '../helpers.dart';
import 'frame_crop_view_test.dart' show FakeDetector, rect;
import 'frame_size_tools_test.dart'
    show label, pumpSizeStep, sizeButton, sizeTheme;
import 'nested_size_test.dart' show next, pumpStep, saturn, selectChip;
import 'rough_known_size_test.dart' show field;

// ZArtworkSize.unknown as the known size: the size is not known and is not
// to be guessed from the photo's shape.

void main() {
  const phone = Size(390, 844);

  test('unknown is an estimate without numbers; nothing else is', () {
    expect(ZArtworkSize.unknown.isUnknown, isTrue);
    expect(ZArtworkSize.unknown.isExact, isFalse);
    expect(
        const ZArtworkSize(
                heightCm: 25, widthCm: 20, source: ZSizeSource.estimated)
            .isUnknown,
        isFalse);
    expect(const ZArtworkSize(heightCm: 25, widthCm: 20).isUnknown, isFalse);
  });

  testWidgets('no "≈" guess: the unknown label, pen icon, no lines',
      (tester) async {
    await pumpSizeStep(tester, phone, known: ZArtworkSize.unknown);
    final b = sizeButton(tester);
    expect(b.label, 'Size · Check');
    expect(b.label, const ZFrameCropLabels().sizeUnknownLabel);
    expect(b.icon, ZLineIconKind.edit);
    expect(b.active, isFalse);
    expect(find.textContaining('≈'), findsNothing);
    expect(find.byKey(const Key('z_frame_height_line')), findsNothing);
    expect(find.byKey(const Key('z_frame_width_line')), findsNothing);
    expect(find.byKey(const Key('z_frame_height_label')), findsNothing);
  });

  testWidgets('without it (null): the shape\'s guess and its lines, as before',
      (tester) async {
    await pumpSizeStep(tester, phone);
    expect(sizeButton(tester).label, '≈ 40 × 30 cm · Check');
    expect(label(tester, 'z_frame_height_label'), '≈ 40 cm');
  });

  testWidgets('Next: no size is reported; the image keeps the photo\'s shape',
      (tester) async {
    final h = await pumpSizeStep(tester, phone, known: ZArtworkSize.unknown);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('z_frame_continue')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    final r = h.result!;
    expect(r.size, isNull);
    expect(r.shownSize, isNull);
    expect(r.anchorSize, isNull);
    expect(r.outputAspectWH, closeTo(0.75, 0.02));
  });

  testWidgets(
      'the sheet opens empty, still offers the common sizes, and a typed '
      'side fills in the other', (tester) async {
    await pumpSizeStep(tester, phone, known: ZArtworkSize.unknown);
    await tester.tap(find.byKey(const Key('z_frame_size')));
    await tester.pumpAndSettle();
    expect(field(tester, 'height'), '');
    expect(field(tester, 'width'), '');
    expect(find.byKey(const Key('z_size_preset_40 × 30')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('z_size_field_height')));
    await tester.enterText(
        find.descendant(
            of: find.byKey(const Key('z_size_field_height')),
            matching: find.byType(EditableText)),
        '24');
    await tester.pump();
    // The outline is 4 : 3.
    expect(field(tester, 'width'), '≈ 18');
    await tester.ensureVisible(find.byKey(const Key('z_size_confirm')));
    await tester.tap(find.byKey(const Key('z_size_confirm')));
    await tester.pumpAndSettle();
    final b = sizeButton(tester);
    expect(b.label, '24 × 18 cm');
    expect(b.icon, ZLineIconKind.sizeConfirmed);
    expect(label(tester, 'z_frame_height_label'), '24 cm');
  });

  testWidgets('"I don’t know" leaves it unknown', (tester) async {
    await pumpSizeStep(tester, phone, known: ZArtworkSize.unknown);
    await tester.tap(find.byKey(const Key('z_frame_size')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('z_size_keep')));
    await tester.tap(find.byKey(const Key('z_size_keep')));
    await tester.pumpAndSettle();
    expect(sizeButton(tester).label, 'Size · Check');
  });

  group('nested outlines', () {
    testWidgets('no outline gets a guess, nor the full photo', (tester) async {
      await pumpStep(tester, saturn(), known: ZArtworkSize.unknown);
      for (final chip in [2, 1, 0]) {
        await selectChip(tester, chip);
        expect(sizeButton(tester).label, 'Size · Check', reason: '$chip');
      }
      await tester.tap(find.byKey(const Key('z_frame_full')));
      await tester.pump();
      expect(sizeButton(tester).label, 'Size · Check');
    });

    testWidgets(
        'a confirmed size is shown, the other outlines are scaled from it, '
        'and it is kept when the step is reopened', (tester) async {
      final h = await pumpStep(tester, saturn(), known: ZArtworkSize.unknown);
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
      await selectChip(tester, 0);
      expect(sizeButton(tester).label, startsWith('≈ '));
      await selectChip(tester, 2);
      final r = await next(tester, h);
      expect(r.size!.source, ZSizeSource.confirmed);

      await tester.pumpWidget(const SizedBox());
      await pumpStep(tester, saturn(),
          known: ZArtworkSize.unknown, previous: r);
      expect(sizeButton(tester).label, '70 × 50 cm');
    });
  });

  testWidgets('editor: nothing reported until the user confirms a size',
      (tester) async {
    final shown = <ZArtworkSize>[];
    await pumpEditor(
      tester,
      ZImageEditor(
        imageBytesList: [testPng(w: 300, h: 400)],
        frameDetector: FakeDetector([rect('With frame', 0.1)]),
        enableSizeTools: true,
        artworkSize: ZArtworkSize.unknown,
        theme: sizeTheme,
        onArtworkSize: shown.add,
        onSaveAll: (_) {},
        onCancel: () {},
      ),
    );
    expect(sizeButton(tester).label, 'Size · Check');
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await settleAsync(tester, 60);
    expect(shown, isEmpty);
  });

  testWidgets('the size sheet alone: empty only when asked not to prefill',
      (tester) async {
    for (final prefill in [true, false]) {
      await tester.pumpWidget(MaterialApp(
        home: ZArtworkSizeSheet(
          key: ValueKey(prefill),
          theme: sizeTheme,
          estimatedAspectHW: 4 / 3,
          prefillFromShape: prefill,
          onConfirm: (_) {},
          onKeepEstimate: () {},
        ),
      ));
      await tester.pump();
      expect(field(tester, 'height'), prefill ? '40' : '');
      expect(field(tester, 'width'), prefill ? '30' : '');
    }
  });
}
