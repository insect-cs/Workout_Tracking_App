import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_colors.dart';

/// Genders supported by the fitness avatar set.
enum FitnessAvatarGender { male, female }

/// One avatar style in the fitness avatar catalog.
///
/// Every style belongs to exactly one [gender] and carries its own icon plus
/// gradient so the picker can offer several distinct avatars per gender.
@immutable
class FitnessAvatarOption {
  const FitnessAvatarOption({
    required this.id,
    required this.gender,
    required this.icon,
    required this.colors,
  });

  /// Stable persisted identifier (e.g. `male-man`, `female-woman`).
  final String id;

  /// Which gender's avatar set this style belongs to.
  final FitnessAvatarGender gender;

  /// Silhouette drawn inside the disc.
  final IconData icon;

  /// Gradient of the disc, kept inside the app's peach/orange family.
  final List<Color> colors;
}

/// The complete avatar catalog: several selectable styles per gender.
///
/// The first entry of each gender is its default, shown straight after the
/// gender is picked during registration.
final List<FitnessAvatarOption> fitnessAvatarOptions = <FitnessAvatarOption>[
  // --- Male avatars -------------------------------------------------------
  const FitnessAvatarOption(
    id: 'male-man',
    gender: FitnessAvatarGender.male,
    icon: Icons.man,
    colors: [Color(0xFFFF6B00), Color(0xFFFF9E4A)],
  ),
  const FitnessAvatarOption(
    id: 'male-weights',
    gender: FitnessAvatarGender.male,
    icon: Icons.fitness_center,
    colors: [Color(0xFFE8590C), Color(0xFFFFA64D)],
  ),
  const FitnessAvatarOption(
    id: 'male-martial',
    gender: FitnessAvatarGender.male,
    icon: Icons.sports_martial_arts,
    colors: [Color(0xFFD9480F), Color(0xFFFF9E4A)],
  ),
  const FitnessAvatarOption(
    id: 'male-run',
    gender: FitnessAvatarGender.male,
    icon: Icons.directions_run,
    colors: [Color(0xFFB7470A), Color(0xFFFFB27A)],
  ),
  // --- Female avatars -----------------------------------------------------
  const FitnessAvatarOption(
    id: 'female-woman',
    gender: FitnessAvatarGender.female,
    icon: Icons.woman,
    colors: [Color(0xFFFF6B00), Color(0xFFFF9E4A)],
  ),
  const FitnessAvatarOption(
    id: 'female-yoga',
    gender: FitnessAvatarGender.female,
    icon: Icons.self_improvement,
    colors: [Color(0xFFE8590C), Color(0xFFFFB27A)],
  ),
  const FitnessAvatarOption(
    id: 'female-gym',
    gender: FitnessAvatarGender.female,
    icon: Icons.sports_gymnastics,
    colors: [Color(0xFFD9480F), Color(0xFFFF9E4A)],
  ),
  const FitnessAvatarOption(
    id: 'female-pool',
    gender: FitnessAvatarGender.female,
    icon: Icons.pool,
    colors: [Color(0xFFB7470A), Color(0xFFFFA64D)],
  ),
];

/// All avatar styles available for one gender (the first is the default).
List<FitnessAvatarOption> avatarsFor(FitnessAvatarGender gender) =>
    fitnessAvatarOptions.where((option) => option.gender == gender).toList();

/// The default avatar for a gender: what the user sees the moment they pick
/// Male or Female during registration.
FitnessAvatarOption defaultAvatarFor(FitnessAvatarGender gender) =>
    avatarsFor(gender).first;

/// Resolves a persisted [avatarId] against [gender] into a concrete style.
///
/// Unknown, empty or mismatched ids fall back to the gender default, and the
/// legacy `fitness_male` / `fitness_female` records written before the
/// catalog existed still resolve to the old defaults.
FitnessAvatarOption resolveAvatar({
  String? avatarId,
  FitnessAvatarGender? gender,
}) {
  final id = (avatarId ?? '').trim();
  FitnessAvatarGender effectiveGender() {
    if (gender != null) return gender;
    if (id == 'fitness_female' || id.startsWith('female-')) {
      return FitnessAvatarGender.female;
    }
    return FitnessAvatarGender.male;
  }

  if (id.isNotEmpty) {
    // Exact, gender-consistent match.
    for (final option in fitnessAvatarOptions) {
      if (option.id == id && (gender == null || option.gender == gender)) {
        return option;
      }
    }
    // Legacy ids written before the catalog existed.
    if (id == 'fitness_male') {
      return defaultAvatarFor(FitnessAvatarGender.male);
    }
    if (id == 'fitness_female') {
      return defaultAvatarFor(FitnessAvatarGender.female);
    }
  }
  return defaultAvatarFor(effectiveGender());
}

