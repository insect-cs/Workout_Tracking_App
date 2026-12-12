import 'package:flutter/services.dart';

/// Normalizes a rotation to Android's 0/90/180/270 degree quarter turns.
int normalizeCameraRotation(int degrees) {
  final normalized = degrees % 360;
  return normalized < 0 ? normalized + 360 : normalized;
}

/// Rotation CameraX applies to image analysis for [orientation].
///
/// Flutter's `DeviceOrientation.landscapeLeft` maps to `Surface.ROTATION_90`;
/// `landscapeRight` maps to `Surface.ROTATION_270`. The remaining names map to
/// `Surface.ROTATION_0` and `Surface.ROTATION_180`.
int deviceOrientationToTargetRotationDegrees(DeviceOrientation orientation) {
  return switch (orientation) {
    DeviceOrientation.portraitUp => 0,
    DeviceOrientation.landscapeLeft => 90,
    DeviceOrientation.portraitDown => 180,
    DeviceOrientation.landscapeRight => 270,
  };
}

/// Clockwise rotation needed for an Android camera image buffer to match its
/// current target orientation.
///
/// [sensorOrientationDegrees] is `CameraDescription.sensorOrientation`.
/// [targetRotationDegrees] is CameraX `ImageAnalysis.targetRotation`, expressed
/// in degrees (0, 90, 180, or 270). [isFrontFacing] selects CameraX's front
/// camera rotation convention; external cameras also use that convention.
///
/// CameraX does not rotate NV21/YUV pixels in `ImageAnalysis`. It reports the
/// required rotation in `ImageInfo.rotationDegrees`; this mirrors CameraX's
/// `CameraOrientationUtil.getRelativeImageRotation` + `getSensorRotationDegrees`
/// calculation for apps that need to recover it before frames cross Flutter.
int cameraFrameRotationDegrees({
  required int sensorOrientationDegrees,
  required int targetRotationDegrees,
  required bool isFrontFacing,
}) {
  final sensor = normalizeCameraRotation(sensorOrientationDegrees);
  final target = normalizeCameraRotation(targetRotationDegrees);
  // CameraX `CameraOrientationUtil.getRelativeImageRotation`: rear sensors
  // add target rotation; opposite-facing (front/external) sensors subtract it.
  final relativeRotation = isFrontFacing
      ? (sensor - target + 360) % 360
      : (sensor + target) % 360;
  return normalizeCameraRotation(relativeRotation);
}

/// Rotation for a rear/front CameraX stream when no explicit per-frame value is
/// supplied. CameraX target rotation normally comes from display orientation or
/// `lockCaptureOrientation`.
int androidCameraFrameRotationDegrees({
  required int sensorOrientationDegrees,
  required DeviceOrientation deviceOrientation,
  required bool isFrontFacing,
}) {
  return cameraFrameRotationDegrees(
    sensorOrientationDegrees: sensorOrientationDegrees,
    targetRotationDegrees: deviceOrientationToTargetRotationDegrees(
      deviceOrientation,
    ),
    isFrontFacing: isFrontFacing,
  );
}
