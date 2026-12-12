import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/services/pose_movenet_native.dart';

void main() {
  group('MoveNet preprocessing', () {
    test('converts BT.601 full-range NV21 samples to ordered RGB', () {
      expect(PoseMoveNetService.rgbFromNv21Yuv(0, 128, 128), [0, 0, 0]);
      expect(PoseMoveNetService.rgbFromNv21Yuv(255, 128, 128), [255, 255, 255]);
      expect(
        PoseMoveNetService.rgbFromNv21Yuv(76, 85, 255)[0],
        closeTo(255, 1),
      );
      expect(PoseMoveNetService.rgbFromNv21Yuv(76, 85, 255).sublist(1), [0, 0]);
      expect(
        PoseMoveNetService.rgbFromNv21Yuv(150, 44, 21)[1],
        closeTo(255, 1),
      );
      expect(
        PoseMoveNetService.rgbFromNv21Yuv(29, 255, 107)[2],
        closeTo(255, 1),
      );
    });

    test('reads shared VU chroma from aligned NV21 2x2 blocks', () {
      // Four luma samples share one V,U chroma pair. Neutral shared chroma
      // makes each aligned block grey; its four luma samples remain distinct.
      final frame = Uint8List(4 * 4 * 3 ~/ 2);
      for (var i = 0; i < 16; i++) {
        frame[i] = i * 16;
      }
      for (var i = 16; i < frame.length; i += 2) {
        frame[i] = 128;
        frame[i + 1] = 128;
      }
      final topLeft = PoseMoveNetService.nv21PixelToRgb(frame, 4, 4, 0, 0);
      final topRight = PoseMoveNetService.nv21PixelToRgb(frame, 4, 4, 1, 0);
      final bottomLeft = PoseMoveNetService.nv21PixelToRgb(frame, 4, 4, 0, 1);
      final bottomRight = PoseMoveNetService.nv21PixelToRgb(frame, 4, 4, 1, 1);
      expect(topLeft, [0, 0, 0]);
      expect(topRight[0], greaterThan(topLeft[0]));
      expect(bottomLeft[0], greaterThan(topLeft[0]));
      expect(topRight, isNot(equals(bottomRight)));
    });

    test('maps upright coordinates back into each sensor rotation', () {
      const rawWidth = 4;
      const rawHeight = 8;

      expect(PoseMoveNetService.rawCoordinates(0, 0, 0, rawWidth, rawHeight), (
        x: 0.0,
        y: 0.0,
      ));
      expect(PoseMoveNetService.rawCoordinates(0, 0, 90, rawWidth, rawHeight), (
        x: 0.0,
        y: 7.0,
      ));
      expect(
        PoseMoveNetService.rawCoordinates(0, 0, 180, rawWidth, rawHeight),
        (x: 3.0, y: 7.0),
      );
      expect(
        PoseMoveNetService.rawCoordinates(0, 0, 270, rawWidth, rawHeight),
        (x: 3.0, y: 0.0),
      );
    });

    test('uses a centered square first crop and a padded fallback crop', () {
      final first = PoseMoveNetService.initialCropRegion(
        firstFrame: true,
        width: 200,
        height: 100,
      );
      expect(first.xMin, closeTo(0.25, 1e-12));
      expect(first.yMin, 0.0);
      expect(first.width, closeTo(0.5, 1e-12));
      expect(first.height, 1.0);

      final fallback = PoseMoveNetService.initialCropRegion(
        firstFrame: false,
        width: 200,
        height: 100,
      );
      expect(fallback.xMin, 0.0);
      expect(fallback.yMin, closeTo(-0.5, 1e-12));
      expect(fallback.width, 1.0);
      expect(fallback.height, 2.0);
    });

    test('tracks a square crop centered on a visible torso', () {
      final points = List<MoveNetPoint>.generate(
        17,
        (_) => const MoveNetPoint(x: 0.5, y: 0.5, score: 0.0),
      );
      points[5] = const MoveNetPoint(x: 0.4, y: 0.45, score: 0.9);
      points[6] = const MoveNetPoint(x: 0.6, y: 0.45, score: 0.9);
      points[11] = const MoveNetPoint(x: 0.4, y: 0.65, score: 0.9);
      points[12] = const MoveNetPoint(x: 0.6, y: 0.65, score: 0.9);

      final crop = PoseMoveNetService.nextCropRegion(points, 100, 100);
      expect(crop, isNotNull);
      expect(crop!.xMin + crop.width / 2, closeTo(0.5, 1e-12));
      expect(crop.yMin + crop.height / 2, closeTo(0.65, 1e-12));
      expect(crop.width, closeTo(crop.height, 1e-12));
    });

    test('lets the torso crop extend past frame edges like TF.js', () {
      final points = List<MoveNetPoint>.generate(
        17,
        (_) => const MoveNetPoint(x: 0.2, y: 0.55, score: 0.0),
      );
      points[5] = const MoveNetPoint(x: 0.2, y: 0.4, score: 0.9);
      points[6] = const MoveNetPoint(x: 0.2, y: 0.4, score: 0.9);
      points[9] = const MoveNetPoint(x: 0.9, y: 0.55, score: 0.9);
      points[11] = const MoveNetPoint(x: 0.2, y: 0.55, score: 0.9);
      points[12] = const MoveNetPoint(x: 0.2, y: 0.55, score: 0.9);

      final crop = PoseMoveNetService.nextCropRegion(points, 100, 200);
      expect(crop, isNotNull);
      expect(crop!.xMin, closeTo(-0.64, 1e-12));
      expect(crop.width, closeTo(1.68, 1e-12));
      expect(crop.yMin, closeTo(0.13, 1e-12));
      expect(crop.height, closeTo(0.84, 1e-12));
    });

    test('probes every rotation except the reported sensor rotation', () {
      expect(
        PoseMoveNetService.probeRotation(sensorRotation: 90, probeIndex: 0),
        0,
      );
      expect(
        PoseMoveNetService.probeRotation(sensorRotation: 90, probeIndex: 1),
        180,
      );
      expect(
        PoseMoveNetService.probeRotation(sensorRotation: 90, probeIndex: 2),
        270,
      );
      expect(
        PoseMoveNetService.probeRotation(sensorRotation: 90, probeIndex: 3),
        0,
      );
    });

    test('maps only the app-visible COCO keypoints', () {
      expect(PoseMoveNetService.keypointName(0), 'head');
      expect(PoseMoveNetService.keypointName(5), 'left_shoulder');
      expect(PoseMoveNetService.keypointName(16), 'right_ankle');
      expect(PoseMoveNetService.keypointName(1), isNull);
      expect(PoseMoveNetService.keypointName(2), isNull);
    });

    test('maps every visible joint to its anatomical body part', () {
      const expected = <int, String>{
        0: 'head',
        5: 'left_shoulder',
        6: 'right_shoulder',
        7: 'left_elbow',
        8: 'right_elbow',
        9: 'left_wrist',
        10: 'right_wrist',
        11: 'left_hip',
        12: 'right_hip',
        13: 'left_knee',
        14: 'right_knee',
        15: 'left_ankle',
        16: 'right_ankle',
      };
      expected.forEach((index, name) {
        expect(PoseMoveNetService.keypointName(index), name);
      });
    });

    test('mirrors only the x coordinate for front cameras', () {
      final points = List<MoveNetPoint>.generate(
        17,
        (i) => MoveNetPoint(x: 0.25 + i * 0.01, y: 0.5, score: 0.8),
      );

      final plain = PoseMoveNetService.mapKeypoints(points);
      final mirrored = PoseMoveNetService.mapKeypoints(points, mirrorX: true);
      expect(plain.length, 13);
      expect(mirrored.length, 13);

      final plainShoulder = plain.firstWhere((k) => k.name == 'left_shoulder');
      final mirroredShoulder = mirrored.firstWhere(
        (k) => k.name == 'left_shoulder',
      );
      expect(plainShoulder.x, closeTo(0.3, 1e-12));
      expect(mirroredShoulder.x, closeTo(0.7, 1e-12));
      expect(mirroredShoulder.y, plainShoulder.y);
      expect(mirroredShoulder.confidence, plainShoulder.confidence);
    });

    test(
      'rear camera keeps source x; front camera mirrors only horizontally',
      () {
        const point = MoveNetPoint(x: 0.3, y: 0.4, score: 0.9);
        final points = List<MoveNetPoint>.filled(17, point);

        final rear = PoseMoveNetService.mapKeypoints(points);
        final front = PoseMoveNetService.mapKeypoints(points, mirrorX: true);
        final rearShoulder = rear.firstWhere((k) => k.name == 'left_shoulder');
        final frontShoulder = front.firstWhere(
          (k) => k.name == 'left_shoulder',
        );

        expect(rearShoulder.x, closeTo(0.3, 1e-12));
        expect(frontShoulder.x, closeTo(0.7, 1e-12));
        expect(frontShoulder.y, rearShoulder.y);
        expect(frontShoulder.confidence, rearShoulder.confidence);
        expect(frontShoulder.name, rearShoulder.name);
      },
    );

    test('reads both MoveNet output layouts', () {
      final keypoints = List<List<double>>.generate(
        17,
        (i) => [i / 100, (i + 1) / 100, 0.9],
      );

      for (final output in <List>[
        [keypoints],
        [
          [keypoints],
        ],
      ]) {
        final points = PoseMoveNetService.readOutput(output);
        expect(points, isNotNull);
        expect(points!.length, 17);
        expect(points[0].y, closeTo(0.0, 1e-12));
        expect(points[0].x, closeTo(0.01, 1e-12));
        expect(points[16].y, closeTo(0.16, 1e-12));
        expect(points[16].x, closeTo(0.17, 1e-12));
        expect(points[16].score, closeTo(0.9, 1e-12));
      }
    });
  });
}