/// Reusable animated fitness avatar.
///
/// Shared between the new-user onboarding flow, the Home greeting and the
/// profile settings panel. Renders a gradient disc with a gender-specific
/// silhouette icon and a soft pulse ring. The animation runs on a plain
/// [AnimationController] (no external animation package, no network assets),
/// keeping it lightweight; when [animate] is false the controller settles and
/// the avatar renders as a static disc.
class FitnessAvatar extends StatefulWidget {
  const FitnessAvatar({
    super.key,
    this.gender = FitnessAvatarGender.male,
    this.avatarId,
    this.size = 96,
    this.animate = true,
  });

  /// Avatar gender: selects which set of styles the avatar may come from.
  final FitnessAvatarGender gender;

  /// Selected catalog id. When null (or unknown) the default avatar of
  /// [gender] is rendered.
  final String? avatarId;

  /// Diameter of the avatar disc.
  final double size;

  /// Whether the pulse animation should run.
  final bool animate;

  @override
  State<FitnessAvatar> createState() => _FitnessAvatarState();
}

class _FitnessAvatarState extends State<FitnessAvatar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _pulse;

  /// Resolved style for the current widget configuration.
  FitnessAvatarOption get _option =>
      resolveAvatar(avatarId: widget.avatarId, gender: widget.gender);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _pulse = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
    if (widget.animate) {
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(covariant FitnessAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate) {
      // Static fallback: freeze the pulse instead of keeping a ticker alive.
      _controller.stop();
      return;
    }
    // Only re-run the entrance pulse when the avatar actually changes (a new
    // style or gender, or animation switched on). Plain parent rebuilds must
    // never restart the ticker.
    final changed = resolveAvatar(
          avatarId: oldWidget.avatarId,
          gender: oldWidget.gender,
        ).id !=
        _option.id;
    if (!oldWidget.animate || changed) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final option = _option;
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: option.colors,
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
        ),
      ),
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) {
          // Static fallback when animation is stopped / not animating.
          final scale =
              1.0 + (widget.animate ? 0.08 * (1.0 - _pulse.value) : 0.0);
          return Transform.scale(
            scale: scale,
            child: Center(
              child: Icon(
                option.icon,
                size: widget.size * 0.42,
                color: AppColors.onPrimary,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Selectable gender tile that drives the [FitnessAvatar] preview.
///
/// Shared between the new-user onboarding step and the Home profile settings
/// panel so both render identical selectable options that update the avatar
/// preview immediately on selection.
class FitnessGenderOption extends StatelessWidget {
  const FitnessGenderOption({
    super.key,
    required this.optionKey,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final Key optionKey;
  final IconData icon;
  final String label;
  final bool selected;

  /// A selectable gender tile: tapping it updates the [FitnessAvatar] preview
  /// immediately. [onSelected] is null while the option is disabled.
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: optionKey,
          onTap: onSelected,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: selected ? AppColors.orangeSoft : AppColors.cardSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? AppColors.orangeBorder : AppColors.border,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  color: selected ? AppColors.primaryOrange : AppColors.textSlate,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Text(
                  label,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: selected ? AppColors.textWhite : AppColors.textSlate,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Row of every avatar available for [gender]; tapping one selects it.
///
/// Used by the profile settings panel so the user can change their avatar
/// without leaving Home. Selection only touches the draft profile; nothing is
/// persisted until *Save Changes*. Keys are `avatar-<id>`.
class FitnessAvatarPicker extends StatelessWidget {
  const FitnessAvatarPicker({
    super.key,
    required this.gender,
    required this.selectedAvatarId,
    required this.onSelected,
    this.enabled = true,
  });

  /// Gender whose avatar set is shown (switching gender swaps the row).
  final FitnessAvatarGender gender;

  /// Currently selected catalog id, highlighted in the row.
  final String selectedAvatarId;

  /// Called with the chosen catalog id. Null while disabled.
  final ValueChanged<String>? onSelected;

  /// False while a save is in flight.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final options = avatarsFor(gender);
    final selectedId = resolveAvatar(
      avatarId: selectedAvatarId,
      gender: gender,
    ).id;
    final ValueChanged<String>? select = enabled ? onSelected : null;

    return Wrap(
      spacing: 12,
      runSpacing: 10,
      alignment: WrapAlignment.center,
      children: [
        for (final option in options)
          Semantics(
            button: true,
            selected: option.id == selectedId,
            label: 'Avatar ${option.id}',
            child: InkWell(
              key: Key('avatar-${option.id}'),
              onTap: select == null ? null : () => select(option.id),
              borderRadius: BorderRadius.circular(30),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: option.id == selectedId
                        ? AppColors.primaryOrange
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: FitnessAvatar(
                  gender: option.gender,
                  avatarId: option.id,
                  size: 46,
                  animate: false,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
