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

  group('smaller common sizes', () {
    test('the standard small formats, portrait (H × W)', () {
      expect([
        for (final s in ZCommonSizes.small) s.label
      ], [
        '15 × 10',
        '18 × 13',
        '20 × 15',
        '24 × 18',
        '25 × 20',
        '30 × 20',
        '30 × 24',
        'A5 · 21 × 14.8',
      ]);
      expect([for (final s in ZCommonSizes.smallSquare) s.label],
          ['20 × 20', '25 × 25']);
      for (final s in ZCommonSizes.small) {
        expect(s.heightCm, greaterThan(s.widthCm), reason: s.label);
        expect(s.heightCm, lessThanOrEqualTo(30), reason: s.label);
        expect(s.landscape.heightCm, s.widthCm);
      }
      for (final s in ZCommonSizes.smallSquare) {
        expect(s.heightCm, s.widthCm);
      }
    });

    test('all: every list, no size twice', () {
      expect(
          ZCommonSizes.all.length,
          ZCommonSizes.square.length +
              ZCommonSizes.portrait.length +
              ZCommonSizes.smallSquare.length +
              ZCommonSizes.small.length);
      final seen = <String>{};
      for (final s in ZCommonSizes.all) {
        expect(seen.add('${s.heightCm}x${s.widthCm}'), isTrue, reason: s.label);
      }
      for (final s in [...ZCommonSizes.small, ...ZCommonSizes.portrait]) {
        expect(ZCommonSizes.all, contains(s));
      }
    });

    test('the guess from a photo\'s shape is unchanged: medium sizes only', () {
      // The lists the estimate reads.
      expect([
        for (final s in ZCommonSizes.portrait) s.label
      ], [
        '40 × 30',
        '50 × 40',
        '70 × 50',
        '100 × 70',
        'A3 · 42 × 30',
        'A4 · 30 × 21',
      ]);
      expect([for (final s in ZCommonSizes.square) s.label],
          ['50 × 50', '40 × 40', '30 × 30', '70 × 70']);
      // Shapes of the small formats still get a medium-sized guess.
      final shapes = {
        25 / 20: '50 × 40',
        24 / 18: '40 × 30',
        18 / 13: '70 × 50',
        21 / 14.8: '100 × 70',
        1.0: '50 × 50',
      };
      shapes.forEach((aspect, want) {
        expect(ZCommonSizes.estimate(aspect).hwText, want,
            reason: 'aspect $aspect');
        expect(ZCommonSizes.estimate(1 / aspect).aspectHW,
            closeTo(1 / ZCommonSizes.estimate(aspect).aspectHW, 1e-9));
      });
      // 3 : 2 (15 × 10, 30 × 20): the nearest medium shape, as before.
      expect(ZCommonSizes.estimate(1.5).hwText, '100 × 70');
      // The size sheet's quick picks for a shape: as before.
      expect(ZCommonSizes.forAspect(1.25), hasLength(6));
      expect(ZCommonSizes.forAspect(1.0), hasLength(10));
      for (final s in ZCommonSizes.forAspect(1.25)) {
        expect(ZCommonSizes.small, isNot(contains(s)));
      }
    });

    test('nearest: a size known roughly is its standard format', () {
      final cases = {
        (25.4, 19.7): '25 × 20',
        (17.6, 13.3): '18 × 13',
        (24.4, 17.6): '24 × 18',
        (29.5, 24.3): '30 × 24',
        (15.2, 9.8): '15 × 10',
        (20.3, 14.7): '20 × 15',
        (30.6, 19.6): '30 × 20',
        (20.9, 15.0): 'A5 · 21 × 14.8',
        (51.0, 39.2): '50 × 40',
        (40.6, 30.4): '40 × 30',
        (41.8, 29.9): 'A3 · 42 × 30',
        (29.6, 21.3): 'A4 · 30 × 21',
        (98.5, 71.0): '100 × 70',
        (20.4, 19.8): '20 × 20',
        (49.2, 50.9): '50 × 50',
      };
      cases.forEach((size, want) {
        expect(ZCommonSizes.nearest(size.$1, size.$2)?.label, want,
            reason: '$size');
      });
    });

    test('nearest: wide art gets the size turned to landscape', () {
      final s = ZCommonSizes.nearest(19.7, 25.4)!;
      expect((s.heightCm, s.widthCm), (20, 25));
      expect(ZCommonSizes.nearest(13.2, 17.7)!.label, '13 × 18');
      expect(ZCommonSizes.nearest(29.8, 42.5)!.label, 'A3 · 30 × 42');
    });

    test('nearest: none when not close on both sides', () {
      expect(ZCommonSizes.nearest(46, 36), isNull);
      // One side fits, the other does not.
      expect(ZCommonSizes.nearest(25, 17), isNull);
      expect(ZCommonSizes.nearest(60, 25), isNull);
      // A shape alone is not a size: 12.5 × 10 is not 25 × 20.
      expect(ZCommonSizes.nearest(12.5, 10), isNull);
      expect(ZCommonSizes.nearest(0, 20), isNull);
      expect(ZCommonSizes.nearest(-25, 20), isNull);
      expect(ZCommonSizes.nearest(double.nan, 20), isNull);
      expect(ZCommonSizes.nearest(25, double.infinity), isNull);
    });

    test('nearest: the tolerance is the caller\'s', () {
      expect(ZCommonSizes.nearest(26.5, 20), isNull);
      expect(ZCommonSizes.nearest(26.5, 20, tolerance: 0.08)!.label, '25 × 20');
      expect(ZCommonSizes.nearest(25.2, 20.1, tolerance: 0)?.label, isNull);
      expect(ZCommonSizes.nearest(25, 20, tolerance: 0)!.label, '25 × 20');
    });

    test('nearest: only squares for a round artwork', () {
      expect(ZCommonSizes.nearest(40, 30, squareOnly: true), isNull);
      expect(
          ZCommonSizes.nearest(40.5, 39.6, squareOnly: true)!.label, '40 × 40');
      expect(
          ZCommonSizes.nearest(24.6, 25.3, squareOnly: true)!.label, '25 × 25');
      expect(ZCommonSizes.nearest(45, 45, squareOnly: true), isNull);
    });

    test('nearest: of two formats that both fit, the closer one', () {
      // Between 24 × 18 and 25 × 20.
      expect(ZCommonSizes.nearest(24.2, 18.4)!.label, '24 × 18');
      expect(ZCommonSizes.nearest(24.8, 19.5)!.label, '25 × 20');
      // Between A4 and 30 × 20 / 30 × 24.
      expect(ZCommonSizes.nearest(30, 21.2)!.label, 'A4 · 30 × 21');
      expect(ZCommonSizes.nearest(30, 20.3)!.label, '30 × 20');
    });
  });
}
