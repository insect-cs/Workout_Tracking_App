import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_colors.dart';
import '../theme/app_hero_tags.dart';
import '../theme/theme_controller.dart';
import '../state/session_state.dart';
import '../state/workout_state.dart';
import '../models/workout_models.dart';
import '../agent/tui_execution.dart';
import '../widgets/fitness_avatar.dart';
import '../widgets/profile_settings_panel.dart';

class HomeScreen extends StatefulWidget {
  final WorkoutState state;
  final Function(int) onTabChange;
  final Function(String?) onNavigateToInput;
  final VoidCallback onOpenDiet;
  final VoidCallback onOpenKeys;
  final VoidCallback? onOpenAgent;
  final VoidCallback? onOpenLocalModel;
  final VoidCallback? onOpenTui;
  final VoidCallback? onSignOut;

  /// Fires whenever the shell switches bottom navigation tabs, so an open
  /// profile settings panel can collapse itself immediately.
  final Listenable? tabSwitch;

  const HomeScreen({
    super.key,
    required this.state,
    required this.onTabChange,
    required this.onNavigateToInput,
    required this.onOpenDiet,
    required this.onOpenKeys,
    this.onOpenAgent,
    this.onSignOut,
    this.onOpenLocalModel,
    this.onOpenTui,
    this.tabSwitch,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _searchQuery = '';
  String _selectedCategory = 'All';
  final TextEditingController _searchController = TextEditingController();

  // Profile settings panel state: the draft itself lives inside
  // ProfileSettingsPanel; Home only tracks whether it is open and how far the
  // WT icon has rotated.
  bool _profileOpen = false;
  double _wtTurns = 0;

  /// Key and measured height of the Home header: the floating profile panel is
  /// anchored directly below it.
  final GlobalKey _headerKey = GlobalKey();
  double _homeHeaderHeight = 64;

  final List<String> _categories = [
    'All',
    'Chest',
    'Back',
    'Legs',
    'Shoulders',
    'Arms',
    'Core',
    'Cardio',
  ];

  @override
  void initState() {
    super.initState();
    widget.tabSwitch?.addListener(_handleTabSwitch);
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabSwitch != widget.tabSwitch) {
      oldWidget.tabSwitch?.removeListener(_handleTabSwitch);
      widget.tabSwitch?.addListener(_handleTabSwitch);
    }
  }

  /// Another bottom navigation tab was selected: collapse the panel so it can
  /// never cover the new tab's content (temporary edits are discarded).
  void _handleTabSwitch() {
    if (_profileOpen) setState(() => _profileOpen = false);
  }

  @override
  void dispose() {
    widget.tabSwitch?.removeListener(_handleTabSwitch);
    _searchController.dispose();
    super.dispose();
  }

  /// Re-reads the header height after layout so the panel always sits exactly
  /// below it, even after a theme, text-scale or window-size change.
  void _measureHeader() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _headerKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      if ((box.size.height - _homeHeaderHeight).abs() > 0.5) {
        setState(() => _homeHeaderHeight = box.size.height);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // Filter exercises
    final filteredExercises = widget.state.exerciseCatalog.where((ex) {
      final matchesQuery =
          _searchQuery.isEmpty ||
          ex.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          ex.target.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesCat =
          _selectedCategory == 'All' ||
          ex.category.toLowerCase() == _selectedCategory.toLowerCase();
      return matchesQuery && matchesCat;
    }).toList();

    _measureHeader();

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Stack(
          children: [
            // Home content: header + scrollable catalog, rendered behind the
            // floating frosted-glass profile panel so it stays recognizable.
            Positioned.fill(
              child: _buildHomeContent(context, filteredExercises),
            ),

            // Floating profile settings panel, anchored right below the header
            // and capped to the same 430px content width as the rest of Home.
            Positioned(
              top: _homeHeaderHeight,
              left: 0,
              right: 0,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 430),
                  child: _buildProfilePanel(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The familiar Home layout: app header plus the scrollable exercise catalog.
  Widget _buildHomeContent(BuildContext context, List<ExerciseModel> exercises) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Column(
          children: [
            // Header
            _buildHeader(context),

            // Scrollable Content
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                children: [
                  // Section 1: Greeting & Stats
                  _buildGreetingSection(),
                  const SizedBox(height: 16),

                  // Section 2: Search Bar
                  _buildSearchBar(),
                  const SizedBox(height: 14),

                  // Section 3: Category Pills
                  _buildCategoryChips(),
                  const SizedBox(height: 16),

                  // Section 4: AI Workout Generator Callout Card
                  _buildAICalloutCard(),
                  const SizedBox(height: 14),

                  // Section 4a: AI Agent chat entry
                  _buildAgentCalloutCard(),
                  const SizedBox(height: 14),

                  // Section 4b: Diet planner entry
                  _buildDietCalloutCard(),
                  const SizedBox(height: 14),

                  // Section 4c: Local model entry
                  _buildLocalModelCalloutCard(),
                  const SizedBox(height: 14),

                  // Section 4d: AI key management entry
                  _buildKeysCalloutCard(),
                  const SizedBox(height: 14),

                  // Section 4e: Live tool-execution monitor
                  _buildTuiCalloutCard(),
                  const SizedBox(height: 20),

                  // Section 5: Categorized Exercise Library
                  _buildExerciseSectionHeader(exercises.length),
                  const SizedBox(height: 12),

                  ...exercises.map(_buildExerciseCard),

                  const SizedBox(height: 32),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      key: _headerKey,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Classic WT logo with status ring - the toggle that opens and
          // closes the floating profile settings panel (rotates 360 degrees).
          Semantics(
            button: true,
            label: 'Profile settings',
            child: InkWell(
              key: const Key('profile-avatar-toggle'),
              onTap: _toggleProfilePanel,
              borderRadius: BorderRadius.circular(40),
              child: AnimatedRotation(
                turns: _wtTurns,
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOut,
                child: Stack(
                  children: [
                    Container(
                      key: const Key('header-avatar'),
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            AppColors.primaryOrange,
                            AppColors.primaryOrange.withValues(alpha: 0.75),
                          ],
                          begin: Alignment.bottomLeft,
                          end: Alignment.topRight,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'WT',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                          color: AppColors.onPrimary,
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: AppColors.primaryOrange,
                          shape: BoxShape.circle,
                          border: Border.all(color: AppColors.surface, width: 2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // App title. Palette selection now lives on the login gate, so the
          // Home header only shows the brand and the theme toggle.
          Flexible(
            child: Text(
              'WORKOUT TRACKING',
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
                color: AppColors.textWhite,
              ),
            ),
          ),

          // Light / dark theme toggle
          IconButton(
            onPressed: ThemeController.toggle,
            tooltip: ThemeController.isDark
                ? 'Switch to light mode'
                : 'Switch to dark mode',
            icon: Icon(
              ThemeController.isDark ? Icons.light_mode : Icons.dark_mode,
              color: AppColors.primaryOrange,
            ),
          ),

          // Bookmark link to Saved tab
          InkWell(
            onTap: () => widget.onTabChange(4),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.surfaceLow,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Icon(
                Icons.bookmark_border,
                color: AppColors.textLight,
                size: 20,
              ),
            ),
          ),

          // Sign out returns to the login gate but keeps the session on disk
          // until the delete icon there is used. Styled from the active palette
          // like the other header actions instead of a fixed red.
          if (widget.onSignOut != null)
            IconButton(
              onPressed: widget.onSignOut,
              tooltip: 'Sign out',
              icon: Icon(Icons.logout, color: AppColors.textLight, size: 20),
            ),
        ],
      ),
    );
  }

  /// Taps on the circular WT avatar: rotates the icon through 360 degrees and
  /// either expands the profile settings panel or collapses it again.
  ///
  /// Collapsing here (and via Cancel or a tab switch) discards the draft: the
  /// panel re-seeds itself from the saved profile the next time it opens.
  void _toggleProfilePanel() {
    setState(() {
      _profileOpen = !_profileOpen;
      // 0 -> 1 turns while opening (a full 360°), back to 0 when collapsing.
      _wtTurns = _profileOpen ? 1.0 : 0.0;
    });
  }

  /// Collapses the panel without saving, discarding every draft edit and
  /// winding the WT rotation back so the next open animates again.
  void _closeProfilePanel() {
    if (!_profileOpen) return;
    setState(() {
      _profileOpen = false;
      _wtTurns = 0;
    });
  }

  /// Persists the draft through the existing encrypted Hive CE [LocalStore].
  /// The panel only closes when this reports success.
  Future<bool> _persistProfile(ProfileData draft) =>
      SessionState.updateProfile(
        name: draft.name,
        gender: draft.gender,
        avatarId: draft.avatarId,
      );

  /// Floating frosted-glass profile settings panel anchored below the header.
  ///
  /// The panel widget owns its draft profile, the [AnimatedSlide] +
  /// [AnimatedOpacity] entrance/exit and the [AnimatedSize] expansion, so Home
  /// edits (search, chips) never rebuild it and panel edits never rebuild the
  /// catalog behind it.
  Widget _buildProfilePanel() {
    return ProfileSettingsPanel(
      open: _profileOpen,
      savedProfile: SessionState.savedProfile,
      onSave: _persistProfile,
      onClose: _closeProfilePanel,
    );
  }

  Widget _buildGreetingSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Saved profile row: the persisted avatar + greeting. Rebuilds only
        // when the name, gender or avatar actually changes.
        ListenableBuilder(
          listenable: Listenable.merge([
            SessionState.displayName,
            SessionState.gender,
            SessionState.avatarId,
          ]),
          builder: (context, _) {
            final gender =
                SessionState.gender.value ?? FitnessAvatarGender.male;
            final displayName = SessionState.displayName.value;
            return Row(
              children: [
                FitnessAvatar(
                  key: const Key('home-avatar'),
                  gender: gender,
                  avatarId: SessionState.avatarId.value,
                  size: 28,
                  animate: false,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    displayName.trim().isEmpty
                        ? 'WELCOME BACK, ATHLETE'
                        : 'WELCOME BACK, ${displayName.trim().toUpperCase()}',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.5,
                      color: AppColors.textSlate,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 2),
        Text(
          'Exercise Catalog',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.5,
            color: AppColors.textWhite,
          ),
        ),
        const SizedBox(height: 8),
        // Streak Badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.orangeSoft,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.orangeBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.local_fire_department,
                color: AppColors.primaryOrange,
                size: 16,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '4 Workouts this week',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryOrange,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.primaryOrange,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'On streak',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.textSlate,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchBar() {
    return Row(
      children: [
        Expanded(
          child: SearchBar(
            controller: _searchController,
            hintText: 'Search exercises (e.g. Bench, Squat)...',
            onChanged: (value) => setState(() => _searchQuery = value),
            leading: const Padding(
              padding: EdgeInsets.only(left: 12),
              child: Icon(Icons.search, size: 22),
            ),
            trailing: _searchQuery.isEmpty
                ? const []
                : [
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: 'Clear search',
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    ),
                  ],
            elevation: WidgetStateProperty.all(0),
            backgroundColor: WidgetStateProperty.all(AppColors.surfaceLow),
            surfaceTintColor: WidgetStateProperty.all(Colors.transparent),
            shape: WidgetStateProperty.all(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: AppColors.border),
              ),
            ),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 8),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filledTonal(
          icon: const Icon(Icons.tune, size: 20),
          tooltip: 'Reset filters',
          onPressed: () {
            setState(() {
              _selectedCategory = 'All';
              _searchQuery = '';
              _searchController.clear();
            });
          },
        ),
      ],
    );
  }

  Widget _buildCategoryChips() {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _categories.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final cat = _categories[index];
          return FilterChip(
            label: Text(
              cat.toUpperCase(),
              style: GoogleFonts.spaceGrotesk(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.8,
              ),
            ),
            selected: cat == _selectedCategory,
            showCheckmark: false,
            onSelected: (_) => setState(() => _selectedCategory = cat),
          );
        },
      ),
    );
  }

  Widget _buildAICalloutCard() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.cardInset, AppColors.surfaceLow],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.orangeBorder),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.orangeSoft,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.orangeBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Hero(
                        tag: AppHeroTags.aiGenerator,
                        child: Icon(
                          Icons.auto_awesome,
                          color: AppColors.primaryOrange,
                          size: 14,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'SMART GENERATOR',
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primaryOrange,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  'Screen 2 Flow',
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textSlate,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Create AI Workout',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: AppColors.textWhite,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Custom routine calibrated with step-by-step instructions in seconds.',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppColors.textSlate,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              onPressed: () => widget.onNavigateToInput(null),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      'Go to Workout Generator',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.arrow_forward, size: 18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAgentCalloutCard() {
    return InkWell(
      onTap: widget.onOpenAgent,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [AppColors.orangeSoft, AppColors.cardSurface],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.orangeBorder),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: AppColors.primaryOrange,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                Icons.smart_toy_outlined,
                color: AppColors.onPrimary,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AI Agent mode',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                      color: AppColors.primaryOrange,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Chat to save workouts, edit meals & ask your KB',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSlate,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 16, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildDietCalloutCard() {
    return InkWell(
      onTap: widget.onOpenDiet,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.cardSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.orangeBorder),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.orangeSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.restaurant_menu,
                color: AppColors.primaryOrange,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'DIET PLANNER',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                      color: AppColors.primaryOrange,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Track food, calories & water by hour',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSlate,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 16, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildLocalModelCalloutCard() {
    return InkWell(
      onTap: widget.onOpenLocalModel,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.cardSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.emeraldBorder),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.emeraldSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.local_activity_outlined,
                color: AppColors.emerald,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'LOCAL MODE',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                      color: AppColors.emerald,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Run AI generation fully on-device',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSlate,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 16, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildKeysCalloutCard() {
    return InkWell(
      onTap: widget.onOpenKeys,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.cardSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.surfaceHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.key_outlined,
                color: AppColors.primaryOrange,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'KEYS',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                      color: AppColors.primaryOrange,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Manage AI keys & active endpoint',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSlate,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 16, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildTuiCalloutCard() {
    return InkWell(
      onTap: widget.onOpenTui,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.cardSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.orangeBorder),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.orangeSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.terminal,
                color: AppColors.primaryOrange,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'TUI SETTINGS',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                      color: AppColors.primaryOrange,
                    ),
                  ),
                  const SizedBox(height: 3),
                  AnimatedBuilder(
                    animation: TuiExecutionMonitor.instance,
                    builder: (context, _) {
                      final active = TuiExecutionMonitor.instance.activeRecords.length;
                      return Text(
                        active > 0
                            ? 'Live runtime · $active execution(s) active'
                            : 'Live tool execution monitor & history',
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: active > 0
                              ? AppColors.emerald
                              : AppColors.textSlate,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios, size: 16, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildExerciseSectionHeader(int count) {
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  'Categorized Exercises',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textWhite,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  '$count Exercises',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textSlate,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildExerciseCard(ExerciseModel ex) {
    Color diffColor;
    if (ex.difficulty.toLowerCase().contains('intermediate')) {
      diffColor = AppColors.amber;
    } else if (ex.difficulty.toLowerCase().contains('advanced') ||
        ex.difficulty.toLowerCase().contains('high')) {
      diffColor = AppColors.rose;
    } else {
      diffColor = AppColors.emerald;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceHigh,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            ex.category,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryOrange,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceHigh,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: diffColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                ex.difficulty,
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 10,
                                  color: AppColors.textSlate,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Hero(
                      tag: AppHeroTags.exercise(ex.name),
                      child: Text(
                        ex.name,
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textWhite,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Target: ${ex.target}',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.textSlate,
                      ),
                    ),
                  ],
                ),
              ),
              // Plus Button
              InkWell(
                onTap: () {
                  widget.onNavigateToInput(ex.name);
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.cardInset,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Icon(
                    Icons.add,
                    color: AppColors.primaryOrange,
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.only(top: 8),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Color(0x2620293A))),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Row(
                    children: [
                      Icon(
                        Icons.repeat,
                        color: AppColors.primaryOrange,
                        size: 14,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${ex.sets} • ${ex.reps}',
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textWhite,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: Text(
                    'PR: ${ex.pr}',
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSlate,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
