import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:z_image_editor/src/frame/frame_crop_view.dart';
import 'package:z_image_editor/src/theme/themed_controls.dart';
import 'package:z_image_editor/z_image_editor.dart';

import '../helpers.dart';

// Next while the one-tap fix runs, and what the frame step reports to its
// host (FrameCropView.onChanged).

ZFrameCandidate _rect(String label, double inset) => ZFrameCandidate(
      label: label,
      corners: [
        Offset(inset, inset),
        Offset(1 - inset, inset),
        Offset(1 - inset, 1 - inset),
        Offset(inset, 1 - inset),
      ],
    );

final _candidates = [_rect('With frame', 0.1), _rect('Painting', 0.3)];

class _Detector extends ZFrameDetector {
  _Detector([this.gate]);
  final Completer<void>? gate;
  int calls = 0;
  @override
  Future<List<ZFrameCandidate>> detect(Uint8List imageBytes) async {
    calls++;
    await gate?.future;
    return _candidates;
  }
}

class _SlowEnhancer extends ZImageEnhancer {
  final completer = Completer<Uint8List?>();
  @override
  String get label => 'No reflections';
  @override
  Future<Uint8List?> apply(Uint8List imageBytes) => completer.future;
}

class _Host {
  final reports = <FrameCropResult>[];
  FrameCropResult? result;
  bool cancelled = false;
  bool retaken = false;
}

Future<_Host> _pump(
  WidgetTester tester, {
  ZFrameDetector? detector,
  ZImageEnhancer? enhancer,
  FrameCropResult? previous,
  FrameWarpFunction? warp,
  bool retake = false,
}) async {
  final host = _Host();
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await tester.pumpWidget(MaterialApp(
      home: FrameCropView(
        key: UniqueKey(),
        imageBytes: testPng(),
        detector: detector,
        enhancer: enhancer,
        previous: previous,
        onCancel: () => host.cancelled = true,
        onRetake: retake ? () => host.retaken = true : null,
        onContinue: (r) => host.result = r,
        onChanged: host.reports.add,
        warp: warp ?? (b, c) async => Uint8List.fromList([1, 2, 3]),
      ),
    ));
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
  });
  await tester.pump();
  return host;
}

