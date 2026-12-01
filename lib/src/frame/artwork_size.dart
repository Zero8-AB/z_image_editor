import 'dart:math' as math;

/// Where an artwork size comes from.
enum ZSizeSource {
  /// Guessed from the photo's shape and the common sizes (shown with ≈).
  estimated,

  /// Typed or picked by the user in the size sheet.
  confirmed,

  /// Measured by the phone (depth sensor).
  measured,

  /// Known from the artwork's details (form fields).
  details,
}

/// Real size of an artwork in centimetres: always height × width × depth.
class ZArtworkSize {
  final double heightCm;
  final double widthCm;

  /// Null = not given (the size sheet defaults to 2 cm).
  final double? depthCm;
  final ZSizeSource source;

  /// Whether the size is the outside of the frame: true when it was
  /// confirmed in the size sheet on the outermost outline (fields headed
  /// "Dimensions, including frame"), false when on an outline inside it
  /// (mat window, artwork: "without frame"). Null when not known: sizes from
  /// the artwork's details, measured sizes and "≈" estimates.
  ///
  /// Follows [ZArtworkSizeSheet.includesFrame]: on a photo with a single
  /// outline (no frame found) it is true, as the sheet asked for the size
  /// "including frame".
  final bool? includesFrame;

  const ZArtworkSize({
    required this.heightCm,
    required this.widthCm,
    this.depthCm,
    this.source = ZSizeSource.confirmed,
    this.includesFrame,
  });

  /// Whether the numbers are known (not a guess): no "≈".
  bool get isExact => source != ZSizeSource.estimated;

  /// Height / width.
  double get aspectHW => heightCm / widthCm;

  ZArtworkSize copyWith({
    double? heightCm,
    double? widthCm,
    double? depthCm,
    ZSizeSource? source,
    bool? includesFrame,
  }) =>
      ZArtworkSize(
        heightCm: heightCm ?? this.heightCm,
        widthCm: widthCm ?? this.widthCm,
        depthCm: depthCm ?? this.depthCm,
        source: source ?? this.source,
        includesFrame: includesFrame ?? this.includesFrame,
      );

  /// "50 × 40" (no unit), numbers without trailing ".0".
  String get hwText => '${formatCm(heightCm)} × ${formatCm(widthCm)}';

  @override
  bool operator ==(Object other) =>
      other is ZArtworkSize &&
      other.heightCm == heightCm &&
      other.widthCm == widthCm &&
      other.depthCm == depthCm &&
      other.source == source &&
      other.includesFrame == includesFrame;

  @override
  int get hashCode =>
      Object.hash(heightCm, widthCm, depthCm, source, includesFrame);

  @override
  String toString() => 'ZArtworkSize($hwText × ${depthCm ?? '-'} cm, $source'
      '${switch (includesFrame) {
        true => ', including frame',
        false => ', without frame',
        null => '',
      }})';
}

/// "50", "0.1", "42.5" (one decimal at most, no trailing zero).
String formatCm(double v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(1);
}

/// Parses "50", "50,5", "≈ 2", " 40 cm"; null when empty/invalid/<= 0.
double? parseCm(String text) {
  final t =
      text.replaceAll('≈', '').replaceAll('cm', '').replaceAll(',', '.').trim();
  if (t.isEmpty) return null;
  final v = double.tryParse(t);
  return v == null || v <= 0 ? null : v;
}

/// A common artwork / paper size, height × width in portrait orientation.
class ZCommonSize {
  final String? name;
  final double heightCm;
  final double widthCm;

  const ZCommonSize(this.heightCm, this.widthCm, [this.name]);

  /// The same size turned to landscape (wide art).
  ZCommonSize get landscape => ZCommonSize(widthCm, heightCm, name);

  double get aspectHW => heightCm / widthCm;

  /// "50 × 40", "A3 · 42 × 30".
  String get label =>
      '${name == null ? '' : '$name · '}${formatCm(heightCm)} × ${formatCm(widthCm)}';
}

/// Common sizes and how they are matched to a photo's shape.
class ZCommonSizes {
  ZCommonSizes._();

  static const portrait = [
    ZCommonSize(40, 30),
    ZCommonSize(50, 40),
    ZCommonSize(70, 50),
    ZCommonSize(100, 70),
    ZCommonSize(42, 30, 'A3'),
    ZCommonSize(30, 21, 'A4'),
  ];

  /// Square sizes (round frames, square canvases); offered first when the
  /// artwork is (nearly) square.
  static const square = [
    ZCommonSize(50, 50),
    ZCommonSize(40, 40),
    ZCommonSize(30, 30),
    ZCommonSize(70, 70),
  ];

  /// How close (relative) a size's shape must be to count as a match.
  static const double tolerance = 0.05;

  /// The list oriented like the artwork: portrait sizes for upright art
  /// (H ≥ W), landscape for wide art; square sizes first for square art.
  static List<ZCommonSize> forAspect(double aspectHW) {
    final oriented =
        aspectHW >= 1 ? portrait : [for (final s in portrait) s.landscape];
    return shapeDiff(aspectHW, 1) <= tolerance
        ? [...square, ...oriented]
        : oriented;
  }

