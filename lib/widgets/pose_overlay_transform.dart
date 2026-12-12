import 'package:flutter/painting.dart';

/// Maps normalized source-camera coordinates into a rendered destination.
///
/// Pose landmarks are normalized against the full, upright source frame. When
/// the image itself uses `BoxFit`, the source is scaled uniformly; `cover`
/// centers and crops excess source. This applies exactly Flutter's `applyBoxFit`
/// source rect, destination rect, scale, offset, and output clipping.
class PoseOverlayTransform {
  const PoseOverlayTransform({
    required this.sourceSize,
    required this.destinationSize,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
  });

  final Size sourceSize;
  final Size destinationSize;
  final BoxFit fit;
  final Alignment alignment;

  bool get _isValid =>
      sourceSize.width.isFinite &&
      sourceSize.height.isFinite &&
      destinationSize.width.isFinite &&
      destinationSize.height.isFinite &&
      sourceSize.width > 0 &&
      sourceSize.height > 0 &&
      destinationSize.width > 0 &&
      destinationSize.height > 0;

  Rects get rects => _rects();

  Rects _rects() {
    if (!_isValid) {
      return const Rects(source: Rect.zero, destination: Rect.zero);
    }
    final fitted = applyBoxFit(fit, sourceSize, destinationSize);
    final sourceBounds = Offset.zero & sourceSize;
    final destinationBounds = Offset.zero & destinationSize;
    return Rects(
      source: alignment.inscribe(fitted.source, sourceBounds),
      destination: alignment.inscribe(fitted.destination, destinationBounds),
    );
  }

  /// Visible source rectangle in source pixels after applying [fit].
  Rect get sourceRect => _rects().source;

  /// Destination rectangle occupied by [sourceRect].
  Rect get destinationRect => _rects().destination;

  /// Maps a normalized source point. Points in source areas cropped away are
  /// returned outside [destinationRect]; output canvas clipping removes them,
  /// while joints in the visible source rect stay on the subject.
  Offset mapNormalized(double x, double y) {
    final outputSize = destinationSize;
    if (!_isValid) {
      return Offset(
        (x.isFinite ? x : 0.0) * outputSize.width,
        (y.isFinite ? y : 0.0) * outputSize.height,
      );
    }

    final safeX = x.isFinite ? x : 0.0;
    final safeY = y.isFinite ? y : 0.0;
    final sourcePoint = Offset(
      safeX.clamp(0.0, 1.0).toDouble() * sourceSize.width,
      safeY.clamp(0.0, 1.0).toDouble() * sourceSize.height,
    );
    final visibleSource = sourceRect;
    final outputRect = destinationRect;
    if (visibleSource.width <= 0 ||
        visibleSource.height <= 0 ||
        outputRect.width <= 0 ||
        outputRect.height <= 0) {
      return Offset(safeX * outputSize.width, safeY * outputSize.height);
    }

    return Offset(
      outputRect.left +
          (sourcePoint.dx - visibleSource.left) *
              outputRect.width /
              visibleSource.width,
      outputRect.top +
          (sourcePoint.dy - visibleSource.top) *
              outputRect.height /
              visibleSource.height,
    );
  }
}

/// Immutable pair returned by [PoseOverlayTransform.rects].
class Rects {
  const Rects({required this.source, required this.destination});
  final Rect source;
  final Rect destination;
}

/// Convenience for an aspect-ratio-only `BoxFit.cover` overlay.
PoseOverlayTransform poseOverlayCoverTransform({
  required double sourceAspectRatio,
  required Size destinationSize,
}) {
  final aspect = sourceAspectRatio.isFinite && sourceAspectRatio > 0
      ? sourceAspectRatio
      : 1.0;
  return PoseOverlayTransform(
    sourceSize: Size(aspect, 1.0),
    destinationSize: destinationSize,
    fit: BoxFit.cover,
  );
}
