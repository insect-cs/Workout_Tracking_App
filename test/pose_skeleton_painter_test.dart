import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/services/pose_analysis_service.dart';
import 'package:workout_app/widgets/pose_skeleton_painter.dart';

List<PoseKeypoint> _pose({double x = 0.4}) => [
  PoseKeypoint(name: 'left_hip', x: x, y: 0.5, confidence: 0.9),
  PoseKeypoint(name: 'left_knee', x: x, y: 0.7, confidence: 0.9),
];

void main() {
  group('PoseSkeletonPainter.shouldRepaint', () {
    test('skips repaint for an equivalent freshly allocated landmark list', () {
      final painter = PoseSkeletonPainter(keypoints: _pose());
      expect(
        painter.shouldRepaint(PoseSkeletonPainter(keypoints: _pose())),
        false,
      );
    });

    test('skips repaint when unrelated rebuilds reuse identical content', () {
      final keypoints = _pose();
      final painter = PoseSkeletonPainter(keypoints: keypoints);
      expect(
        painter.shouldRepaint(PoseSkeletonPainter(keypoints: keypoints)),
        false,
      );
      expect(
        painter.shouldRepaint(
          PoseSkeletonPainter(keypoints: List.of(keypoints)),
        ),
        false,
      );
    });

    test('repaints only when rendering inputs change', () {
      final painter = PoseSkeletonPainter(keypoints: _pose());
      expect(
        painter.shouldRepaint(PoseSkeletonPainter(keypoints: _pose(x: 0.41))),
        true,
      );
      expect(
        painter.shouldRepaint(
          PoseSkeletonPainter(keypoints: _pose(), showDepth: false),
        ),
        true,
      );
      expect(
        painter.shouldRepaint(
          PoseSkeletonPainter(keypoints: _pose(), sourceAspectRatio: 4 / 3),
        ),
        true,
      );
    });
  });
}
