import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../state/navigation_preferences.dart';
import '../state/session_state.dart';
import '../theme/app_colors.dart';
import 'fitness_avatar.dart';

/// Floating frosted-glass Profile Settings panel (the WT avatar dropdown).
///
/// The panel owns the **draft** profile while it is open:
///
/// * every open re-seeds the draft from [savedProfile] (the **saved** profile),
/// * username and gender edits touch only the draft and its avatar preview,
/// * *Save Changes* validates the draft and hands it to [onSave]; the panel
///   collapses only after [onSave] reports a successful persistence,
/// * closing (Cancel, WT toggle, tab switch) simply drops the draft.
///
/// The frosted surface is a genuine [ImageFilter.blur] over the Home content
/// behind it with a translucent dark-brown 55% background, rounded corners and
/// a peach border — never an opaque layer, dialog or separate page.
class ProfileSettingsPanel extends StatefulWidget {
  const ProfileSettingsPanel({
    super.key,
    required this.open,
    required this.savedProfile,
    required this.onSave,
    required this.onClose,
    this.maxHeight = 560,
  });

  /// Whether the panel is expanded (drives the entrance/exit animations).
  final bool open;

  /// Last successfully saved profile; the draft is seeded from it on open.
  final ProfileData savedProfile;

  /// Persists the draft. Returns true only on a successful write.
  final Future<bool> Function(ProfileData draft) onSave;

  /// Collapses the panel, discarding any unsaved draft.
  final VoidCallback onClose;

  /// Maximum height supplied by Home so the panel never covers the bottom
  /// navigation. Defaults to a comfortable height on large screens.
  final double maxHeight;

  @override
  State<ProfileSettingsPanel> createState() => _ProfileSettingsPanelState();
}

