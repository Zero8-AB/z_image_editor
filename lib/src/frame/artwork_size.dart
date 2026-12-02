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

  /// "Not known, and not to be guessed": no numbers. As the size known up
  /// front (`ZImageEditor.artworkSize`) it tells the frame step that a
  /// measurement was tried and gave nothing, so the size is shown as
  /// unknown instead of the "≈" guess from the photo's shape (which says
  /// nothing about scale); a size the user confirms, or one scaled from
  /// it, is shown as usual.
  static const unknown = ZArtworkSize(
    heightCm: 0,
    widthCm: 0,
    source: ZSizeSource.estimated,
  );

  /// Whether this is [unknown]: an estimate without numbers.
  ///
  /// Only an estimate counts: a size from another source must have
  /// positive sides (a `measured` 0 × 0 is not "found nothing", it would
  /// be shown as an exact "0 × 0 cm"). Pass [unknown] for that.
  bool get isUnknown =>
      source == ZSizeSource.estimated && !(heightCm > 0 && widthCm > 0);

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

  /// Smaller standard formats (photo and small frame sizes, portrait):
  /// 10 × 15, 13 × 18, 15 × 20, 18 × 24, 20 × 25 (8 × 10 in), 20 × 30,
  /// 24 × 30 and A5.
  ///
  /// Not part of [portrait]: a photo has no scale, so the "≈" guess from
  /// its shape ([estimate], [bestFit], [forAspect]) stays with the
  /// medium sizes. These are for a size that is known roughly (measured by
  /// the phone, typed) and is to be matched to a standard format: see
  /// [all] and [nearest].
  static const small = [
    ZCommonSize(15, 10),
    ZCommonSize(18, 13),
    ZCommonSize(20, 15),
    ZCommonSize(24, 18),
    ZCommonSize(25, 20),
    ZCommonSize(30, 20),
    ZCommonSize(30, 24),
    ZCommonSize(21, 14.8, 'A5'),
  ];

  /// Smaller square sizes (see [small]).
  static const smallSquare = [
    ZCommonSize(20, 20),
    ZCommonSize(25, 25),
  ];

  /// Every common size, small to large formats alike: [square],
  /// [portrait], [smallSquare] and [small] (portrait orientation).
  static const all = [...square, ...portrait, ...smallSquare, ...small];

  /// The common size closest to [heightCm] × [widthCm], in that
  /// orientation, when both sides are within [tolerance] (relative) of
  /// it; null when none is. [squareOnly]: only square sizes (a round
  /// artwork's diameter).
  ///
  /// Unlike [bestFit], which only knows a shape, this matches a size: a
  /// 25 × 20 cm artwork is 25 × 20, not 50 × 40.
  static ZCommonSize? nearest(
    double heightCm,
    double widthCm, {
    double tolerance = 0.04,
    bool squareOnly = false,
  }) {
    if (!(heightCm > 0) || !(widthCm > 0)) return null;
    ZCommonSize? best;
    var bestOff = double.infinity;
    for (final size in all) {
      final isSquare = size.heightCm == size.widthCm;
      if (squareOnly && !isSquare) continue;
      for (final s in isSquare ? [size] : [size, size.landscape]) {
        final off = math.max(
          (heightCm - s.heightCm).abs() / s.heightCm,
          (widthCm - s.widthCm).abs() / s.widthCm,
        );
        if (off < bestOff - 1e-12) {
          bestOff = off;
          best = s;
        }
      }
    }
    return bestOff <= tolerance ? best : null;
  }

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
