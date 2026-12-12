import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/widgets/pose_overlay_transform.dart';

void main() {
  group('PoseOverlayTransform', () {
    test('maps full source to full destination without cropping', () {
      final transform = PoseOverlayTransform(
        sourceSize: const Size(4, 3),
        destinationSize: const Size(400, 300),
        fit: BoxFit.cover,
      );

      expect(transform.sourceRect, const Rect.fromLTWH(0, 0, 4, 3));
      expect(transform.destinationRect, const Rect.fromLTWH(0, 0, 400, 300));
      expect(transform.mapNormalized(0, 0), Offset.zero);
      expect(transform.mapNormalized(0.5, 0.5), const Offset(200, 150));
      expect(transform.mapNormalized(1, 1), const Offset(400, 300));
    });

    test('matches BoxFit.cover horizontal center crop', () {
      final transform = PoseOverlayTransform(
        sourceSize: const Size(4, 3),
        destinationSize: const Size(300, 300),
        fit: BoxFit.cover,
      );

      expect(transform.sourceRect, const Rect.fromLTWH(0.5, 0, 3, 3));
      expect(transform.destinationRect, const Rect.fromLTWH(0, 0, 300, 300));
      expect(transform.mapNormalized(0, 0.5).dx, -50);
      expect(transform.mapNormalized(0.125, 0.5).dx, 0);
      expect(transform.mapNormalized(0.5, 0.5).dx, 150);
      expect(transform.mapNormalized(0.875, 0.5).dx, 300);
      expect(transform.mapNormalized(1, 0.5).dx, 350);
      expect(transform.mapNormalized(0.5, 0), Offset(150, 0));
      expect(transform.mapNormalized(0.5, 1), Offset(150, 300));
    });

    test('matches BoxFit.cover vertical center crop', () {
      final transform = PoseOverlayTransform(
        sourceSize: const Size(4, 3),
        destinationSize: const Size(400, 200),
        fit: BoxFit.cover,
      );

      // Source 4x3 into destination 4x2: centered one-pixel vertical crop.
      expect(transform.sourceRect, const Rect.fromLTWH(0, 0.5, 4, 2));
      expect(transform.destinationRect, const Rect.fromLTWH(0, 0, 400, 200));
      expect(transform.mapNormalized(0.5, 0).dy, -50);
      expect(transform.mapNormalized(0.5, 1 / 6).dy, 0);
      expect(transform.mapNormalized(0.5, 0.5).dy, 100);
      expect(transform.mapNormalized(0.5, 5 / 6).dy, 200);
      expect(transform.mapNormalized(0.5, 1).dy, 250);
    });

    test('matches BoxFit.contain letterboxing', () {
      final transform = PoseOverlayTransform(
        sourceSize: const Size(4, 3),
        destinationSize: const Size(300, 300),
        fit: BoxFit.contain,
      );

      expect(transform.sourceRect, const Rect.fromLTWH(0, 0, 4, 3));
      expect(transform.destinationRect, const Rect.fromLTWH(0, 37.5, 300, 225));
      expect(transform.mapNormalized(0, 0), const Offset(0, 37.5));
      expect(transform.mapNormalized(1, 1), const Offset(300, 262.5));
    });

    test('handles empty sizes safely', () {
      final transform = PoseOverlayTransform(
        sourceSize: Size.zero,
        destinationSize: Size.zero,
      );
      expect(transform.sourceRect, Rect.zero);
      expect(transform.destinationRect, Rect.zero);
      expect(transform.mapNormalized(0.5, 0.5), Offset.zero);
    });
  });
}