class _ProfileSettingsPanelState extends State<ProfileSettingsPanel> {
  late ProfileData _draft;
  final TextEditingController _nameController = TextEditingController();
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _seedFromSaved();
  }

  @override
  void didUpdateWidget(covariant ProfileSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Opening the panel always rebuilds the draft from the saved profile, so
    // unsaved edits from an earlier session can never leak back in. A changed
    // saved profile (our own successful save) re-seeds it too.
    final opening = widget.open && !oldWidget.open;
    final savedChanged = oldWidget.savedProfile != widget.savedProfile;
    if (opening || (widget.open && savedChanged)) {
      _seedFromSaved();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  /// Copies the saved profile into the draft (and resets validation state).
  void _seedFromSaved() {
    _draft = widget.savedProfile;
    _nameController.text = _draft.name;
    _saving = false;
    _saveError = null;
  }

  /// Trimmed draft username; the text field owns the raw text.
  String get _draftName => _nameController.text.trim();

  /// Username and gender are both mandatory before Save Changes is enabled.
  bool get _valid => _draftName.isNotEmpty && _draft.gender != null;

  /// Gender edits only the draft (and therefore only the avatar preview).
  /// Switching gender resets the draft avatar to that gender's default; the
  /// previous gender's avatar can never leak across.
  void _setGender(FitnessAvatarGender gender) {
    setState(() {
      _draft = ProfileData(
        name: _nameController.text,
        gender: gender,
        avatarId: defaultAvatarFor(gender).id,
      );
    });
  }

  /// Avatar edits only the draft (and therefore only the preview).
  void _setAvatar(String avatarId) {
    setState(() {
      _draft = ProfileData(
        name: _nameController.text,
        gender: _draft.gender,
        avatarId: avatarId,
      );
    });
  }

  /// Username edits only the draft.
  void _onNameChanged(String value) {
    setState(() {
      _draft = ProfileData(
        name: value,
        gender: _draft.gender,
        avatarId: _draft.avatarId,
      );
      _saveError = null;
    });
  }

  /// Validates the draft and persists it; the panel closes only after a
  /// successful write so a failed save keeps the user's edits on screen.
  Future<void> _save() async {
    if (_saving) return;
    if (!_valid) {
      setState(() {
        _saveError = _draftName.isEmpty
            ? 'Username is required.'
            : 'Pick a gender before saving.';
      });
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final saved = await widget.onSave(
      ProfileData(
        name: _draftName,
        gender: _draft.gender,
        avatarId: _draft.avatar.id,
      ),
    );
    if (!mounted) return;
    if (saved) {
      widget.onClose();
    } else {
      setState(() {
        _saving = false;
        _saveError = 'Could not save your profile. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: widget.open ? 1 : 0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
      // Slide fully off-screen (by its own height) while collapsed.
      child: AnimatedSlide(
        offset: widget.open ? Offset.zero : const Offset(0, -1),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        child: AnimatedSize(
          alignment: Alignment.topCenter,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          child: widget.open ? _buildContent() : const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _buildContent() {
    final previewGender =
        _draft.gender ?? widget.savedProfile.gender ?? FitnessAvatarGender.male;

    return ConstrainedBox(
      // Home passes the space left under its header, so the extra
      // Customisation row can never cover the bottom navigation.
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
        decoration: BoxDecoration(
          color: AppColors.background.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppColors.primaryOrange.withValues(alpha: 0.45),
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x55000000),
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Profile Settings',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.4,
                            color: AppColors.textWhite,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('profile-cancel-icon'),
                        tooltip: 'Cancel',
                        onPressed: widget.onClose,
                        icon: Icon(
                          Icons.close,
                          size: 20,
                          color: AppColors.textSlate,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  FitnessAvatar(
                    key: const Key('profile-avatar-preview'),
                    gender: previewGender,
                    avatarId: _draft.avatarId,
                    size: 70,
                    animate: true,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('profile-name-field'),
                    controller: _nameController,
                    enabled: !_saving,
                    textCapitalization: TextCapitalization.words,
                    onChanged: _onNameChanged,
                    decoration: InputDecoration(
                      labelText: 'Username',
                      hintText: 'Your name',
                      isDense: true,
                      errorText: _draftName.isEmpty
                          ? 'Username is required.'
                          : null,
                    ),
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      color: AppColors.textWhite,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FitnessGenderOption(
                          optionKey: const Key('profile-gender-male'),
                          icon: Icons.man,
                          label: 'Male',
                          selected: previewGender == FitnessAvatarGender.male,
                          onSelected: _saving
                              ? null
                              : () => _setGender(FitnessAvatarGender.male),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FitnessGenderOption(
                          optionKey: const Key('profile-gender-female'),
                          icon: Icons.woman,
                          label: 'Female',
                          selected:
                              previewGender == FitnessAvatarGender.female,
                          onSelected: _saving
                              ? null
                              : () => _setGender(FitnessAvatarGender.female),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Avatar picker: every style of the selected gender; only
                  // touches the draft until Save Changes is pressed.
                  Text(
                    'CHOOSE AVATAR',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2,
                      color: AppColors.textSlate,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FitnessAvatarPicker(
                    gender: previewGender,
                    selectedAvatarId: _draft.avatarId,
                    enabled: !_saving,
                    onSelected: _setAvatar,
                  ),
                  const SizedBox(height: 10),
                  _buildCustomisation(),
                  if (_saveError != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _saveError!,
                      key: const Key('profile-save-error'),
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.rose,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          key: const Key('profile-cancel'),
                          onPressed: _saving ? null : widget.onClose,
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          key: const Key('profile-save'),
                          onPressed: (_valid && !_saving) ? _save : null,
                          child: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('Save Changes'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Navigation style lives outside the profile draft: a tap applies and
  /// persists the choice immediately, while Cancel/Save only affect the
  /// username, gender and avatar above.
  Widget _buildCustomisation() {
    return ValueListenableBuilder<NavigationStyle>(
      valueListenable: NavigationPreferences.style,
      builder: (context, selectedStyle, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'CUSTOMISATION',
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
                color: AppColors.textSlate,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: NavigationStyleOption(
                    style: NavigationStyle.defaultStyle,
                    selected: selectedStyle.isDefault,
                    onSelected: () => NavigationPreferences.setStyle(
                      NavigationStyle.defaultStyle,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: NavigationStyleOption(
                    style: NavigationStyle.minimal,
                    selected: selectedStyle.isMinimal,
                    onSelected: () =>
                        NavigationPreferences.setStyle(NavigationStyle.minimal),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Compact selectable tile for a bottom-navigation style.
class NavigationStyleOption extends StatelessWidget {
  const NavigationStyleOption({
    super.key,
    required this.style,
    required this.selected,
    required this.onSelected,
  });

  final NavigationStyle style;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final icon = style.isDefault ? Icons.view_agenda : Icons.dashboard_outlined;
    return Semantics(
      key: Key('customisation-nav-${style.storageValue}'),
      button: true,
      selected: selected,
      label: '${style.label} navigation style',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('nav-style-${style.storageValue}'),
          onTap: onSelected,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? AppColors.orangeSoft : AppColors.cardSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? AppColors.orangeBorder : AppColors.border,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected
                      ? AppColors.primaryOrange
                      : AppColors.textSlate,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    style.label,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: selected
                          ? AppColors.textWhite
                          : AppColors.textSlate,
                    ),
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