void main() {
  ZSecondaryButton cancel(WidgetTester tester) =>
      tester.widget<ZSecondaryButton>(find.byKey(const Key('z_frame_cancel')));
  ZPrimaryButton next(WidgetTester tester) =>
      tester.widget<ZPrimaryButton>(find.byKey(const Key('z_frame_continue')));

  testWidgets(
      'Next during the one-tap fix: Cancel stays usable, and a fix '
      'that never returns can be left', (tester) async {
    final fix = _SlowEnhancer();
    final host = await _pump(tester, detector: _Detector(), enhancer: fix);
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await tester.pump();
    expect(next(tester).busy, isTrue);
    expect(next(tester).onPressed, isNull);
    expect(cancel(tester).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('z_frame_cancel')));
    expect(host.cancelled, isTrue);
    expect(host.result, isNull);
  });

  testWidgets(
      'Next during the one-tap fix: the tools stay usable, and what '
      'is chosen when the fix is done goes on', (tester) async {
    final fix = _SlowEnhancer();
    final host = await _pump(tester, detector: _Detector(), enhancer: fix);
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('z_frame_chip_1')));
    await tester.pump();
    fix.completer.complete(null);
    await settleAsync(tester, 8);
    expect(host.result, isNotNull);
    expect(host.result!.baseCandidate, 1);
  });

  testWidgets(
      'no report after Next has handed on, and none for the busy '
      'state before it', (tester) async {
    final warp = Completer<Uint8List>();
    final host = await _pump(
      tester,
      detector: _Detector(),
      warp: (b, c) => warp.future,
    );
    final before = host.reports.length;
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await tester.pump();
    expect(host.reports.length, before, reason: 'busy is not a change');
    warp.complete(Uint8List.fromList([9]));
    await settleAsync(tester, 5);
    expect(host.result!.outputBytes, [9]);
    expect(host.reports.length, before, reason: 'nothing after Next');
  });

  testWidgets(
      'nothing is reported while the detector runs on an untouched '
      'step; once it is done the outline is', (tester) async {
    final gate = Completer<void>();
    final host = await _pump(tester, detector: _Detector(gate));
    expect(host.reports, isEmpty);
    gate.complete();
    await settleAsync(tester, 5);
    expect(host.reports, isNotEmpty);
    expect(host.reports.last.detectionDone, isTrue);
    expect(host.reports.last.baseCandidate, 0);
  });

  testWidgets(
      'reopened with an untouched state from before detection '
      'finished: the detector\'s outline applies', (tester) async {
    final detector = _Detector();
    await _pump(
      tester,
      detector: detector,
      previous: const FrameCropResult(
        outputBytes: null,
        corners: ZQuadMath.fullImage,
        candidates: [],
        detectionDone: false,
      ),
    );
    expect(detector.calls, 1);
    final chip = tester.widget<ZChip>(find.byKey(const Key('z_frame_chip_0')));
    expect(chip.selected, isTrue);
  });

  test('withoutOutput keeps the fix\'s image unless asked to drop it', () {
    final fixed = Uint8List.fromList([4, 5, 6]);
    final state = FrameCropResult(
      outputBytes: Uint8List.fromList([1]),
      corners: ZQuadMath.fullImage,
      candidates: const [],
      enhanceOn: true,
      enhancerRan: true,
      enhancedBytes: fixed,
    );
    final kept = state.withoutOutput();
    expect(kept.outputBytes, isNull);
    expect(kept.enhancedBytes, same(fixed));
    expect(kept.enhancerRan, isTrue);
    final small = state.withoutOutput(dropEnhanced: true);
    expect(small.outputBytes, isNull);
    expect(small.enhancedBytes, isNull);
    expect(small.enhancerRan, isFalse, reason: 'the fix runs again on reopen');
    expect(small.enhanceOn, isTrue);
  });

  testWidgets(
      'Cancel while Next waits for the fix drops that Next, also when '
      'the host keeps the step up', (tester) async {
    final fix = _SlowEnhancer();
    final host = await _pump(tester, detector: _Detector(), enhancer: fix);
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('z_frame_cancel')));
    await tester.pump();
    fix.completer.complete(null);
    await settleAsync(tester, 8);
    expect(host.cancelled, isTrue);
    expect(host.result, isNull, reason: 'the step is still mounted');
    expect(next(tester).onPressed, isNotNull, reason: 'Next works again');
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await settleAsync(tester, 8);
    expect(host.result, isNotNull);
  });

  testWidgets('Retake while Next waits for the fix drops that Next',
      (tester) async {
    final fix = _SlowEnhancer();
    final host = await _pump(
      tester,
      detector: _Detector(),
      enhancer: fix,
      retake: true,
    );
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('z_frame_retake')));
    await tester.pump();
    fix.completer.complete(null);
    await settleAsync(tester, 8);
    expect(host.retaken, isTrue);
    expect(host.result, isNull);
  });

  test('withoutOutput: a fix that ran and found nothing stays "ran"', () {
    final state = FrameCropResult(
      outputBytes: Uint8List.fromList([1]),
      corners: ZQuadMath.fullImage,
      candidates: const [],
      enhanceOn: true,
      enhancerRan: true,
    );
    final small = state.withoutOutput(dropEnhanced: true);
    expect(small.outputBytes, isNull);
    expect(small.enhancerRan, isTrue, reason: 'nothing to run again for');
  });

  testWidgets(
      'the host pops the step while Next waits for the fix: that Next '
      'does not go on during the pop animation', (tester) async {
    final fix = _SlowEnhancer();
    FrameCropResult? result;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final nav = GlobalKey<NavigatorState>();
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: const SizedBox(),
      ));
      nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => FrameCropView(
          imageBytes: testPng(),
          detector: _Detector(),
          enhancer: fix,
          onCancel: () {},
          onContinue: (r) => result = r,
          warp: (b, c) async => Uint8List.fromList([1, 2, 3]),
        ),
      ));
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    await tester.tap(find.byKey(const Key('z_frame_continue')));
    await tester.pump();
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(FrameCropView), findsOneWidget,
        reason: 'still mounted during the pop animation');
    fix.completer.complete(null);
    await settleAsync(tester, 8);
    expect(result, isNull);
  });
}
