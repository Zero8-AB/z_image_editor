import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter/material.dart' show Material;

import '../theme/themed_controls.dart';
import '../theme/z_image_editor_theme.dart';
import 'artwork_size.dart';
import 'frame_detector.dart';
import 'photo_hint_banner.dart';
import 'photo_quality.dart';
import 'measurement_lines.dart';
import 'perspective_warp.dart';
import 'quad_math.dart';
import 'rect_aspect.dart';
import 'shape_label.dart';
import 'size_sheet.dart';

/// At most this many outline chips are shown, whatever the detector returns.
const int kMaxFrameCandidates = 3;

/// How far (relative) a size from the artwork's details may be from the
/// photo's estimated H : W and still be used as the exact size.
const double kKnownSizeAspectTolerance = 0.12;

/// What the frame step hands back to the editor: the outline the user
/// ended with and everything needed to reopen the step as it was left
/// (see [ZImageEditor.initialFrameStates]).
class FrameCropResult {
  /// The image to continue editing with, or null to keep the original
  /// unchanged (full photo, not turned, no enhancement).
  final Uint8List? outputBytes;

  /// The corners the user ended with, normalized in the *turned* view
  /// (TL, TR, BR, BL on screen).
  final List<Offset> corners;

  /// Quarter turns clockwise applied in the frame step.
  final int quarterTurns;

  /// Index of the chip the outline came from (null: full photo / manual).
  final int? baseCandidate;

  /// Whether the outline was dragged after choosing [baseCandidate].
  final bool edited;

  /// The detector's candidates, so reopening the step does not detect again.
  final List<ZFrameCandidate> candidates;

  /// Whether detection finished (an empty [candidates] then means "nothing
  /// found", not "not run yet").
  final bool detectionDone;

  /// Whether the enhancer toggle was on.
  final bool enhanceOn;

  /// The enhancer output (cached for reopening), or null if none.
  final Uint8List? enhancedBytes;

  /// Whether the enhancer already ran.
  final bool enhancerRan;

  /// The size the user confirmed (or that was known/measured); null when
  /// only estimated.
  final ZArtworkSize? size;

  /// A size that was confirmed in the size sheet or measured (or known
  /// roughly from outside: a non-exact [FrameCropView.knownSize], source
  /// [ZSizeSource.estimated]), and the outline it was given for
  /// ([anchorCorners], normalized in the turned view like [corners]).
  /// Other outlines of the same object are sized from it, so [size] is
  /// null and [shownSize] an estimate when Next was
  /// pressed on another outline. Both null when no size is tied to an
  /// outline (none, or one from the artwork's details).
  final ZArtworkSize? anchorSize;
  final List<Offset>? anchorCorners;

  /// The chip [anchorSize] was given on (null: a hand-made outline or the
  /// full photo).
  final int? anchorCandidate;

  /// The size the step showed on Next: [size] when exact, else the "≈"
  /// estimate (source [ZSizeSource.estimated]); null when none was shown
  /// (no size tools, or no outline to estimate from).
  final ZArtworkSize? shownSize;

  /// Width / height the straightened image was given (null: no warp).
  final double? outputAspectWH;

  /// The photo hint found (null: none, or not checked).
  final ZPhotoIssue? photoIssue;

  /// Whether the photo check ran (so reopening the step does not repeat it).
  final bool photoChecked;

  /// Whether the user closed the hint (Use anyway or the cross).
  final bool hintClosed;

  /// Shape of the outline the image was cut to (round / oval: outside the
  /// ellipse is transparent or filled).
  final ZFrameShape shape;

  /// Shapes the user picked with "Wrong?", per chip (-1: hand-made / full
  /// photo outline), so reopening restores them.
  final Map<int, ZFrameShape> shapeOverrides;

  const FrameCropResult({
    this.shape = ZFrameShape.rectangle,
    this.shapeOverrides = const {},
    this.photoIssue,
    this.photoChecked = false,
    this.hintClosed = false,
    this.size,
    this.anchorSize,
    this.anchorCorners,
    this.anchorCandidate,
    this.shownSize,
    this.outputAspectWH,
    required this.outputBytes,
    required this.corners,
    required this.candidates,
    this.quarterTurns = 0,
    this.detectionDone = true,
    this.baseCandidate,
    this.edited = false,
    this.enhanceOn = false,
    this.enhancedBytes,
    this.enhancerRan = false,
  });

  /// This state without [outputBytes] (the straightened image): enough to
  /// reopen the step with, e.g. for a host that keeps the state of
  /// several photos in memory.
  ///
  /// [enhancedBytes] stays (a full-size encoded image once the one-tap fix
  /// has run), so the step reopens with the fix in place. With
  /// [dropEnhanced] it is left out too and the fix runs again on reopen:
  /// the state is then small. A fix that ran and gave no image (it found
  /// nothing to do, or it failed) stays "ran" and is not tried again on
  /// reopen.
  FrameCropResult withoutOutput({bool dropEnhanced = false}) =>
      outputBytes == null && !(dropEnhanced && enhancedBytes != null)
          ? this
          : FrameCropResult(
              shape: shape,
              shapeOverrides: shapeOverrides,
              photoIssue: photoIssue,
              photoChecked: photoChecked,
              hintClosed: hintClosed,
              size: size,
              anchorSize: anchorSize,
              anchorCorners: anchorCorners,
              anchorCandidate: anchorCandidate,
              shownSize: shownSize,
              outputBytes: null,
              corners: corners,
              candidates: candidates,
              quarterTurns: quarterTurns,
              detectionDone: detectionDone,
              baseCandidate: baseCandidate,
              edited: edited,
              enhanceOn: enhanceOn,
              enhancedBytes: dropEnhanced ? null : enhancedBytes,
              // A fix that ran and found nothing has nothing to drop: it
              // stays "ran", so it does not run again on reopen.
              enhancerRan:
                  dropEnhanced && enhancedBytes != null ? false : enhancerRan,
            );

  /// What the step saw (frame, mat, glass, shape), or null when the
  /// detector did not run or found no outline.
  ZFrameEvidence? get evidence => !detectionDone || candidates.isEmpty
      ? null
      : ZFrameEvidence.fromCandidates(
          candidates,
          glassReflections:
              enhancedBytes != null || photoIssue == ZPhotoIssue.glare,
          shapeOverrides: shapeOverrides,
        );
}

/// Signature of the function that rectifies the image; injectable for tests.
/// [corners] are normalized in the original (EXIF-oriented) image, in output
/// order TL, TR, BR, BL.
typedef FrameWarpFunction = Future<Uint8List> Function(
  Uint8List bytes,
  List<Offset> corners,
);

/// One solved height / width, remembered for the outline it was solved for.
class _AspectMemo {
  ui.Image? image;
  int turns = 0;
  List<Offset>? corners;
  double? value;
}

/// Key of the hand-made / full-photo outline in the shape overrides.
const int _manualShapeKey = -1;

/// Smallest outline (share of the image's area) a drag may leave.
const double _minOutlineArea = 0.0025;

/// How far (normalized) a given outline's corner may lie outside the image
/// and still be used, moved onto its edge (e.g. rounding in a live preview).
const double _outlineEdgeTolerance = 0.02;

/// [corners] when they are a usable outline (four finite points within
/// [_outlineEdgeTolerance] of 0..1, clamped into it; convex, clockwise TL,
/// TR, BR, BL, at least [_minOutlineArea]); else null.
List<Offset>? _validOutline(List<Offset>? corners) {
  if (corners == null || corners.length != 4) return null;
  const lo = -_outlineEdgeTolerance, hi = 1 + _outlineEdgeTolerance;
  for (final p in corners) {
    if (!p.dx.isFinite || !p.dy.isFinite) return null;
    if (p.dx < lo || p.dx > hi || p.dy < lo || p.dy > hi) return null;
  }
  final clamped = [for (final p in corners) ZQuadMath.clampUnit(p)];
  if (!ZQuadMath.isConvex(clamped, clockwiseOnly: true) ||
      ZQuadMath.area(clamped) < _minOutlineArea) {
    return null;
  }
  return List.unmodifiable(clamped);
}

/// The "choose the painting's rectangle" step: the photo with a draggable
/// four-corner outline, up to [kMaxFrameCandidates] detector outlines as
/// chips, and a tool row (Retake when [onRetake] is set, Rotate, Full
/// photo). The size and the enhancer toggle are small labels on the photo;
/// Reset appears under the tool row once there is something to reset.
class FrameCropView extends StatefulWidget {
  final Uint8List imageBytes;
  final ZFrameDetector? detector;
  final ZImageEnhancer? enhancer;
  final ZFrameCropLabels labels;
  final ZImageEditorTheme theme;
  final String cancelLabel;
  final String resetLabel;
  final bool enableMagnifyingGlass;

  /// State to restore when the step is reopened.
  final FrameCropResult? previous;

  /// Show the size on the photo, the measurement lines and the size sheet.
  final bool sizeTools;

  /// Size known before the step (artwork details or measured).
  ///
  /// One that is not exact ([ZSizeSource.estimated]: an estimate from
  /// outside, e.g. measured with some uncertainty) is the scale of the
  /// pre-selected outline, like a measured one, but stays an estimate: it
  /// is shown with "≈", ahead of the guess from the photo's shape, and
  /// does not set the straightened image's shape.
  ///
  /// [ZArtworkSize.unknown] says the size is not known and is not to be
  /// guessed: no "≈" size from the photo's shape is shown (the label reads
  /// [ZFrameCropLabels.sizeUnknownLabel], no measurement lines, the size
  /// sheet opens with empty fields) until the user gives one.
  final ZArtworkSize? knownSize;
  final ZSizeSheetLabels sizeLabels;

