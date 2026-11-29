/// F01 — pose-estimator seam for the live-coaching pipeline.
///
/// The production implementation wraps a native pose plugin (MLKit / MediaPipe)
/// running on a dedicated native thread (ai/01-pose.md): it captures camera
/// frames on device, converts orientation/mirroring, drops stale frames rather
/// than queueing, and emits normalized landmarks in the same [PoseFrame] shape
/// used below. Raw pixels never leave the device and never enter this API —
/// only structured [PoseFrame]s flow upward.
///
/// This file ships the seam plus the two honest non-device implementations:
///   * [FakePoseEstimator] — drives frames from recorded fixtures for tests
///     and UI previews;
///   * [NoCameraPoseEstimator] — emits nothing and reports `unavailable`; the
///     truthful state whenever the native plugin is absent (simulator, missing
///     dependency, permission not yet granted).
library;

import 'dart:async';

import '../domain/pose.dart';

/// Source of landmark frames for one coaching session.
///
/// [frames] is a single-subscription stream: one coaching session consumes it.
/// The production plugin implementation must emit the model version on every
/// frame and must never block — drop frames under load instead of buffering.
abstract class PoseEstimator {
  /// Stream of normalized pose frames; empty while the sensor is unavailable.
  Stream<PoseFrame> frames();

  /// Release camera/native resources. Idempotent.
  Future<void> dispose();

  /// Detector/model identifier reported for audit (e.g. 'mediapipe-full/3.x').
  String get modelVersion;
}

/// Test and preview estimator driven by scripted [PoseFrame]s.
///
/// Two ways to drive it:
///   * `script` — frames replayed when the stream gains a listener (useful for
///     widget tests where the session subscribes on "start");
///   * [emit] — pushes one frame synchronously to the current listener, the
///     deterministic seam for unit tests.
class FakePoseEstimator implements PoseEstimator {
  FakePoseEstimator({Iterable<PoseFrame>? script, this.modelVersion = 'fake-pose/1'})
      : _script = List<PoseFrame>.unmodifiable(script ?? const <PoseFrame>[]);

  @override
  final String modelVersion;

  final List<PoseFrame> _script;
  late final StreamController<PoseFrame> _controller =
      StreamController<PoseFrame>(sync: true, onListen: _replayScript);
  bool _disposed = false;
  bool _replayed = false;

  void _replayScript() {
    if (_replayed || _disposed) return;
    _replayed = true;
    for (final f in _script) {
      if (_disposed) return;
      _controller.add(f);
    }
  }

  /// Push one frame to the listener synchronously. Throws after [dispose].
  void emit(PoseFrame frame) {
    if (_disposed) {
      throw StateError('FakePoseEstimator is disposed — cannot emit frames.');
    }
    _controller.add(frame);
  }

  @override
  Stream<PoseFrame> frames() => _controller.stream;

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _controller.close();
  }
}

/// The honest "no plugin" estimator: emits nothing and reports [status] as
/// `unavailable`. Used on simulators, test shells and any build where the
/// native camera/pose dependency has not landed — the UI must surface the
/// unavailable state rather than imply tracking is running.
class NoCameraPoseEstimator implements PoseEstimator {
  const NoCameraPoseEstimator({
    this.reason = 'On-device pose plugin is not connected on this build.',
  });

  /// Human-readable explanation shown in the unavailable state.
  final String reason;

  /// Availability status — always 'unavailable' for this implementation.
  String get status => 'unavailable';

  @override
  String get modelVersion => 'none';

  @override
  Stream<PoseFrame> frames() => const Stream<PoseFrame>.empty();

  @override
  Future<void> dispose() async {}
}