  /// Relative shape difference (0 = same shape).
  static double shapeDiff(double a, double b) =>
      (math.log(a) - math.log(b)).abs();

  /// The best-matching common size for [aspectHW], or null when no size
  /// is within [tolerance].
  static ZCommonSize? bestFit(double aspectHW) {
    ZCommonSize? best;
    var bestDiff = double.infinity;
    for (final s in forAspect(aspectHW)) {
      final d = shapeDiff(s.aspectHW, aspectHW);
      if (d < bestDiff - 1e-9) {
        best = s;
        bestDiff = d;
      }
    }
    return bestDiff <= tolerance ? best : null;
  }

  /// The size assumed when no common size has the artwork's shape: a
  /// medium-sized artwork (the middle of the common sizes).
  static const typical = ZCommonSize(50, 40);

  /// Sides of [estimate]'s fallback are rounded to this many centimetres,
  /// so the numbers read as rough.
  static const double roughStepCm = 5;

  /// The "≈" size for a shape seen in a photo. A photo has no scale, so
  /// this is a guess either way: the best-matching common size, or, when
  /// no common size has the shape (a 16 : 9 screen, a long strip), the
  /// photo's own shape at the area of the [typical] size, with the sides
  /// rounded to [roughStepCm].
  ///
  /// Always answers, also for a shape no artwork has: where the size is
  /// shown to the user, use [estimateOrNull].
  static ZArtworkSize estimate(double aspectHW) {
    final fit = bestFit(aspectHW);
    if (fit != null) {
      return ZArtworkSize(
        heightCm: fit.heightCm,
        widthCm: fit.widthCm,
        source: ZSizeSource.estimated,
      );
    }
    final area = typical.heightCm * typical.widthCm;
    double rough(double cm) =>
        math.max(1, (cm / roughStepCm).round()) * roughStepCm;
    return ZArtworkSize(
      heightCm: rough(math.sqrt(area * aspectHW)),
      widthCm: rough(math.sqrt(area / aspectHW)),
      source: ZSizeSource.estimated,
    );
  }

  /// A shape further than this (relative, see [shapeDiff]) from every
  /// common size gets no size from [estimateOrNull]: taller than about
  /// 2.1 : 1 or wider than 1 : 2.1 (the common sizes end at 10 : 7).
  ///
  /// A screen (16 : 9) and a 2 : 1 poster are within it. A door, a
  /// window, a shelf or a scroll are not: a photo has no scale, and the
  /// area of the [typical] size says nothing about them (a 200 × 80 cm
  /// door would read "≈ 80 × 25 cm").
  static const double maxRoughStretch = 0.4;

  /// How far [aspectHW] is from the nearest common size's shape
  /// ([shapeDiff]; 0 = a common size has the shape).
  static double stretch(double aspectHW) {
    var best = double.infinity;
    for (final s in forAspect(aspectHW)) {
      best = math.min(best, shapeDiff(s.aspectHW, aspectHW));
    }
    return best;
  }

  /// [estimate], or null for a shape that no artwork of a common format
  /// has (further than [maxRoughStretch] from every common size, or not a
  /// positive number): the size is then left for the user to give instead
  /// of shown as a guess.
  static ZArtworkSize? estimateOrNull(double aspectHW) {
    if (!aspectHW.isFinite || aspectHW <= 0) return null;
    return stretch(aspectHW) > maxRoughStretch ? null : estimate(aspectHW);
  }

  /// "about 5 : 4", "wide, about 1 : 4" — the shape as small whole numbers
  /// (H : W).
  static String ratioText(double aspectHW) {
    var bestP = 1, bestQ = 1;
    var bestErr = double.infinity;
    for (var q = 1; q <= 10; q++) {
      final p = (aspectHW * q).round();
      if (p < 1 || p > 10) continue;
      final err = shapeDiff(p / q, aspectHW);
      if (err < bestErr - 1e-9) {
        bestErr = err;
        bestP = p;
        bestQ = q;
      }
    }
    final g = _gcd(bestP, bestQ);
    final text = 'about ${bestP ~/ g} : ${bestQ ~/ g}';
    if (aspectHW < 0.6) return 'wide, $text';
    if (aspectHW > 1.7) return 'tall, $text';
    return text;
  }

  static int _gcd(int a, int b) => b == 0 ? a : _gcd(b, a % b);
}

/// Depth quick picks (cm).
class ZDepthPreset {
  final String label;
  final double cm;
  const ZDepthPreset(this.label, this.cm);

  static const all = [
    ZDepthPreset('Paper', 0.1),
    ZDepthPreset('Canvas', 2),
    ZDepthPreset('Deep canvas', 4),
    ZDepthPreset('Framed', 3),
  ];

  /// Default depth when nothing is known.
  static const double defaultCm = 2;
}