  /// An outline to start with instead of the full photo, e.g. one already
  /// found in a live camera preview: four normalized corners (0..1 on both
  /// axes, in the image as displayed, i.e. after EXIF orientation),
  /// top-left, top-right, bottom-right, bottom-left, like
  /// [ZFrameCandidate.corners].
  ///
  /// It is shown, with its handles, while [detector] runs and is replaced
  /// by the detector's outlines when it finds some (unless the user moved
  /// the outline meanwhile, as with the full photo). When the detector
  /// finds nothing (or there is none) it stays selected, and Reset returns
  /// to it. Not used when [previous] is given. Corners up to 0.02 outside
  /// 0..1 are moved onto the image's edge; the outline is ignored when
  /// invalid (not four finite points, a corner further outside, not
  /// convex and clockwise, or smaller than 0.25 % of the image).
  final List<Offset>? initialOutline;

  /// Checks the photo after detection and shows at most one hint.
  final ZPhotoChecker? photoChecker;
  final ZPhotoHintLabels hintLabels;

  /// "Retake" in the hint and in the tool row; null hides both.
  final VoidCallback? onRetake;

  final VoidCallback onCancel;
  final ValueChanged<FrameCropResult> onContinue;

  /// Defaults to [ZPerspectiveWarp.warpBytes].
  final FrameWarpFunction? warp;

  /// The host's faster straightening, tried first; what it does not take
  /// (null, or an error) goes to [ZPerspectiveWarp.warpBytes].
  final ZFrameWarper? warper;

  /// Colour outside a round / oval outline when the result can't keep
  /// transparency (e.g. the editor saves JPEG). Null: transparent.
  final Color? outsideFill;

  /// Called with the step's state whenever it changes (an outline chosen
  /// or dragged, a turn, Reset, a size, detection finishing), so a host
  /// can reopen the step later as it was left, also when it is left
  /// without Next. [FrameCropResult.outputBytes] is null in these.
  final ValueChanged<FrameCropResult>? onChanged;

  /// Space between the separator (the panel's top edge) and the chips.
  static const double chipsTopGap = 20;

  const FrameCropView({
    super.key,
    required this.imageBytes,
    required this.onCancel,
    required this.onContinue,
    this.detector,
    this.enhancer,
    this.labels = const ZFrameCropLabels(),
    this.theme = const ZImageEditorTheme(),
    this.cancelLabel = 'Cancel',
    this.resetLabel = 'Reset',
    this.enableMagnifyingGlass = true,
    this.previous,
    this.warp,
    this.warper,
    this.sizeTools = false,
    this.knownSize,
    this.initialOutline,
    this.sizeLabels = const ZSizeSheetLabels(),
    this.photoChecker,
    this.hintLabels = const ZPhotoHintLabels(),
    this.onRetake,
    this.outsideFill,
    this.onChanged,
  });

  @override
  State<FrameCropView> createState() => _FrameCropViewState();
}

Future<ui.Image> _decodeForDisplay(Uint8List bytes) async {
  // A display copy is enough (corners are normalized); cap its size to keep
  // memory low with 12+ MP photos.
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      const maxSide = 2048;
      final longest = math.max(w, h);
      if (longest <= maxSide) return ui.TargetImageSize(width: w);
      return ui.TargetImageSize(width: (w * maxSide / longest).round());
    },
  );
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

class _FrameCropViewState extends State<FrameCropView> {
  ui.Image? _image;
  bool _decodeFailed = false;

  /// Detector outlines, normalized in the original (unturned) image.
  List<ZFrameCandidate> _candidates = const [];
  bool _detecting = false;

  // Enhancer: original and fixed versions are both kept for instant switching.
  bool _enhancing = false;

  /// The running one-tap fix, for a Next pressed meanwhile.
  Future<void>? _enhanceRun;
  bool _enhancerRan = false;
  Uint8List? _enhancedBytes;
  ui.Image? _enhancedImage;
  bool _enhanceOn = true;

  /// Quarter turns clockwise of the photo in this step.
  int _turns = 0;

  /// Current outline, normalized in the turned view, TL/TR/BR/BL on screen.
  List<Offset> _corners = ZQuadMath.fullImage;

  /// Chip the outline came from; null = full photo or hand-made.
  int? _base;

  /// [FrameCropView.initialOutline] when valid, in the unturned image.
  late final List<Offset>? _initialOutline =
      _validOutline(widget.initialOutline);

  /// The outline without a chip, in the turned view: the initial outline
  /// when one was given, else the full photo.
  List<Offset> get _fallbackCorners {
    final initial = _initialOutline;
    return initial == null
        ? ZQuadMath.fullImage
        : ZQuadMath.rotateQuad(initial, _turns);
  }

  /// Whether the outline was dragged since choosing [_base].
  bool _edited = false;

  bool _userTouched = false;
  int? _dragCorner;
  bool _applying = false;

  /// Next was pressed while the one-tap fix runs and waits for it: Next
  /// shows busy, everything else (Cancel above all) stays usable, since
  /// nothing ends a fix that hangs.
  bool _waitingForFix = false;

  /// Counts Cancel and Retake. A Next that waits for the fix goes on only
  /// when neither was pressed meanwhile: the host may keep this view up
  /// for a moment after them (a "discard?" dialog, the pop animation).
  int _left = 0;

  void _cancel() {
    _left++;
    widget.onCancel();
  }

  void _retake() {
    _left++;
    widget.onRetake?.call();
  }

  /// Set around a setState that changes nothing the host keeps (the busy
  /// flags): no report for it (see [_reportChange]).
  bool _silent = false;

  void _setBusy(VoidCallback fn) {
    _silent = true;
    try {
      setState(fn);
    } finally {
      _silent = false;
    }
  }

  /// Exact size (details, measured or confirmed), or a rough one given
  /// from outside (a [FrameCropView.knownSize] that is not exact: shown
  /// with "≈", see [_roughSize]); null = estimate from the photo only.
  /// A size from the artwork's details is only used while it matches the
  /// photo's shape: see [_exactSize].
  ZArtworkSize? _size;

  /// The outline [_size] was confirmed or measured for, in the turned view
  /// (it follows Rotate and the drags of that outline); null = not tied to
  /// an outline. On any other outline of the object the size is derived
  /// from this one ("≈"): see [_shownSize].
  List<Offset>? _sizeCorners;

  /// The chip [_sizeCorners] belongs to ([_manualShapeKey]: hand-made or
  /// the full photo): that chip keeps the size however its outline is
  /// dragged or reset.
  int _sizeBase = _manualShapeKey;

  /// A measured size (exact or rough) arrives before the outlines: it is
  /// tied to the pre-selected one (what the camera measured) once they
  /// are known.
  bool _tieMeasuredSize = false;

  /// The size is not to be guessed from the photo's shape
  /// ([ZArtworkSize.unknown] as the known size): without a size given by
  /// the user there is none to show.
  bool get _noShapeEstimate => widget.knownSize?.isUnknown == true;

  /// The "≈" size for a shape seen in the photo, unless it is not to be
  /// guessed ([_noShapeEstimate]).
  ZArtworkSize? _shapeEstimate(double? aspectHW) =>
      aspectHW == null || _noShapeEstimate
          ? null
          : ZCommonSizes.estimate(aspectHW);

  /// Photo hint (at most one) and whether the user closed it.
  ZPhotoIssue? _issue;
  bool _photoChecked = false;
  bool _hintClosed = false;

  /// Shapes picked with "Wrong?" per chip ([_manualShapeKey]: hand-made).
  Map<int, ZFrameShape> _shapeOverrides = {};

  /// Focal length in display-image pixels from EXIF (null: unknown).
  double? _focalPx;
  bool _focalRead = false;

  ZImageEditorTheme get _theme => widget.theme;

  ui.Image? get _displayImage =>
      _enhanceOn && _enhancedImage != null ? _enhancedImage : _image;

  /// Default outline (what Reset returns to): the pre-selected candidate,
  /// else the first, else the full photo.
  int? get _defaultBase {
    if (_candidates.isEmpty) return null;
    final i = _candidates.indexWhere((c) => c.preselected);
    return i < 0 ? 0 : i;
  }

  List<Offset> _candidateCorners(int i) =>
      ZQuadMath.rotateQuad(_candidates[i].corners, _turns);

  /// Shape of the current outline: the user's pick, else the chip's.
  ZFrameShape get _shape {
    final o = _shapeOverrides[_base ?? _manualShapeKey];
    if (o != null) return o;
    final b = _base;
    return b == null || b >= _candidates.length
        ? ZFrameShape.rectangle
        : _candidates[b].shape;
  }

  bool get _isEllipse => _shape != ZFrameShape.rectangle;

  /// The shape label shows when a round / oval outline was found (or the
  /// user changed a shape).
  bool get _showShapeLabel =>
      _shapeOverrides.isNotEmpty ||
      _candidates.any((c) => c.shape != ZFrameShape.rectangle);

  /// Whether the shape menu is up: a second tap while it opens is ignored
  /// instead of stacking a second menu.
  bool _shapeMenuOpen = false;

