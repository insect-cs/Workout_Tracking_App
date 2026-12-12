import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/services/camera_orientation.dart';

void main() {
  group('camera orientation', () {
    test('maps Flutter device orientation to CameraX target rotation', () {
      expect(
        deviceOrientationToTargetRotationDegrees(DeviceOrientation.portraitUp),
        0,
      );
      expect(
        deviceOrientationToTargetRotationDegrees(
          DeviceOrientation.landscapeLeft,
        ),
        90,
      );
      expect(
        deviceOrientationToTargetRotationDegrees(
          DeviceOrientation.portraitDown,
        ),
        180,
      );
      expect(
        deviceOrientationToTargetRotationDegrees(
          DeviceOrientation.landscapeRight,
        ),
        270,
      );
    });

    test('rear camera portrait and landscape rotations', () {
      // Typical rear sensor: sensor native landscape rotated +90 degrees.
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 90,
          targetRotationDegrees: 0,
          isFrontFacing: false,
        ),
        90,
      );
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 90,
          targetRotationDegrees: 90,
          isFrontFacing: false,
        ),
        180,
      );
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 90,
          targetRotationDegrees: 270,
          isFrontFacing: false,
        ),
        0,
      );
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 90,
          targetRotationDegrees: 180,
          isFrontFacing: false,
        ),
        270,
      );
    });

    test('front camera uses CameraX opposite-facing convention', () {
      // Typical front sensor: sensor native landscape rotated -90 degrees.
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 270,
          targetRotationDegrees: 0,
          isFrontFacing: true,
        ),
        270,
      );
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 270,
          targetRotationDegrees: 90,
          isFrontFacing: true,
        ),
        180,
      );
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 270,
          targetRotationDegrees: 180,
          isFrontFacing: true,
        ),
        90,
      );
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 270,
          targetRotationDegrees: 270,
          isFrontFacing: true,
        ),
        0,
      );
    });

    test('supports 0/180 sensors, reverse orientation, and negative wraps', () {
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 0,
          targetRotationDegrees: 90,
          isFrontFacing: false,
        ),
        90,
      );
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: 180,
          targetRotationDegrees: 90,
          isFrontFacing: true,
        ),
        90,
      );
      expect(
        cameraFrameRotationDegrees(
          sensorOrientationDegrees: -90,
          targetRotationDegrees: 90,
          isFrontFacing: false,
        ),
        0,
      );
      expect(normalizeCameraRotation(-90), 270);
      expect(normalizeCameraRotation(450), 90);
    });

    test('portrait/landscape scenarios keep rear/front sensors on the right rotation', () {
      const scenarios = <(DeviceOrientation, String)>[
        (DeviceOrientation.portraitUp, 'portrait'),
        (DeviceOrientation.landscapeLeft, 'landscape left'),
        (DeviceOrientation.landscapeRight, 'landscape right'),
        (DeviceOrientation.portraitDown, 'reverse portrait'),
      ];

      for (final scenario in scenarios) {
        final orientation = scenario.$1;
        for (final isFrontFacing in [false, true]) {
          final sensorOrientation = isFrontFacing ? 270 : 90;
          final targetRotation = deviceOrientationToTargetRotationDegrees(
            orientation,
          );
          final actual = cameraFrameRotationDegrees(
            sensorOrientationDegrees: sensorOrientation,
            targetRotationDegrees: targetRotation,
            isFrontFacing: isFrontFacing,
          );
          final expected = isFrontFacing
              ? (sensorOrientation - targetRotation + 360) % 360
              : (sensorOrientation + targetRotation) % 360;
          expect(actual, expected, reason: scenario.$2);
        }
      }
    });

    test(
      'portrait and landscape convenience retains rear/front camera split',
      () {
        expect(
          androidCameraFrameRotationDegrees(
            sensorOrientationDegrees: 90,
            deviceOrientation: DeviceOrientation.portraitUp,
            isFrontFacing: false,
          ),
          90,
        );
        expect(
          androidCameraFrameRotationDegrees(
            sensorOrientationDegrees: 90,
            deviceOrientation: DeviceOrientation.landscapeLeft,
            isFrontFacing: false,
          ),
          180,
        );
        expect(
          androidCameraFrameRotationDegrees(
            sensorOrientationDegrees: 270,
            deviceOrientation: DeviceOrientation.portraitUp,
            isFrontFacing: true,
          ),
          270,
        );
        expect(
          androidCameraFrameRotationDegrees(
            sensorOrientationDegrees: 270,
            deviceOrientation: DeviceOrientation.landscapeLeft,
            isFrontFacing: true,
          ),
          180,
        );
      },
    );
  });
}
