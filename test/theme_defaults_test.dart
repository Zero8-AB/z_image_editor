import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:z_image_editor/image_editor.dart';

/// The package defaults are product-neutral (iOS-like); apps set their own
/// brand colours explicitly.
void main() {
  const t = ZImageEditorTheme();

  test('light sheet defaults are neutral', () {
    expect(t.sheetColor, const Color(0xFFFFFFFF));
    expect(t.sheetTextColor, const Color(0xFF1C1C1E));
    expect(t.sheetMutedColor, const Color(0xFF6C6C70));
    expect(t.sheetBorderColor, const Color(0xFFE5E5EA));
    expect(t.sheetFieldColor, const Color(0xFFFFFFFF));
    expect(t.sheetSelectedFillColor, const Color(0xFFE5F0FF));
    expect(t.sheetAccentColor, const Color(0xFF007AFF));
    expect(t.sheetAccentColor, t.tabSelectedColor);
    expect(t.sheetInfoFillColor, const Color(0xFFF2F2F7));
    expect(t.sheetEstimatedFillColor, const Color(0xFFF8F8FA));
    expect(t.sheetEstimatedBorderColor, const Color(0xFF8E8E93));
    expect(t.sheetBestFitColor, const Color(0xFF0056B3));
  });

  test('size sheet defaults are neutral', () {
    expect(t.sizeFieldColor, const Color(0xFFF2F2F7));
    expect(t.sizeFieldTextColor, const Color(0xFF1C1C1E));
    expect(t.sizeFieldFocusColor, const Color(0xFF007AFF));
    expect(t.sizeFieldEstimatedColor, const Color(0xFF8E8E93));
    expect(t.sizeLabelColor, const Color(0xFF1C1C1E));
    expect(t.sizeHelperColor, const Color(0xFF6C6C70));
    expect(t.sizeOptionColor, const Color(0xFFF2F2F7));
    expect(t.sizeOptionTextColor, const Color(0xFF1C1C1E));
    expect(t.sizeOptionSelectedColor, const Color(0xFF0066CC));
    expect(t.sizeOptionSelectedTextColor, const Color(0xFFFFFFFF));
    expect(t.sizeOptionBestFitColor, const Color(0xFFE5F0FF));
  });

  test('hint banner, measurement and round-frame fill defaults are neutral',
      () {
    expect(t.hintBannerColor, const Color(0xFF2C2C2E));
    expect(t.hintBodyColor, const Color(0xFFC7C7CC));
    expect(t.measurementColor, const Color(0xFFC93400));
    expect(t.handleColor, const Color(0xFFFFFFFF));
    final editor = ZImageEditor(
      imageBytesList: const [],
      onSaveAll: (_) {},
      onCancel: () {},
    );
    expect(editor.roundFrameFill, const Color(0xFFF2F2F7));
  });

  test('text on the default fills keeps WCAG AA contrast (4.5:1)', () {
    double ratio(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    final pairs = <(Color, Color)>[
      (t.sheetTextColor, t.sheetColor),
      (t.sheetMutedColor, t.sheetColor),
      (t.sheetMutedColor, t.sheetInfoFillColor),
      (t.sizeFieldTextColor, t.sizeFieldColor),
      (t.sizeLabelColor, t.sheetColor),
      (t.sizeHelperColor, t.sheetColor),
      (t.sizeOptionTextColor, t.sizeOptionColor),
      (t.sizeOptionSelectedTextColor, t.sizeOptionSelectedColor),
      (t.sizeOptionBestFitColor, t.sizeOptionSelectedColor),
      (t.hintBodyColor, t.hintBannerColor),
      // The measurement pill draws its label in textColor.
      (t.textColor, t.measurementColor),
    ];
    for (final (fg, bg) in pairs) {
      expect(ratio(fg, bg), greaterThanOrEqualTo(4.5), reason: '$fg on $bg');
    }
  });
}
