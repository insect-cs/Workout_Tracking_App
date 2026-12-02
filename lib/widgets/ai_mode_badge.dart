import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../ai/ai_mode.dart';
import '../theme/app_colors.dart';

/// A small badge that shows the current AI mode used for generation.
/// Placed overlay-style on top of result screens.
class AiModeBadge extends StatelessWidget {
  const AiModeBadge({super.key, this.mode, this.modelName});

  final AiMode? mode;
  final String? modelName;

  @override
  Widget build(BuildContext context) {
    final resolvedMode = mode ?? AiModeController.instance.mode;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final label = resolvedMode == AiMode.api
        ? 'API · Gemini'
        : 'LOCAL · ${modelName ?? 'Local Model'}';
    final color = resolvedMode == AiMode.api
        ? AppColors.primaryOrange
        : AppColors.emerald;

    final textStyle = GoogleFonts.spaceGrotesk(
      fontSize: 10,
      fontWeight: FontWeight.w600,
      color: AppColors.onBackground,
    );

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.9 : 0.7),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              resolvedMode == AiMode.api ? Icons.api : Icons.local_activity,
              size: 14,
              color: AppColors.onBackground,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                style: textStyle.copyWith(color: AppColors.onBackground),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
