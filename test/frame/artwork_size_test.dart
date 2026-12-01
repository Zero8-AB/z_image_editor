import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:z_image_editor/z_image_editor.dart';

void main() {
  test('formatCm / parseCm', () {
    expect(formatCm(50), '50');
    expect(formatCm(0.1), '0.1');
    expect(formatCm(42.04), '42');
    expect(parseCm('≈ 2'), 2);
    expect(parseCm('50,5'), 50.5);
    expect(parseCm(' 40 cm'), 40);
    expect(parseCm(''), isNull);
    expect(parseCm('0'), isNull);
    expect(parseCm('abc'), isNull);
  });

  test('ZArtworkSize: H × W text, exactness, aspect', () {
    const s = ZArtworkSize(heightCm: 50, widthCm: 40, depthCm: 2);
    expect(s.hwText, '50 × 40');
    expect(s.isExact, isTrue);
    expect(s.aspectHW, 1.25);
    expect(s.copyWith(source: ZSizeSource.estimated).isExact, isFalse);
    expect(s, const ZArtworkSize(heightCm: 50, widthCm: 40, depthCm: 2));
  });

  test('ZArtworkSize.includesFrame: unknown by default, part of equality', () {
    const s = ZArtworkSize(heightCm: 50, widthCm: 40, depthCm: 2);
    expect(s.includesFrame, isNull);
    final framed = s.copyWith(includesFrame: true);
    expect(framed.includesFrame, isTrue);
    expect(framed, isNot(s));
    expect(framed.hashCode, isNot(s.hashCode));
    expect(framed.copyWith(includesFrame: false), isNot(framed));
    // copyWith keeps the flag.
    expect(framed.copyWith(depthCm: 3).includesFrame, isTrue);
    expect(framed.toString(), contains('including frame'));
    expect(framed.copyWith(includesFrame: false).toString(),
        contains('without frame'));
    expect(s.toString(), isNot(contains('frame')));
  });

  group('ZCommonSizes', () {
    test('upright art gets upright sizes, wide art wide sizes', () {
      expect(ZCommonSizes.forAspect(1.25).first.label, '40 × 30');
      expect(ZCommonSizes.forAspect(0.8).first.label, '30 × 40');
      expect(ZCommonSizes.forAspect(0.8)[4].label, 'A3 · 30 × 42');
    });

    test('best fit only when the shape matches', () {
      expect(ZCommonSizes.bestFit(1.25)!.label, '50 × 40');
      expect(ZCommonSizes.bestFit(1.33)!.label, '40 × 30');
      expect(ZCommonSizes.bestFit(0.8)!.label, '40 × 50');
      expect(ZCommonSizes.bestFit(1.43)!.label, '100 × 70');
      expect(ZCommonSizes.bestFit(0.25), isNull);
      // Square (round frames): 50 × 50 first.
      expect(ZCommonSizes.bestFit(1.0)!.label, '50 × 50');
      expect(ZCommonSizes.forAspect(1.02).first.label, '50 × 50');
      expect(ZCommonSizes.forAspect(1.25).any((s) => s.heightCm == s.widthCm),
          isFalse);
    });

    test('estimate: the common size when one has the shape', () {
      final s = ZCommonSizes.estimate(1.4);
      expect((s.heightCm, s.widthCm), (70, 50));
      expect(s.source, ZSizeSource.estimated);
      expect(s.isExact, isFalse);
      expect(ZCommonSizes.estimate(1.0).hwText, '50 × 50');
    });

    test(
        'estimate: no common size has the shape: the shape itself, as large '
        'as the typical size, in 5 cm steps', () {
      // A TV, 16 : 9 landscape and turned.
      for (final aspect in [9 / 16, 16 / 9]) {
        expect(ZCommonSizes.bestFit(aspect), isNull);
        final s = ZCommonSizes.estimate(aspect);
        expect(s.source, ZSizeSource.estimated);
        expect(s.aspectHW / aspect, closeTo(1, 0.06));
        expect(s.heightCm * s.widthCm, closeTo(50 * 40, 200));
        expect(s.heightCm % 5, 0);
        expect(s.widthCm % 5, 0);
      }
      expect(ZCommonSizes.estimate(9 / 16).hwText, '35 × 60');
      expect(ZCommonSizes.estimate(16 / 9).hwText, '60 × 35');
      // Extreme strips keep positive sides.
      expect(ZCommonSizes.estimate(1 / 400).heightCm, 5);
      expect(ZCommonSizes.estimate(400).widthCm, 5);
    });

    test(
        'estimate has no scale: a door (200 × 80 cm, 5 : 2; about 3 : 1 '
        'with its casing) reads as a small strip', () {
      expect(ZCommonSizes.estimate(200 / 80).hwText, '70 × 30');
      expect(ZCommonSizes.estimate(3.03).hwText, '80 × 25');
      expect(ZCommonSizes.estimate(2.9).hwText, '75 × 25');
    });

    test(
        'estimateOrNull: a size only for shapes artworks of common formats '
        'have', () {
      // A common size, a screen and a 2 : 1 poster, upright and wide.
      for (final a in [1.0, 1.25, 1.4, 4 / 3, 16 / 9, 2.0, 2.1]) {
        expect(ZCommonSizes.estimateOrNull(a), ZCommonSizes.estimate(a),
            reason: '$a');
        expect(ZCommonSizes.estimateOrNull(1 / a), ZCommonSizes.estimate(1 / a),
            reason: '1 / $a');
      }
      // A door, a door with its casing, a long strip.
      for (final a in [2.2, 200 / 80, 3.03, 7.0, 400.0]) {
        expect(ZCommonSizes.estimateOrNull(a), isNull, reason: '$a');
        expect(ZCommonSizes.estimateOrNull(1 / a), isNull, reason: '1 / $a');
      }
      for (final a in [0.0, -1.0, double.nan, double.infinity]) {
        expect(ZCommonSizes.estimateOrNull(a), isNull, reason: '$a');
      }
    });

    test('stretch: how far a shape is from the nearest common size', () {
      expect(ZCommonSizes.stretch(1.25), 0);
      expect(ZCommonSizes.stretch(1.0), 0);
      expect(ZCommonSizes.stretch(16 / 9), closeTo(0.22, 0.01));
      expect(ZCommonSizes.stretch(9 / 16), closeTo(0.22, 0.01));
      expect(ZCommonSizes.stretch(200 / 80), closeTo(0.56, 0.01));
      expect(ZCommonSizes.stretch(2.0), lessThan(ZCommonSizes.maxRoughStretch));
      expect(ZCommonSizes.stretch(200 / 80),
          greaterThan(ZCommonSizes.maxRoughStretch));
    });

    test('estimate: the size keeps the photo’s shape, whatever it is', () {
      for (var a = 0.2; a < 5; a *= 1.03) {
        final s = ZCommonSizes.estimate(a);
        // Within a common size's tolerance, or the 5 cm rounding.
        expect(ZCommonSizes.shapeDiff(s.aspectHW, a), lessThan(0.2),
            reason: 'aspect $a -> ${s.hwText}');
      }
    });

    test('ratio text', () {
      expect(ZCommonSizes.ratioText(1.25), 'about 5 : 4');
      expect(ZCommonSizes.ratioText(0.25), 'wide, about 1 : 4');
      expect(ZCommonSizes.ratioText(2.0), 'tall, about 2 : 1');
      expect(ZCommonSizes.ratioText(1.0), 'about 1 : 1');
    });

    test('depth presets and default', () {
      expect([for (final p in ZDepthPreset.all) '${p.label} ${formatCm(p.cm)}'],
          ['Paper 0.1', 'Canvas 2', 'Deep canvas 4', 'Framed 3']);
      expect(ZDepthPreset.defaultCm, 2);
    });
  });

  test('warpOutputSize keeps the real shape when given', () {
    // A 50 x 40 (H x W) artwork photographed from the side looks 300 wide,
    // 260 tall: the output must be 4 : 5 (W : H), not 300 x 260.
    const quad = [
      Offset(0, 0),
      Offset(300, 20),
      Offset(300, 240),
      Offset(0, 260)
    ];
    final s = ZQuadMath.warpOutputSize(quad, aspectWH: 0.8);
    expect(s.width / s.height, closeTo(0.8, 0.01));
    final tall = ZQuadMath.warpOutputSize(
        const [Offset(0, 0), Offset(100, 0), Offset(100, 400), Offset(0, 400)],
        aspectWH: 0.5);
    expect(tall, const Size(200, 400));
    final capped = ZQuadMath.warpOutputSize(quad, aspectWH: 0.8, maxSide: 100);
    expect(capped.height, 100);
    expect(capped.width, 80);
  });
}