  Future<void> _openShapeMenu() async {
    if (_shapeMenuOpen) return;
    _shapeMenuOpen = true;
    ZFrameShape? picked;
    try {
      picked = await showZFrameShapeMenu(
        context,
        theme: _theme,
        labels: widget.labels,
        current: _shape,
      );
    } finally {
      _shapeMenuOpen = false;
    }
    if (!mounted || picked == null) return;
    setState(() {
      _userTouched = true;
      _shapeOverrides = {
        ..._shapeOverrides,
        _base ?? _manualShapeKey: picked!,
      };
    });
  }

  bool get _isFullPhoto =>
      _base == null && !_edited && ZQuadMath.isFullImage(_corners);

  bool get _canReset =>
      _turns != 0 ||
      _shapeOverrides.isNotEmpty ||
      _edited ||
      _base != _defaultBase ||
      (_defaultBase == null &&
          (_initialOutline == null
              ? !ZQuadMath.isFullImage(_corners)
              : !ZQuadMath.isSame(_corners, _fallbackCorners)));

  @override
  void initState() {
    super.initState();
    final previous = widget.previous;
    if (previous != null) {
      _turns = previous.quarterTurns;
      _corners = List.of(previous.corners);
      _base = previous.baseCandidate;
      _edited = previous.edited;
      // A state from before detection finished in which the user changed
      // nothing is a fresh start: the detector's outline applies.
      _userTouched = previous.detectionDone ||
          previous.edited ||
          previous.quarterTurns != 0 ||
          previous.baseCandidate != null ||
          previous.shapeOverrides.isNotEmpty;
      _enhanceOn = previous.enhanceOn;
      if (previous.anchorSize != null && previous.anchorCorners != null) {
        _size = previous.anchorSize;
        _sizeCorners = List.of(previous.anchorCorners!);
        _sizeBase = previous.anchorCandidate ?? _manualShapeKey;
      } else {
        _size = previous.size;
      }
      _issue = previous.photoIssue;
      _photoChecked = previous.photoChecked;
      _hintClosed = previous.hintClosed;
      _shapeOverrides = Map.of(previous.shapeOverrides);
    } else if (_initialOutline != null) {
      _corners = List.of(_initialOutline!);
    }
    final known = widget.knownSize;
    if (_size == null && known != null && !known.isUnknown) {
      _size = known;
      // A size of this very photo (measured, or estimated from outside)
      // belongs to one outline; one from the details finds its own.
      _tieMeasuredSize = known.source == ZSizeSource.measured || !known.isExact;
    }
    _decode();
    if (previous != null && previous.detectionDone) {
      _setCandidates(previous.candidates);
      if (!_photoChecked) _checkPhoto();
    } else if (widget.detector != null) {
      _detect();
    } else {
      _checkPhoto();
    }
    if (previous != null && previous.enhancerRan) {
      _enhancerRan = true;
      if (previous.enhancedBytes != null) {
        _enhancing = true;
        _enhanceRun = _useEnhanced(previous.enhancedBytes!).whenComplete(() {
          if (mounted) setState(() => _enhancing = false);
        });
      }
    } else if (widget.enhancer != null) {
      _enhance();
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    _enhancedImage?.dispose();
    super.dispose();
  }

  Future<void> _decode() async {
    try {
      final image = await _decodeForDisplay(widget.imageBytes);
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() => _image = image);
    } catch (_) {
      if (mounted) setState(() => _decodeFailed = true);
    }
  }

  /// Real height / width of the current outline: the exact size when known,
  /// else a perspective estimate (focal length from EXIF, or solved), else
  /// the average side lengths.
  double? get _aspectHW => _exactSize?.aspectHW ?? _estimatedAspectHW;

  /// Whether the current outline is the one [_size] was confirmed or
  /// measured for: its chip (however dragged), or, for a hand-made outline
  /// and the full photo, the very same corners.
  bool get _onTiedOutline {
    final tied = _sizeCorners;
    if (tied == null || (_base ?? _manualShapeKey) != _sizeBase) return false;
    return _base != null || ZQuadMath.isSame(_corners, tied);
  }

  /// After the outline changed: the tied chip's outline is wherever that
  /// chip's outline now is.
  void _keepTie() {
    if (_sizeCorners != null && _base != null && _base == _sizeBase) {
      _sizeCorners = List.of(_corners);
    }
  }

  /// Whether a size from the artwork's details has the shape [aspectHW]:
  /// within [kKnownSizeAspectTolerance] (a swapped height and width is a
  /// mismatch).
  bool _detailsFit(ZArtworkSize s, double? aspectHW) {
    if (aspectHW == null) return false;
    final ratio = s.aspectHW / aspectHW;
    final diff = ratio >= 1 ? ratio - 1 : 1 / ratio - 1;
    return diff <= kKnownSizeAspectTolerance;
  }

  /// The one outline whose size is known, and that size: every other
  /// outline nested with it is measured against it, so whatever the size's
  /// source an inner outline is never larger than the one around it.
  ///
  /// - Confirmed in the sheet, measured, or estimated from outside (a
  ///   rough known size): the outline it was given for.
  /// - From the artwork's details (a hint, not a measurement of this
  ///   photo): the outermost outline whose shape it has, the detector's
  ///   first, then the current one; none when no shape fits (the step then
  ///   shows estimates only, "≈ … · Check").
  /// - A size that was never tied to an outline (given by the app when no
  ///   outline was found): the current outline, whichever it is.
  ({List<Offset> corners, ZArtworkSize size})? get _reference {
    final s = _size;
    if (s == null) return null;
    if (s.source != ZSizeSource.details) {
      final tied = _sizeCorners;
      final corners = tied == null || _onTiedOutline ? _corners : tied;
      // A rough size from outside is not checked like a details size, but
      // it must at least lie the same way as its outline (an earlier
      // result fed back in after the photo was turned does not).
      if (!s.isExact) {
        final aspect = _aspectOfOutline(corners);
        if (aspect != null && _liesTheOtherWay(s.aspectHW, aspect)) {
          return null;
        }
      }
      return (corners: corners, size: s);
    }
    final byArea = [for (var i = 0; i < _candidates.length; i++) i]..sort(
        (a, b) => ZQuadMath.area(_candidates[b].corners)
            .compareTo(ZQuadMath.area(_candidates[a].corners)));
    for (final i in byArea) {
      if (i == _base) {
        if (_detailsFit(s, _estimatedAspectHW)) {
          return (corners: _corners, size: s);
        }
      } else if (_detailsFit(s, _candidateAspectHW(i))) {
        return (corners: _candidateCorners(i), size: s);
      }
    }
    return _base == null && _detailsFit(s, _estimatedAspectHW)
        ? (corners: _corners, size: s)
        : null;
  }

  /// The known size when the current outline is the one it belongs to
  /// ([_reference]).
  ZArtworkSize? get _ownSize {
    final r = _reference;
    return r != null && ZQuadMath.isSame(_corners, r.corners) ? r.size : null;
  }

  /// The exact size of the current outline: the known size when this is
  /// the outline it belongs to ([_reference]); null = estimate only.
  ZArtworkSize? get _exactSize {
    final s = _ownSize;
    return s != null && s.isExact ? s : null;
  }

  /// The rough size given from outside for the current outline (a
  /// [FrameCropView.knownSize] that is not exact): an estimate, but one
  /// with a scale, so it comes before the guess from the photo's shape.
  /// Never for the full photo, which is not an outline of the object; one
  /// that lies the other way than its outline is no reference at all
  /// ([_reference]).
  ZArtworkSize? get _roughSize {
    final s = _ownSize;
    return s != null && !s.isExact && !ZQuadMath.isFullImage(_corners)
        ? s
        : null;
  }

  /// The photo's height / width estimate for [corners] when it is the
  /// current outline or one of the detector's; null otherwise.
  double? _aspectOfOutline(List<Offset> corners) {
    if (ZQuadMath.isSame(corners, _corners)) return _estimatedAspectHW;
    for (var i = 0; i < _candidates.length; i++) {
      if (ZQuadMath.isSame(corners, _candidateCorners(i))) {
        return _candidateAspectHW(i);
      }
    }
    return null;
  }

  /// Whether one of the two height / width ratios is clearly upright and
  /// the other clearly lying (a loose check: near-square counts as both).
  static bool _liesTheOtherWay(double a, double b) {
    const clear = 1.1;
    return (a > clear && b < 1 / clear) || (a < 1 / clear && b > clear);
  }

  /// Real height / width of the current outline estimated from the photo
  /// alone (ignores any size): the size sheet's "Estimated shape".
  double? get _estimatedAspectHW =>
      _outlineAspectHW(_currentAspect, _corners, _shape);

  /// Real height / width of [corners] (turned view) from the photo: a
  /// perspective estimate (focal length from EXIF, or solved), else the
  /// average side lengths.
  double? _outlineAspectHW(
    _AspectMemo memo,
    List<Offset> corners,
    ZFrameShape shape,
  ) {
    // A round frame is a circle, however the photo was taken.
    if (shape == ZFrameShape.round) return 1;
    final image = _image;
    if (image == null) return null;
    // Asked several times per build (size label, lines, Next): solve once
    // per outline, not on every rebuild (keyboard and route animations
    // rebuild the step every frame).
    if (identical(image, memo.image) &&
        _turns == memo.turns &&
        listEquals(corners, memo.corners)) {
      return memo.value;
    }
    final v = _solveAspectHW(image, corners);
    memo
      ..image = image
      ..turns = _turns
      ..corners = List.of(corners)
      ..value = v;
    return v;
  }

  final _currentAspect = _AspectMemo();
  final _candidateAspects = <int, _AspectMemo>{};

  /// Real height / width of the detector's outline [i] (as detected).
  double? _candidateAspectHW(int i) => _outlineAspectHW(
        _candidateAspects.putIfAbsent(i, _AspectMemo.new),
        _candidateCorners(i),
        _shapeOverrides[i] ?? _candidates[i].shape,
      );

  double? _solveAspectHW(ui.Image image, List<Offset> corners) {
    final imgSize = Size(image.width.toDouble(), image.height.toDouble());
    if (!_focalRead) {
      _focalRead = true;
      _focalPx = ZRectAspect.focalPxFromExif(widget.imageBytes, imgSize);
    }
    final px = [
      for (final c in corners)
        () {
          final o = ZQuadMath.unrotatePoint(c, _turns);
          return Offset(o.dx * imgSize.width, o.dy * imgSize.height);
        }(),
    ];
    final wh = ZRectAspect.widthOverHeight(px, imgSize, focalPx: _focalPx) ??
        ZRectAspect.sideAverage(px);
    // Quarter turns swap what the screen shows as width and height.
    return wh <= 0 ? null : 1 / wh;
  }

  /// The detector's outermost outline (largest area), or null.
  int? get _outerCandidate {
    int? outer;
    var area = 0.0;
    for (var i = 0; i < _candidates.length; i++) {
      final a = ZQuadMath.area(_candidates[i].corners);
      if (a > area) {
        area = a;
        outer = i;
      }
    }
    return outer;
  }

  /// Whether the current outline lies inside the detector's outermost
  /// one (and is not that outline): it is then a level without the frame.
  bool get _insideOuter {
    final outer = _outerCandidate;
    return outer != null &&
        _base != outer &&
        !_isFullPhoto &&
        ZQuadMath.isInside(_corners, _candidateCorners(outer),
            tolerance: _nestTolerance);
  }

  /// The size to show: exact, or an estimate ("≈").
  ///
  /// A photo has no scale, so only one outline of an object gets a size of
  /// its own: the one a size is known for ([_reference]), else the
  /// detector's outermost outline, from the common sizes. Every outline
  /// nested with it (frame, mat window, artwork) is measured against it on
  /// the straightened plane. So an inner level is never larger than the
  /// level around it.
  ZArtworkSize? get _shownSize {
    final exact = _exactSize;
    if (exact != null) return exact;
    final rough = _roughSize;
    if (rough != null) return rough;

    // The full photo is not a level of the object: no reference.
    var ref = _reference;
    if (ref != null && ZQuadMath.isFullImage(ref.corners)) ref = null;
    if (ref != null) {
      final derived = _derivedSize(
          _corners, _shape, ref.corners, ref.size.heightCm, ref.size.widthCm);
      if (derived != null) return derived;
    }

    if (_insideOuter) {
      final outer = _outerCandidate!;
      final corners = _candidateCorners(outer);
      final whole = _outerSize(outer, corners, ref);
      if (whole != null) {
        final derived = _derivedSize(
            _corners, _shape, corners, whole.heightCm, whole.widthCm);
        if (derived != null) return derived;
      }
    }

    return _shapeEstimate(_estimatedAspectHW);
  }

  /// The size of the detector's outermost outline: the known size when it
  /// is the reference, else measured against the reference, else from the
  /// common sizes.
  ZArtworkSize? _outerSize(
    int outer,
    List<Offset> corners,
    ({List<Offset> corners, ZArtworkSize size})? ref,
  ) {
    if (ref != null) {
      if (ZQuadMath.isSame(corners, ref.corners)) return ref.size;
      final derived = _derivedSize(
        corners,
        _shapeOverrides[outer] ?? _candidates[outer].shape,
        ref.corners,
        ref.size.heightCm,
        ref.size.widthCm,
      );
      if (derived != null) return derived;
    }
    return _shapeEstimate(_candidateAspectHW(outer));
  }

  /// How far (normalized) an outline may poke out of the one around it and
  /// still count as nested.
  static const double _nestTolerance = 0.01;

  /// The size of [quad] (turned view) from [reference], an outline of
  /// [heightCm] × [widthCm] that it lies inside or around; whole
  /// centimetres. Null when the two are not nested (or for the full
  /// photo, which is not a level of the object).
  ZArtworkSize? _derivedSize(
    List<Offset> quad,
    ZFrameShape shape,
    List<Offset> reference,
    double heightCm,
    double widthCm,
  ) {
    if (ZQuadMath.isFullImage(quad)) return null;
    final inner =
        ZQuadMath.isInside(quad, reference, tolerance: _nestTolerance);
    if (!inner &&
        !ZQuadMath.isInside(reference, quad, tolerance: _nestTolerance)) {
      return null;
    }
    final size = ZRectAspect.sizeOnPlane(
      reference: reference,
      referenceHeight: heightCm,
      referenceWidth: widthCm,
      quad: quad,
    );
    if (size == null) return null;
    double h, w;
    // Rounding (and the tolerance) must not turn the order around.
    if (shape == ZFrameShape.round) {
      // A round outline is a circle: one diameter, also when capped.
      var d = math.max(1.0, ((size.height + size.width) / 2).roundToDouble());
      d = inner
          ? math.min(d, math.min(heightCm, widthCm))
          : math.max(d, math.max(heightCm, widthCm));
      h = w = d;
    } else {
      h = math.max(1.0, size.height.roundToDouble());
      w = math.max(1.0, size.width.roundToDouble());
      h = inner ? math.min(h, heightCm) : math.max(h, heightCm);
      w = inner ? math.min(w, widthCm) : math.max(w, widthCm);
    }
    return ZArtworkSize(
      heightCm: h,
      widthCm: w,
      source: ZSizeSource.estimated,
    );
  }

  String get _sizeButtonLabel {
    final s = _shownSize;
    final l = widget.labels;
    if (s == null) return l.sizeUnknownLabel;
    if (s.isExact) return '${s.hwText} cm';
    return '≈ ${s.hwText} cm${l.sizeCheckSuffix}';
  }

  /// For where the label is short of room: the estimate without "· Check",
  /// or the short unknown-size label.
  String? get _sizeShortLabel {
    final s = _shownSize;
    if (s == null) return widget.labels.sizeUnknownShortLabel;
    return s.isExact ? null : '≈ ${s.hwText} cm';
  }

  Future<void> _openSizeSheet() async {
    final result = await showZArtworkSizeSheet(
      context,
      theme: _theme,
      labels: widget.sizeLabels,
      estimatedAspectHW: _estimatedAspectHW,
      initial: _shownSize,
      prefillFromShape: !_noShapeEstimate,
      includesFrame: !_insideOuter,
    );
    if (!mounted || result == null) return;
    setState(() {
      _size = result;
      _sizeCorners = List.of(_corners);
      _sizeBase = _base ?? _manualShapeKey;
    });
  }

  Future<void> _detect() async {
    setState(() => _detecting = true);
    List<ZFrameCandidate> found;
    try {
      found = await widget.detector!.detect(widget.imageBytes);
    } catch (_) {
      found = const [];
    }
    if (!mounted) return;
    setState(() {
      _detecting = false;
      _setCandidates(found);
    });
    _checkPhoto();
  }

  /// Runs the photo checker (after detection, with its outlines). Never
  /// blocks: Next stays available and failures show nothing.
  Future<void> _checkPhoto() async {
    final checker = widget.photoChecker;
    if (checker == null || _photoChecked) return;
    _photoChecked = true;
    ZPhotoIssue? issue;
    try {
      issue = await checker.check(widget.imageBytes, _candidates);
    } catch (_) {
      issue = null;
    }
    if (!mounted) return;
    setState(() => _issue = issue);
  }

  void _closeHint() => setState(() => _hintClosed = true);

  Future<void> _enhance() {
    final run = _runEnhance();
    _enhanceRun = run;
    return run;
  }

  Future<void> _runEnhance() async {
    setState(() => _enhancing = true);
    Uint8List? fixed;
    try {
      fixed = await widget.enhancer!.apply(widget.imageBytes);
    } catch (_) {
      fixed = null;
    }
    if (!mounted) return;
    // Stay busy until the fixed image is decoded and usable, so Next can't
    // run in between and drop the enhancement.
    if (fixed != null) await _useEnhanced(fixed);
    if (!mounted) return;
    setState(() {
      _enhancing = false;
      _enhancerRan = true;
    });
  }

  Future<void> _useEnhanced(Uint8List bytes) async {
    try {
      final image = await _decodeForDisplay(bytes);
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _enhancedBytes = bytes;
        _enhancedImage = image;
      });
    } catch (_) {
      // Undecodable output: behave as "nothing to fix".
    }
  }

  void _setCandidates(List<ZFrameCandidate> found) {
    final valid = <ZFrameCandidate>[];
    for (final c in found) {
      final clamped = [for (final p in c.corners) ZQuadMath.clampUnit(p)];
      if (!ZQuadMath.isConvex(clamped, clockwiseOnly: true)) continue;
      valid.add(ZFrameCandidate(
        corners: clamped,
        label: c.label,
        score: c.score,
        preselected: c.preselected,
        shape: c.shape,
        level: c.level,
        matAround: c.matAround,
      ));
      if (valid.length == kMaxFrameCandidates) break;
    }
    _candidates = valid;
    if (!_userTouched) {
      _base = _defaultBase;
      _edited = false;
      _corners = _base == null ? _fallbackCorners : _candidateCorners(_base!);
    }
    if (_tieMeasuredSize && _defaultBase != null) {
      _tieMeasuredSize = false;
      _sizeCorners = _candidateCorners(_defaultBase!);
      _sizeBase = _defaultBase!;
    }
  }

  void _selectCandidate(int? index) {
    setState(() {
      _userTouched = true;
      _base = index;
      _edited = false;
      _corners = index == null ? ZQuadMath.fullImage : _candidateCorners(index);
      _keepTie();
    });
  }

  /// Tap on the photo: next chip, then the full photo, then around again.
  void _cycle() {
    if (_candidates.isEmpty) return;
    final order = <int?>[for (var i = 0; i < _candidates.length; i++) i, null];
    final at = _isFullPhoto ? order.length - 1 : order.indexOf(_base);
    _selectCandidate(order[(at + 1) % order.length]);
  }

  void _rotate() {
    setState(() {
      _userTouched = true;
      _turns = (_turns + 1) % 4;
      _corners = ZQuadMath.rotateQuad(_corners, 1);
      final tied = _sizeCorners;
      if (tied != null) _sizeCorners = ZQuadMath.rotateQuad(tied, 1);
    });
  }

  void _reset() {
    setState(() {
      _userTouched = true;
      final tied = _sizeCorners;
      if (tied != null) {
        _sizeCorners = ZQuadMath.rotateQuad(tied, (4 - _turns) % 4);
      }
      _turns = 0;
      _shapeOverrides = {};
      _base = _defaultBase;
      _edited = false;
      _corners = _base == null ? _fallbackCorners : _candidateCorners(_base!);
      _keepTie();
    });
  }

  void _moveCorner(int index, Offset delta, Rect fitted) {
    if (_applying) return;
    final moved = List.of(_corners);
    final d = Offset(delta.dx / fitted.width, delta.dy / fitted.height);
    // A round outline's handles sit on its sides (top, right, bottom,
    // left): dragging one moves that side.
    for (final i in _isEllipse ? [index, (index + 1) % 4] : [index]) {
      moved[i] = ZQuadMath.clampUnit(moved[i] + d);
    }
    // Keep a sane, non-mirrored outline of a minimum size.
    if (!ZQuadMath.isConvex(moved, clockwiseOnly: true) ||
        ZQuadMath.area(moved) < _minOutlineArea) {
      return;
    }
    // The outline a size was given for keeps it while it is dragged.
    final dragsTied = _onTiedOutline;
    setState(() {
      _userTouched = true;
      _corners = moved;
      _edited = true;
      if (dragsTied) _sizeCorners = List.of(moved);
    });
  }

  /// The step's state now, with [out] as the image to continue with.
  FrameCropResult _snapshot(
    Uint8List? out, {
    required ZArtworkSize? exactSize,
    required ZArtworkSize? shownSize,
    required double? aspectWH,
    required List<Offset> corners,
    required ZFrameShape shape,
  }) =>
      FrameCropResult(
        size: exactSize,
        anchorSize: _sizeCorners == null ? null : _size,
        anchorCorners:
            _sizeCorners == null ? null : List.unmodifiable(_sizeCorners!),
        anchorCandidate: _sizeCorners == null || _sizeBase == _manualShapeKey
            ? null
            : _sizeBase,
        shownSize: shownSize,
        outputAspectWH: out == null ? null : aspectWH,
        outputBytes: out,
        corners: corners,
        quarterTurns: _turns,
        baseCandidate: _base,
        edited: _edited,
        candidates: _candidates,
        detectionDone: !_detecting,
        enhanceOn: _enhanceOn,
        enhancedBytes: _enhancedBytes,
        enhancerRan: _enhancerRan,
        photoIssue: _issue,
        photoChecked: _photoChecked,
        hintClosed: _hintClosed,
        shape: shape,
        shapeOverrides: Map.unmodifiable(_shapeOverrides),
      );

  /// Tells the host how the step stands (see [FrameCropView.onChanged]).
  /// Not while a corner is dragged (reported when the drag ends), not
  /// before the photo is shown, not for the busy flags ([_setBusy]), and
  /// not while the detector still runs on a step the user has not
  /// touched: such a state holds nothing to come back to, and reopened
  /// with it the step would keep the full photo over the detector's
  /// outline.
  void _reportChange() {
    final onChanged = widget.onChanged;
    if (onChanged == null || _image == null || _dragCorner != null) return;
    if (_silent || (_detecting && !_userTouched)) return;
    onChanged(_snapshot(
      null,
      exactSize: _exactSize,
      shownSize: widget.sizeTools ? _shownSize : null,
      aspectWH: null,
      corners: List.unmodifiable(_corners),
      shape: _shape,
    ));
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _reportChange();
  }

  Future<void> _continue() async {
    if (_applying || _waitingForFix || _detecting || _image == null) return;
    // Next during the one-tap fix: it waits for the fix here (Next shows
    // busy), so the fix is in the result without holding the button back.
    // Cancel and the tools stay usable meanwhile; what is on screen when
    // the fix is done is what goes on.
    final fixing = _enhanceRun;
    if (_enhancing && fixing != null) {
      final left = _left;
      _setBusy(() => _waitingForFix = true);
      try {
        await fixing;
      } finally {
        if (mounted) _setBusy(() => _waitingForFix = false);
      }
      if (!mounted || _image == null || left != _left) return;
      // The host popped the step itself meanwhile (system back, a swipe):
      // it is still mounted during the pop animation, but left.
      if (ModalRoute.of(context)?.isActive == false) return;
    }
    final corners = List<Offset>.unmodifiable(_corners);
    final enhanced = _enhanceOn ? _enhancedBytes : null;
    final shape = _shape;
    final ellipse = shape != ZFrameShape.rectangle;
    final aspectHW =
        widget.sizeTools || _exactSize != null || ellipse ? _aspectHW : null;
    final exactSize = _exactSize;
    final shownSize = widget.sizeTools ? _shownSize : null;
    final aspectWH = aspectHW == null ? null : 1 / aspectHW;
    final fill = widget.outsideFill?.toARGB32();
    FrameCropResult result(Uint8List? out) => _snapshot(
          out,
          exactSize: exactSize,
          shownSize: shownSize,
          aspectWH: aspectWH,
          corners: corners,
          shape: shape,
        );

    if (!ellipse && _turns == 0 && ZQuadMath.isFullImage(corners)) {
      widget.onContinue(result(enhanced));
      return;
    }
    _setBusy(() => _applying = true);
    try {
      // Output order follows the screen; map the corners back into the
      // unturned image so the warp also applies the turn.
      final source = [
        for (final c in corners) ZQuadMath.unrotatePoint(c, _turns),
      ];
      final warper = widget.warper;
      final warp = widget.warp ??
          (Uint8List b, List<Offset> c) async {
            if (warper != null) {
              try {
                final out = await warper(ZFrameWarpRequest(
                  bytes: b,
                  corners: c,
                  aspectWH: aspectWH,
                  ellipse: ellipse,
                  outsideFill: fill,
                ));
                if (out != null) return out;
              } catch (_) {
                // The built-in warp below takes it.
              }
            }
            return ZPerspectiveWarp.warpBytes(b, c,
                aspectWH: aspectWH, ellipse: ellipse, outsideFill: fill);
          };
      final bytes = await warp(enhanced ?? widget.imageBytes, source);
      if (!mounted) return;
      widget.onContinue(result(bytes));
    } catch (_) {
      if (!mounted) return;
      final labels = widget.labels;
      await showCupertinoDialog<void>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: Text(labels.processErrorTitle),
          content: Text(labels.processErrorMessage),
          actions: [
            CupertinoDialogAction(
              child: Text(labels.processErrorOk),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      );
    } finally {
      // No report: the last one on Next is the one with the image.
      if (mounted) _setBusy(() => _applying = false);
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final labels = widget.labels;
    return Material(
      color: _theme.backgroundColor,
      child: Column(
        children: [
          FrameStepHeader(
            theme: _theme,
            title: labels.title,
            cancelLabel: widget.cancelLabel,
            continueLabel: labels.continueLabel,
            busy: _applying || _waitingForFix || _detecting,
            onCancel: _applying ? null : _cancel,
            onContinue:
                _applying || _waitingForFix || _detecting || _image == null
                    ? null
                    : _continue,
          ),
          if (_issue != null && !_hintClosed)
            // Capped so the photo keeps its room on small phones with large
            // text: the hint's text scrolls, its buttons stay in view.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(
                  132.0,
                  MediaQuery.sizeOf(context).height * 0.3,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: ZPhotoHintBanner(
                  theme: _theme,
                  labels: widget.hintLabels,
                  issue: _issue!,
                  onRetake:
                      widget.onRetake == null || _applying ? null : _retake,
                  onUseAnyway: _closeHint,
                  onDismiss: _closeHint,
                ),
              ),
            ),
          Expanded(child: _buildCanvas()),
          Container(
            key: const Key('z_frame_panel'),
            // The separator is the panel's top edge, with clear space on
            // both sides: the size label ends well above it (see
            // [FramePhotoLabelLayout]) and the chips start well below.
            decoration: BoxDecoration(
              color: _theme.panelColor,
              border: Border(top: BorderSide(color: _theme.dividerColor)),
            ),
            // No gap of its own at the bottom: the last row is Reset's
            // tap area (44 px, its text in the middle).
            padding: EdgeInsets.only(
              top: FrameCropView.chipsTopGap,
              bottom: MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The pill and the chips are separate rows of a column with
                // a fixed gap, each in a box of its own height: they cannot
                // overlap, whatever the text scale.
                if (_showShapeLabel && !_detecting) ...[
                  ZFrameShapeLabel(
                    theme: _theme,
                    labels: labels,
                    shape: _shape,
                    onWrong: _applying ? null : _openShapeMenu,
                  ),
                  const SizedBox(height: 8),
                ],
                SizedBox(
                  height: math.max(_theme.chipTapHeight, _theme.chipHeight),
                  child: _buildChips(labels),
                ),
                const SizedBox(height: 12),
                // Size and reflections sit on the photo (see _buildCanvas);
                // one-line labels, so the row is a line lower.
                FrameToolRow(
                  theme: _theme,
                  // The separator sits above the chips instead.
                  divider: false,
                  height: FrameToolRow.heightFor(_theme, labelLines: 1),
                  children: [
                    if (widget.onRetake != null)
                      ZToolButton(
                        key: const Key('z_frame_retake'),
                        theme: _theme,
                        icon: ZLineIconKind.camera,
                        label: labels.retakeLabel,
                        labelLines: 1,
                        onTap: _applying ? null : _retake,
                      ),
                    ZToolButton(
                      key: const Key('z_frame_rotate'),
                      theme: _theme,
                      icon: ZLineIconKind.rotate,
                      label: labels.rotateLabel,
                      labelLines: 1,
                      onTap: _applying || _image == null ? null : _rotate,
                    ),
                    ZToolButton(
                      key: const Key('z_frame_full'),
                      theme: _theme,
                      icon: ZLineIconKind.fullPhoto,
                      label: labels.fullPhotoLabel,
                      labelLines: 1,
                      active: _isFullPhoto,
                      activeColor: _theme.accentColor,
                      onTap: _applying ? null : () => _selectCandidate(null),
                    ),
                  ],
                ),
                // Reset only exists once there is something to reset. Its
                // room is always there, so the chips, the tools and the
                // photo stay put when it comes and goes.
                SizedBox(
                  height: FrameResetButton.height,
                  child: _canReset && !_applying
                      ? FrameResetButton(
                          key: const Key('z_frame_reset'),
                          theme: _theme,
                          label: widget.resetLabel,
                          onTap: _reset,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChips(ZFrameCropLabels labels) {
    if (_detecting) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CupertinoActivityIndicator(color: _theme.mutedTextColor),
          const SizedBox(width: 10),
          Flexible(
            child: Text(labels.detectingLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _theme.text(color: _theme.mutedTextColor)),
          ),
        ],
      );
    }
    if (_candidates.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            labels.manualHint,
            textAlign: TextAlign.center,
            style: _theme.text(color: _theme.mutedTextColor, fontSize: 13),
          ),
        ),
      );
    }
    return Center(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < _candidates.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ZChip(
                  key: Key('z_frame_chip_$i'),
                  theme: _theme,
                  label: _base == i && _edited
                      ? '${_candidates[i].label}${labels.editedSuffix}'
                      : _candidates[i].label,
                  selected: _base == i,
                  onTap: _applying ? null : () => _selectCandidate(i),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCanvas() {
    final image = _displayImage;
    if (image == null) {
      return Center(
        child: _decodeFailed
            ? Text('Could not open the image',
                style: _theme.text(color: _theme.mutedTextColor))
            : CupertinoActivityIndicator(color: _theme.textColor),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final pad = _theme.canvasPadding;
        // Corner handles stay out of the system back-swipe areas at the
        // screen's left and right edges (and at least 24 px in).
        final insets = MediaQuery.systemGestureInsetsOf(context);
        final gesture = math.max(insets.left, insets.right);
        final padX = math.max(pad, math.max(24.0, gesture + 12));
        final area = Size(
          math.max(1, constraints.maxWidth - padX * 2),
          math.max(1, constraints.maxHeight - pad * 2),
        );
        final odd = _turns.isOdd;
        final imgSize = Size(
          (odd ? image.height : image.width).toDouble(),
          (odd ? image.width : image.height).toDouble(),
        );
        final fittedSize =
            applyBoxFit(BoxFit.contain, imgSize, area).destination;
        final fitted = Rect.fromLTWH(
          (constraints.maxWidth - fittedSize.width) / 2,
          (constraints.maxHeight - fittedSize.height) / 2,
          fittedSize.width,
          fittedSize.height,
        );
        final pts = [
          for (final c in _corners)
            Offset(
              fitted.left + c.dx * fitted.width,
              fitted.top + c.dy * fitted.height,
            ),
        ];
        final hit = _theme.handleHitSize;
        Offset toScreen(Offset c) => Offset(
              fitted.left + c.dx * fitted.width,
              fitted.top + c.dy * fitted.height,
            );
        final alternatives = <List<Offset>>[];
        final alternativeEllipses = <bool>[];
        for (var i = 0; i < _candidates.length; i++) {
          if (i == _base && !_edited) continue;
          alternatives.add([for (final c in _candidateCorners(i)) toScreen(c)]);
          final shape = _shapeOverrides[i] ?? _candidates[i].shape;
          alternativeEllipses.add(shape != ZFrameShape.rectangle);
        }
        final ellipse = _isEllipse;
        final handles = ellipse ? ZQuadMath.ellipseTouchPoints(pts) : pts;
        final outlineBounds = ellipse
            ? _boundsOf(ZQuadMath.inscribedEllipse(pts, segments: 48))
            : _boundsOf(pts);

        // Size and reflections on the photo. Hidden while the outline is
        // searched for or dragged; kept off the handles (which also sit
        // above them, so a handle always wins a touch).
        final enhancer = widget.enhancer;
        final canvas = Size(constraints.maxWidth, constraints.maxHeight);
        final labelsShown = !_detecting &&
            _dragCorner == null &&
            // Room for one at the top and one at the bottom.
            canvas.height >= FramePhotoLabelLayout.reserved * 2;
        final showSize = widget.sizeTools && labelsShown;
        final showEnhance = enhancer != null &&
            (_enhancing || _enhancedBytes != null) &&
            labelsShown;
        final handleAreas = [
          for (final h in handles)
            Rect.fromCenter(center: h, width: hit, height: hit),
        ];
        // No lines while the outline is searched for: the size of the
        // provisional full-photo outline would only be replaced.
        final lines = widget.sizeTools && _theme.showMeasurements && !_detecting
            ? _shownSize
            : null;
        // The width line stays above the size label.
        final lineBounds = Size(
          canvas.width,
          math.max(
              0,
              canvas.height -
                  (widget.sizeTools
                      ? FramePhotoLabelLayout.reservedFor(canvas.height)
                      : 0)),
        );
        final enhanceLabel = enhancer == null
            ? ''
            : _enhanceOn
                ? enhancer.label
                : enhancer.offLabel;

        return Stack(
          key: const Key('z_frame_canvas'),
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: GestureDetector(
                key: const Key('z_frame_photo'),
                behavior: HitTestBehavior.opaque,
                onTap: _applying ? null : _cycle,
                child: CustomPaint(
                  painter: FrameQuadPainter(
                    image: image,
                    quarterTurns: _turns,
                    fitted: fitted,
                    quad: pts,
                    ellipse: ellipse,
                    alternatives: alternatives,
                    alternativeEllipses: alternativeEllipses,
                    dragging: _dragCorner != null,
                    theme: _theme,
                  ),
                ),
              ),
            ),
            // Always in the stack (empty when hidden): the handles after it
            // keep their place, also when the labels go mid-drag.
            Positioned.fill(
              child: Stack(
                children: [
                  if (showEnhance)
                    CustomSingleChildLayout(
                      delegate: FramePhotoLabelLayout(
                        top: true,
                        wanted:
                            ZPhotoPill.sizeFor(context, _theme, enhanceLabel),
                        avoid: [
                          ...handleAreas,
                          if (lines != null)
                            FrameMeasurementLines.heightLineArea(
                                outlineBounds, lineBounds),
                        ],
                      ),
                      child: ZPhotoPill(
                        key: const Key('z_frame_enhance'),
                        theme: _theme,
                        icon: _enhanceOn
                            ? ZLineIconKind.reflectionsOff
                            : ZLineIconKind.reflections,
                        label: enhanceLabel,
                        filled: _enhanceOn && !_enhancing,
                        busy: _enhancing,
                        toggled: _enhanceOn,
                        onTap: _enhancing || _applying
                            ? null
                            : () => setState(() => _enhanceOn = !_enhanceOn),
                      ),
                    ),
                  if (showSize)
                    CustomSingleChildLayout(
                      delegate: FramePhotoLabelLayout(
                        top: false,
                        wanted: ZPhotoPill.sizeFor(
                            context, _theme, _sizeButtonLabel),
                        avoid: handleAreas,
                      ),
                      child: ZPhotoPill(
                        key: const Key('z_frame_size'),
                        theme: _theme,
                        icon: _exactSize != null
                            ? ZLineIconKind.sizeConfirmed
                            : ZLineIconKind.edit,
                        label: _sizeButtonLabel,
                        shortLabel: _sizeShortLabel,
                        active: _exactSize != null,
                        toggled: _exactSize != null,
                        onTap:
                            _applying || _image == null ? null : _openSizeSheet,
                      ),
                    ),
                ],
              ),
            ),
            for (var i = 0; i < 4; i++)
              Positioned(
                left: handles[i].dx - hit / 2,
                top: handles[i].dy - hit / 2,
                width: hit,
                height: hit,
                child: FrameCornerHandle(
                  key: Key('z_frame_handle_$i'),
                  theme: _theme,
                  active: _dragCorner == i,
                  onStart: () {
                    if (!_applying) setState(() => _dragCorner = i);
                  },
                  onMove: (delta) => _moveCorner(i, delta, fitted),
                  onEnd: () => setState(() => _dragCorner = null),
                ),
              ),
            if (lines != null)
              Positioned.fill(
                child: FrameMeasurementLines(
                  theme: _theme,
                  outline: outlineBounds,
                  bounds: lineBounds,
                  heightLabel:
                      '${lines.isExact ? '' : '≈ '}${formatCm(lines.heightCm)} cm',
                  widthLabel:
                      '${lines.isExact ? '' : '≈ '}${formatCm(lines.widthCm)} cm',
                ),
              ),
            if (widget.enableMagnifyingGlass && _dragCorner != null)
              _buildLoupe(image, fitted, pts, handles[_dragCorner!], ellipse,
                  constraints),
          ],
        );
      },
    );
  }

  Widget _buildLoupe(
    ui.Image image,
    Rect fitted,
    List<Offset> pts,
    Offset focus,
    bool ellipse,
    BoxConstraints constraints,
  ) {
    final diameter = _theme.loupeDiameter;
    // Above the finger; below it when there is no room at the top.
    var top = focus.dy - diameter - 48;
    if (top < 0) top = focus.dy + 48;
    final maxLeft = math.max(0.0, constraints.maxWidth - diameter);
    final left = (focus.dx - diameter / 2).clamp(0.0, maxLeft).toDouble();
    return Positioned(
      left: left,
      top: top,
      width: diameter,
      height: diameter,
      child: IgnorePointer(
        child: CustomPaint(
          key: const Key('z_frame_loupe'),
          painter: FrameLoupePainter(
            image: image,
            quarterTurns: _turns,
            fitted: fitted,
            quad: pts,
            ellipse: ellipse,
            focus: focus,
            theme: _theme,
          ),
        ),
      ),
    );
  }
}

// ── Presentational pieces (all styling comes from ZImageEditorTheme) ─────────

/// Header: secondary action left, optional title, primary action right.
class FrameStepHeader extends StatelessWidget {
  final ZImageEditorTheme theme;
  final String title;
  final String cancelLabel;
  final String continueLabel;
  final bool busy;
  final VoidCallback? onCancel;
  final VoidCallback? onContinue;
  final bool cancelIsBack;

  const FrameStepHeader({
    super.key,
    required this.theme,
    required this.title,
    required this.cancelLabel,
    required this.continueLabel,
    required this.busy,
    required this.onCancel,
    required this.onContinue,
    this.cancelIsBack = false,
  });

  @override
  Widget build(BuildContext context) {
    final topPadding = kIsWeb ? 0.0 : MediaQuery.paddingOf(context).top;
    return Container(
      color: theme.panelColor,
      padding: EdgeInsets.fromLTRB(16, topPadding + 6, 16, 6),
      child: SizedBox(
        height: 44,
        // The title stays centred on the screen, between the two buttons:
        // it never runs under them and scales down when they leave too
        // little room (small phones, large text, a long Cancel label).
        child: CustomMultiChildLayout(
          delegate: _HeaderLayout(),
          children: [
            LayoutId(
              id: _HeaderSlot.cancel,
              child: ZSecondaryButton(
                key: const Key('z_frame_cancel'),
                theme: theme,
                label: cancelLabel,
                showBackChevron: cancelIsBack,
                onPressed: onCancel,
              ),
            ),
            LayoutId(
              id: _HeaderSlot.next,
              child: ZPrimaryButton(
                key: const Key('z_frame_continue'),
                theme: theme,
                label: continueLabel,
                busy: busy,
                onPressed: onContinue,
              ),
            ),
            if (theme.showTitle)
              LayoutId(
                id: _HeaderSlot.title,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    title,
                    maxLines: 1,
                    style: TextStyle(
                      color: theme.textColor,
                      fontFamily: theme.titleFontFamily ?? theme.fontFamily,
                      fontSize: theme.titleFontSize,
                      letterSpacing: 0.5,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _HeaderSlot { cancel, title, next }

/// Cancel left, Next right (each at its natural width, vertically centred),
/// the title centred in what is left symmetrically between them.
class _HeaderLayout extends MultiChildLayoutDelegate {
  static const double gap = 8;

  @override
  void performLayout(Size size) {
    // Unbounded width, as in a Row: the buttons take their natural width.
    final natural = BoxConstraints(maxHeight: size.height);
    final cancel = layoutChild(_HeaderSlot.cancel, natural);
    final next = layoutChild(_HeaderSlot.next, natural);
    positionChild(
        _HeaderSlot.cancel, Offset(0, (size.height - cancel.height) / 2));
    positionChild(_HeaderSlot.next,
        Offset(size.width - next.width, (size.height - next.height) / 2));
    if (hasChild(_HeaderSlot.title)) {
      final side = math.max(cancel.width, next.width) + gap;
      final maxWidth = math.max(0.0, size.width - 2 * side);
      final title = layoutChild(
        _HeaderSlot.title,
        BoxConstraints(maxWidth: maxWidth, maxHeight: size.height),
      );
      positionChild(
        _HeaderSlot.title,
        Offset(
            (size.width - title.width) / 2, (size.height - title.height) / 2),
      );
    }
  }

  @override
  bool shouldRelayout(_HeaderLayout oldDelegate) => false;
}

/// Row of [ZToolButton]s with a hairline above it (unless [divider] is
/// off).
class FrameToolRow extends StatelessWidget {
  final ZImageEditorTheme theme;
  final List<Widget> children;

  /// 64 holds buttons with two-line labels.
  final double height;

  /// The hairline above the row.
  final bool divider;

  const FrameToolRow({
    super.key,
    required this.theme,
    required this.children,
    this.height = 64,
    this.divider = true,
  });

  /// Height for buttons whose labels take [labelLines] lines.
  static double heightFor(ZImageEditorTheme theme, {required int labelLines}) =>
      64 -
      ZToolButton.toolLabelHeight(theme, 2) +
      ZToolButton.toolLabelHeight(theme, labelLines);

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: divider
          ? BoxDecoration(
              border: Border(top: BorderSide(color: theme.dividerColor)),
            )
          : null,
      child: Row(
        children: [for (final c in children) Expanded(child: c)],
      ),
    );
  }
}

/// Reset as a small, muted text button (icon and label) under the tool row.
class FrameResetButton extends StatelessWidget {
  final ZImageEditorTheme theme;
  final String label;
  final VoidCallback onTap;

  const FrameResetButton({
    super.key,
    required this.theme,
    required this.label,
    required this.onTap,
  });

  /// Tap height, and the room the frame step keeps for it.
  static const double height = 44;

  @override
  Widget build(BuildContext context) {
    final color = theme.mutedTextColor;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: 88,
            minHeight: height,
            maxWidth: math.max(88, MediaQuery.sizeOf(context).width - 32),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            // A label too large for its room scales down.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ZLineIcon(ZLineIconKind.reset, color: color, size: 16),
                  const SizedBox(width: 6),
                  Text(label,
                      maxLines: 1,
                      style: theme.text(color: color, fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Places a label on the photo: top right ([top]) or bottom centre of the
/// canvas, about 10 px from its edges, and never on one of the [avoid]
/// areas (the handles' touch areas). Next to an area in its way the label
/// moves aside, or gets narrower when there is no room for all of it.
class FramePhotoLabelLayout extends SingleChildLayoutDelegate {
  final bool top;

  /// The label's size with all the room it wants (see [ZPhotoPill.sizeFor]).
  final Size wanted;
  final List<Rect> avoid;

  const FramePhotoLabelLayout({
    required this.top,
    required this.wanted,
    required this.avoid,
  });

  /// From the canvas edge to the pill (10 px) at the sides, and to its tap
  /// area above (the pill is 7 px inside it).
  static const double _marginX = 10;
  static const double _marginY = 3;
  static const double _gap = 4;

  /// From the bottom label's tap area down to the canvas edge (the
  /// separator above the chips): the pill ends 26 px above it. On a
  /// canvas lower than [roomyHeight] (a small phone with a hint showing)
  /// the photo needs the room more: [_marginY] there.
  static const double roomyBottomMargin = 19;
  static const double roomyHeight = 240;

  static double bottomMarginFor(double canvasHeight) =>
      canvasHeight >= roomyHeight ? roomyBottomMargin : _marginY;

  /// Canvas height the bottom label needs at least, at text scale 1.
  static const double reserved = _marginY + ZPhotoPill.minTapSize;

  /// Canvas height taken by the bottom label on a canvas [canvasHeight]
  /// high, at text scale 1.
  static double reservedFor(double canvasHeight) =>
      bottomMarginFor(canvasHeight) + ZPhotoPill.minTapSize;

  double _y(Size size, double height) =>
      top ? _marginY : size.height - bottomMarginFor(size.height) - height;

  double _ideal(Size size, double width) =>
      top ? size.width - _marginX - width : (size.width - width) / 2;

  /// Free room (left, right) for the label in its strip of the canvas.
  (double, double) _slot(Size size) {
    final full = (_marginX, math.max(_marginX, size.width - _marginX));
    final strip =
        Rect.fromLTWH(0, _y(size, wanted.height), size.width, wanted.height);
    final blocks = [
      for (final a in avoid)
        if (a.overlaps(strip)) a,
    ]..sort((a, b) => a.left.compareTo(b.left));
    final slots = <(double, double)>[];
    var from = full.$1;
    for (final b in blocks) {
      if (b.left - _gap > from) slots.add((from, b.left - _gap));
      from = math.max(from, b.right + _gap);
    }
    if (full.$2 > from) slots.add((from, full.$2));
    final want = math.min(wanted.width, full.$2 - full.$1);
    final ideal = _ideal(size, want);
    // How far the label would sit from its place in slot [s].
    double moved((double, double) s) =>
        (ideal.clamp(s.$1, math.max(s.$1, s.$2 - want)) - ideal).abs();
    final roomy = [
      for (final s in slots)
        if (s.$2 - s.$1 >= want) s,
    ];
    if (roomy.isNotEmpty) {
      return roomy.reduce((a, b) => moved(b) < moved(a) ? b : a);
    }
    final widest = slots.fold<(double, double)?>(
        null, (a, b) => a == null || b.$2 - b.$1 > a.$2 - a.$1 ? b : a);
    // No room next to the areas at all: its own place (the handles are
    // above it and keep their touches).
    return widest == null || widest.$2 - widest.$1 < ZPhotoPill.minTapSize
        ? full
        : widest;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final slot = _slot(constraints.biggest);
    return BoxConstraints(
      maxWidth: math.max(0, slot.$2 - slot.$1),
      maxHeight: constraints.maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final slot = _slot(size);
    final x = _ideal(size, childSize.width)
        .clamp(slot.$1, math.max(slot.$1, slot.$2 - childSize.width))
        .toDouble();
    return Offset(x, math.max(0, _y(size, childSize.height)));
  }

  @override
  bool shouldRelayout(FramePhotoLabelLayout old) =>
      old.top != top || old.wanted != wanted || !listEquals(old.avoid, avoid);
}

/// Round corner handle with a larger, transparent touch target.
class FrameCornerHandle extends StatelessWidget {
  final ZImageEditorTheme theme;
  final bool active;
  final VoidCallback onStart;
  final ValueChanged<Offset> onMove;
  final VoidCallback onEnd;

  const FrameCornerHandle({
    super.key,
    required this.theme,
    required this.active,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
  });

  @override
  Widget build(BuildContext context) {
    final d = active ? theme.handleDiameterActive : theme.handleDiameter;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => onStart(),
      onPanUpdate: (details) => onMove(details.delta),
      onPanEnd: (_) => onEnd(),
      onPanCancel: onEnd,
      child: Center(
        child: Container(
          width: d,
          height: d,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: theme.handleColor,
            border: theme.handleRingColor == null
                ? null
                : Border.all(
                    color: theme.handleRingColor!,
                    width: theme.handleRingWidth,
                  ),
            boxShadow: [
              if (active)
                BoxShadow(color: theme.handleHaloColor, spreadRadius: 6)
              else
                const BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

void _paintTurnedImage(
  Canvas canvas,
  ui.Image image,
  int quarterTurns,
  Rect fitted,
  FilterQuality quality,
) {
  canvas.save();
  canvas.translate(fitted.center.dx, fitted.center.dy);
  canvas.rotate(quarterTurns * math.pi / 2);
  final w = quarterTurns.isOdd ? fitted.height : fitted.width;
  final h = quarterTurns.isOdd ? fitted.width : fitted.height;
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    Rect.fromCenter(center: Offset.zero, width: w, height: h),
    Paint()..filterQuality = quality,
  );
  canvas.restore();
}

/// Photo, dimmed outside the outline, thirds grid, and the outline itself.
class FrameQuadPainter extends CustomPainter {
  final ui.Image image;
  final int quarterTurns;
  final Rect fitted;
  final List<Offset> quad;

  /// The outline is the ellipse inscribed in [quad] (round / oval frame).
  final bool ellipse;

  /// The other detected outlines (screen coordinates), drawn dashed.
  final List<List<Offset>> alternatives;

  /// Per alternative: drawn as its inscribed ellipse.
  final List<bool> alternativeEllipses;
  final bool dragging;
  final ZImageEditorTheme theme;

  FrameQuadPainter({
    required this.image,
    required this.quarterTurns,
    required this.fitted,
    required this.quad,
    this.ellipse = false,
    this.alternatives = const [],
    this.alternativeEllipses = const [],
    required this.dragging,
    required this.theme,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _paintTurnedImage(
        canvas, image, quarterTurns, fitted, FilterQuality.medium);

    final quadPath = outlinePath(quad, ellipse);
    final dim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(fitted)
      ..addPath(quadPath, Offset.zero);
    canvas.drawPath(
      dim,
      Paint()
        ..color = const Color(0xFF000000).withValues(
          alpha: dragging ? theme.dimOpacityDragging : theme.dimOpacity,
        ),
    );

    if (theme.showGrid && !ellipse) {
      final grid = Paint()
        ..color = theme.gridColor
        ..strokeWidth = 1;
      for (final t in const [1 / 3, 2 / 3]) {
        canvas.drawLine(Offset.lerp(quad[0], quad[1], t)!,
            Offset.lerp(quad[3], quad[2], t)!, grid);
        canvas.drawLine(Offset.lerp(quad[0], quad[3], t)!,
            Offset.lerp(quad[1], quad[2], t)!, grid);
      }
    }

    final altColor = theme.alternativeOutlineColor;
    if (altColor != null) {
      final alt = Paint()
        ..color = altColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = theme.alternativeOutlineWidth;
      for (var i = 0; i < alternatives.length; i++) {
        final round = i < alternativeEllipses.length && alternativeEllipses[i];
        drawDashedPath(canvas, outlinePath(alternatives[i], round), alt,
            dash: 4, gap: 3);
      }
    }

    canvas.drawPath(
      quadPath,
      Paint()
        ..color = theme.quadColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = theme.quadStrokeWidth,
    );
  }

  @override
  bool shouldRepaint(FrameQuadPainter old) =>
      old.alternatives.length != alternatives.length ||
      old.ellipse != ellipse ||
      old.image != image ||
      old.quarterTurns != quarterTurns ||
      old.fitted != fitted ||
      old.dragging != dragging ||
      old.theme != theme ||
      !_sameQuad(old.quad, quad);
}

/// Circular magnifier centred on the dragged corner, with a crosshair.
class FrameLoupePainter extends CustomPainter {
  final ui.Image image;
  final int quarterTurns;
  final Rect fitted;
  final List<Offset> quad;
  final bool ellipse;
  final Offset focus;
  final ZImageEditorTheme theme;

  FrameLoupePainter({
    required this.image,
    required this.quarterTurns,
    required this.fitted,
    required this.quad,
    this.ellipse = false,
    required this.focus,
    required this.theme,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final zoom = theme.loupeZoom;
    final r = size.width / 2;
    final centre = Offset(r, r);

    canvas.drawCircle(
      centre.translate(0, 4),
      r,
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.save();
    canvas
        .clipPath(Path()..addOval(Rect.fromCircle(center: centre, radius: r)));
    canvas.drawPaint(Paint()..color = theme.backgroundColor);
    canvas.translate(centre.dx, centre.dy);
    canvas.scale(zoom);
    canvas.translate(-focus.dx, -focus.dy);
    _paintTurnedImage(canvas, image, quarterTurns, fitted, FilterQuality.high);
    canvas.drawPath(
      outlinePath(quad, ellipse),
      Paint()
        ..color = theme.quadColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 / zoom,
    );
    canvas.restore();

    final cross = Paint()
      ..color = theme.loupeCrosshairColor
      ..strokeWidth = 1.5;
    canvas.drawLine(Offset(0, r), Offset(size.width, r), cross);
    canvas.drawLine(Offset(r, 0), Offset(r, size.height), cross);
    canvas.drawCircle(
      centre,
      r - 1,
      Paint()
        ..color = theme.loupeBorderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(FrameLoupePainter old) =>
      old.focus != focus ||
      old.fitted != fitted ||
      old.image != image ||
      old.quarterTurns != quarterTurns ||
      !_sameQuad(old.quad, quad);
}

/// The outline of [quad]: the quad itself, or with [ellipse] the ellipse
/// inscribed in it.
Path outlinePath(List<Offset> quad, bool ellipse) => ellipse
    ? (Path()..addPolygon(ZQuadMath.inscribedEllipse(quad), true))
    : (Path()..addPolygon(quad, true));

Rect _boundsOf(List<Offset> pts) {
  var l = pts.first.dx, t = pts.first.dy, r = l, b = t;
  for (final p in pts) {
    l = math.min(l, p.dx);
    t = math.min(t, p.dy);
    r = math.max(r, p.dx);
    b = math.max(b, p.dy);
  }
  return Rect.fromLTRB(l, t, r, b);
}

bool _sameQuad(List<Offset> a, List<Offset> b) {
  for (var i = 0; i < 4; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
