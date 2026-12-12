import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_colors.dart';
import '../theme/app_hero_tags.dart';
import '../theme/theme_controller.dart';
import '../state/diet_state.dart';
import '../state/session_state.dart';
import '../state/workout_state.dart';
import '../models/workout_models.dart';
import '../services/performance_grading_engine.dart';
import '../services/reminder_notification_service.dart';
import '../services/reminder_service.dart';
import '../services/motivational_quotes_service.dart';
import '../agent/tui_execution.dart';
import '../widgets/fitness_avatar.dart';
import '../widgets/profile_settings_panel.dart';
import '../widgets/motivational_quotes_menu.dart';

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

  // Reminders & Acceptance state (persisted through ReminderService).
  final Map<ReminderTopic, ReminderSettings> _reminderSettings = {
    for (final topic in ReminderTopic.values)
      topic: ReminderSettings(topic: topic),
  };
  final Map<ReminderTopic, MotivationalQuote> _reminderQuotes = {};
  PerformanceReport? _performanceReport;
  bool _gradesLoading = false;
  bool _remindersAcceptanceExpanded = false;
  String? _lastCheckedActivitySignature;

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
    DietState.instance.addListener(_refreshGradesFromRecords);
    widget.state.addListener(_refreshGradesFromRecords);
    unawaited(ReminderNotificationService.instance.initialize());
    unawaited(_loadReminderSettings());
    unawaited(_loadGradingData());
    _initReminderQuotes();
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabSwitch != widget.tabSwitch) {
      oldWidget.tabSwitch?.removeListener(_handleTabSwitch);
      widget.tabSwitch?.addListener(_handleTabSwitch);
    }
    if (oldWidget.state != widget.state) {
      oldWidget.state.removeListener(_refreshGradesFromRecords);
      widget.state.addListener(_refreshGradesFromRecords);
      _refreshGradesFromRecords();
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
    DietState.instance.removeListener(_refreshGradesFromRecords);
    widget.state.removeListener(_refreshGradesFromRecords);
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
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The shell's bottom bar is outside this widget, so cap the
            // floating panel to the space actually left under the Home header.
            final panelMaxHeight = (constraints.maxHeight - _homeHeaderHeight)
                .clamp(0.0, 560.0);
            return Stack(
              children: [
                // Home content: header + scrollable catalog, rendered behind
                // the frosted profile panel so it stays recognizable.
                Positioned.fill(
                  child: _buildHomeContent(context, filteredExercises),
                ),

                // Floating profile settings panel, anchored right below the
                // header and capped to the same 430px width as the rest of Home.
                Positioned(
                  top: _homeHeaderHeight,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 430),
                      child: _buildProfilePanel(panelMaxHeight),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The familiar Home layout: app header plus the scrollable exercise catalog.
  Widget _buildHomeContent(
    BuildContext context,
    List<ExerciseModel> exercises,
  ) {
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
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

                  // Section 4f: Reminders and Acceptance. Kept above the
                  // exercise library so reminders and grades are immediately
                  // discoverable without scrolling through the whole catalog.
                  _buildRemindersAndAcceptanceSection(),
                  const SizedBox(height: 24),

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
                          border: Border.all(
                            color: AppColors.surface,
                            width: 2,
                          ),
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
  Future<bool> _persistProfile(ProfileData draft) => SessionState.updateProfile(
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
  Widget _buildProfilePanel(double maxHeight) {
    return ProfileSettingsPanel(
      open: _profileOpen,
      savedProfile: SessionState.savedProfile,
      onSave: _persistProfile,
      onClose: _closeProfilePanel,
      maxHeight: maxHeight,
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
                      final active =
                          TuiExecutionMonitor.instance.activeRecords.length;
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

  ReminderSettings _settingsFor(ReminderTopic topic) =>
      _reminderSettings[topic] ?? ReminderSettings(topic: topic);

  Future<void> _loadReminderSettings() async {
    final loaded = await ReminderService.loadAll();
    if (!mounted) return;
    setState(() {
      for (final entry in loaded.entries) {
        _reminderSettings[entry.key] = entry.value;
      }
    });
  }

  Future<void> _setReminderEnabled(ReminderTopic topic, bool enabled) async {
    final current = _settingsFor(topic);
    final frequency = enabled && !current.frequency.isEnabled
        ? ReminderFrequency.daily
        : current.frequency;
    final updated = current.copyWith(
      enabled: enabled,
      frequency: enabled ? frequency : ReminderFrequency.off,
    );
    setState(() => _reminderSettings[topic] = updated);
    await ReminderService.save(updated);
    await ReminderNotificationService.instance.sync();
  }

  Future<void> _setReminderFrequency(
    ReminderTopic topic,
    ReminderFrequency? frequency,
  ) async {
    final updated = _settingsFor(topic)
        .copyWith(frequency: frequency ?? ReminderFrequency.off);
    setState(() => _reminderSettings[topic] = updated);
    await ReminderService.save(updated);
    await ReminderNotificationService.instance.sync();
  }

  /// Recomputes the daily/weekly/monthly/yearly acceptance grades from the
  /// current Diet Planner and Workout Logger records. Called on first load and
  /// whenever either store notifies, so the section stays accurate while the
  /// user is logging data elsewhere in the app.
  PerformanceReport _computePerformanceReport() {
    return PerformanceGradingEngine().evaluate(
      date: DateTime.now(),
      workoutLogs: widget.state.exerciseLogs,
    );
  }

  /// A stable snapshot of every saved diet and workout activity. Unlike a
  /// comparison of letter grades, this detects updates that leave the grade
  /// unchanged. It also captures corrected, added and removed records.
  String _activitySnapshot() {
    final dietDays = DietState.instance.daySnapshots
        .map(
          (item) => <String, dynamic>{
            'date': DietState.keyFor(item.date),
            'day': item.day.toJson(),
          },
        )
        .toList();
    final workouts = widget.state.exerciseLogs
        .map((log) => log.toJson())
        .toList();

    return jsonEncode(<String, dynamic>{
      'diet': dietDays,
      'workouts': workouts,
    });
  }

  Future<void> _loadGradingData() => _refreshGradingData(showStatus: false);

  /// Re-reads persisted and in-memory activity, recomputes every scope, and
  /// reports whether the source activities changed since the last check.
  Future<void> _refreshPerformanceGrades() =>
      _refreshGradingData(showStatus: true);

  Future<void> _refreshGradingData({required bool showStatus}) async {
    if (!mounted || _gradesLoading) return;

    final previouslyCheckedSnapshot = _lastCheckedActivitySignature;
    setState(() => _gradesLoading = true);
    try {
      await DietState.instance.ensureLoaded();
      final currentSnapshot = _activitySnapshot();
      final activityUpdated =
          previouslyCheckedSnapshot != null &&
          currentSnapshot != previouslyCheckedSnapshot;
      final report = _computePerformanceReport();
      if (!mounted) return;

      setState(() {
        _performanceReport = report;
        _lastCheckedActivitySignature = currentSnapshot;
      });

      if (showStatus) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            key: const Key('performance-refresh-status'),
            duration: const Duration(seconds: 4),
            content: Text(
              activityUpdated
                  ? 'Activity updated. Grades refreshed.'
                  : 'No activity updated. Grades refreshed.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _gradesLoading = false);
    }
  }

  void _refreshGradesFromRecords() {
    if (!mounted || _gradesLoading) return;
    setState(() => _performanceReport = _computePerformanceReport());
  }

  /// Picks one motivational quote per reminder topic (calorie, water and
  /// workout) for the push notifications.
  void _initReminderQuotes() {
    for (final topic in ReminderTopic.values) {
      _reminderQuotes[topic] = MotivationalQuotes.randomQuote(topic: topic);
    }
  }

  void _shuffleReminderQuote(ReminderTopic topic) {
    setState(() {
      _reminderQuotes[topic] = MotivationalQuotes.randomQuote(topic: topic);
    });
  }

  /// Live Diet Planner progress included in the notification copy.
  String? _reminderProgressText(ReminderTopic topic) {
    final report = _performanceReport;
    if (report == null) return null;
    PerformanceScopeResult? daily;
    for (final scope in report.scopes) {
      if (scope.scope == PerformanceScope.daily) {
        daily = scope;
        break;
      }
    }
    if (daily == null) return null;

    PerformanceMetricResult? metricFor(PerformanceMetric metric) {
      for (final result in daily!.metrics) {
        if (result.metric == metric) return result;
      }
      return null;
    }

    switch (topic) {
      case ReminderTopic.calorie:
        final result = metricFor(PerformanceMetric.dietCalories);
        if (result?.actual != null && result?.target != null) {
          return '${result!.actual} / ${result.target} kcal today';
        }
        return null;
      case ReminderTopic.water:
        final result = metricFor(PerformanceMetric.dietWater);
        if (result?.actual != null && result?.target != null) {
          final actual = (result!.actual! / 1000).toStringAsFixed(1);
          final target = (result.target! / 1000).toStringAsFixed(1);
          return '$actual / $target L today';
        }
        return null;
      case ReminderTopic.workout:
        final result = metricFor(PerformanceMetric.exercise);
        final count = result?.value ?? 0;
        return count == 0
            ? 'No workout logged today'
            : '$count workout(s) logged today';
    }
  }

  /// Shows an in-app preview of the push notification for [topic], using the
  /// topic's current random quote and live goal progress.
  void _previewReminder(ReminderTopic topic) {
    final settings = _settingsFor(topic);
    final quote =
        _reminderQuotes[topic] ?? MotivationalQuotes.randomQuote(topic: topic);
    final notification = ReminderService.buildNotification(
      topic: topic,
      frequency: settings.frequency.isEnabled
          ? settings.frequency
          : ReminderFrequency.daily,
      quote: quote,
      progress: _reminderProgressText(topic),
    );

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        key: Key('reminder-notification-${topic.name}'),
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.cardSurface,
        elevation: 10,
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        padding: const EdgeInsets.all(14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: AppColors.orangeBorder),
        ),
        duration: const Duration(seconds: 6),
        content: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.orangeSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.notifications_active,
                color: AppColors.primaryOrange,
                size: 19,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    notification.title,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textWhite,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    notification.body,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSlate,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'Dismiss',
          textColor: AppColors.primaryOrange,
          onPressed: messenger.hideCurrentSnackBar,
        ),
      ),
    );
  }

  Color _gradeColor(String grade) {
    switch (grade) {
      case 'A':
        return AppColors.emerald;
      case 'B':
        return AppColors.emerald.withValues(alpha: 0.85);
      case 'C':
        return AppColors.amber;
      case 'D':
        return AppColors.amber.withValues(alpha: 0.85);
      case 'E':
        return AppColors.rose.withValues(alpha: 0.85);
      case 'F':
        return AppColors.rose;
      default:
        return AppColors.textMuted;
    }
  }

  Widget _buildRemindersAndAcceptanceSection() {
    final activeCount = _reminderSettings.values
        .where((settings) => settings.enabled)
        .length;
    final overallGrade = _overallAcceptanceGrade();

    return Container(
      key: const Key('reminders-acceptance-section'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.orangeBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            label: 'Reminders and Acceptance',
            expanded: _remindersAcceptanceExpanded,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                key: const Key('reminders-acceptance-button'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(
                  () => _remindersAcceptanceExpanded =
                      !_remindersAcceptanceExpanded,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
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
                          Icons.notifications_active,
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
                              'REMINDERS & ACCEPTANCE',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.8,
                                color: AppColors.primaryOrange,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Push reminders for calorie, water & workout '
                              'goals, with a motivational quote each time.',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: AppColors.textSlate,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.orangeSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.orangeBorder),
                        ),
                        child: Text(
                          '$activeCount active',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primaryOrange,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _remindersAcceptanceExpanded
                            ? Icons.expand_less
                            : Icons.expand_more,
                        color: AppColors.textMuted,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          if (_remindersAcceptanceExpanded) ...[
            const SizedBox(height: 14),

            _buildReminderRow(
              topic: ReminderTopic.calorie,
              title: 'Calorie goal reminder',
              icon: Icons.local_fire_department,
              progress: _reminderProgressText(ReminderTopic.calorie),
            ),
            const SizedBox(height: 10),
            _buildReminderRow(
              topic: ReminderTopic.water,
              title: 'Water goal reminder',
              icon: Icons.water_drop,
              progress: _reminderProgressText(ReminderTopic.water),
            ),
            const SizedBox(height: 10),
            _buildReminderRow(
              topic: ReminderTopic.workout,
              title: 'Workout for the day',
              icon: Icons.fitness_center,
              progress: _reminderProgressText(ReminderTopic.workout),
            ),

            const SizedBox(height: 12),

            // Motivational quotes menu entry (local random + API fetch).
            _buildMotivationalQuotesMenuButton(),

            const SizedBox(height: 20),

            Divider(color: AppColors.border),
            const SizedBox(height: 12),

            // Grading system data from Diet Planner (daily/weekly/monthly/yearly)
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ACCEPTANCE - PERFORMANCE GRADES',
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
                        'Diet Planner calories, water & sleep, plus Workout '
                        'Logger sessions — graded daily, weekly, monthly and yearly.',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          color: AppColors.textSlate,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                if (overallGrade != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    key: const Key('overall-acceptance-grade'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _gradeColor(overallGrade).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _gradeColor(overallGrade)),
                    ),
                    child: Column(
                      children: [
                        Text(
                          'OVERALL',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 7,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.6,
                            color: AppColors.textSlate,
                          ),
                        ),
                        Text(
                          overallGrade,
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: _gradeColor(overallGrade),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                IconButton(
                  key: const Key('performance-refresh'),
                  tooltip: 'Refresh grades',
                  onPressed: _gradesLoading ? null : _refreshPerformanceGrades,
                  icon: _gradesLoading
                      ? const SizedBox(
                          height: 16,
                          width: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Revised thresholds: 91-100% = A, 81-90% = B, 71-80% = C, '
              '51-70% = D, 31-50% = E, 0-30% = F. Missing records show '
              '“$kNotRecorded”.',
              style: GoogleFonts.inter(
                fontSize: 10,
                color: AppColors.textMuted,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 12),

            if (_gradesLoading && _performanceReport == null)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else if (_performanceReport == null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No grading data available.',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              )
            else
              Column(
                children: _performanceReport!.scopes.map((scope) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _buildGradeScopeCard(scope),
                  );
                }).toList(),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildReminderRow({
    required ReminderTopic topic,
    required String title,
    required IconData icon,
    required String? progress,
  }) {
    final settings = _settingsFor(topic);
    final frequency = settings.frequency;
    final quote =
        _reminderQuotes[topic] ?? MotivationalQuotes.randomQuote(topic: topic);

    return Container(
      key: Key('reminder-row-${topic.name}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.orangeSoft,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: AppColors.primaryOrange, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textWhite,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      settings.enabled
                          ? '${frequency.label} reminder active'
                          : 'Reminder off · choose a frequency when enabled',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        color: settings.enabled
                            ? AppColors.emerald
                            : AppColors.textSlate,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                key: Key('reminder-toggle-${topic.name}'),
                value: settings.enabled,
                onChanged: (value) =>
                    unawaited(_setReminderEnabled(topic, value)),
                activeThumbColor: AppColors.primaryOrange,
              ),
            ],
          ),
          if (settings.enabled) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<ReminderFrequency>(
              key: Key('reminder-frequency-${topic.name}'),
              initialValue: frequency.isEnabled ? frequency : null,
              isExpanded: true,
              decoration: const InputDecoration(
                hintText: 'Notification frequency',
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
              ),
              items: [
                for (final option in ReminderFrequency.values)
                  if (option.isEnabled)
                    DropdownMenuItem(value: option, child: Text(option.label)),
              ],
              onChanged: (value) =>
                  unawaited(_setReminderFrequency(topic, value)),
            ),
          ],
          const SizedBox(height: 6),
          if (progress != null)
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 2),
              child: Text(
                progress,
                style: GoogleFonts.inter(
                  fontSize: 10,
                  color: AppColors.textSlate,
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '“${quote.text}”',
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    color: AppColors.textSlate,
                    fontStyle: FontStyle.italic,
                    height: 1.35,
                  ),
                ),
              ),
              IconButton(
                key: Key('reminder-quote-${topic.name}'),
                tooltip: 'New quote',
                visualDensity: VisualDensity.compact,
                onPressed: () => _shuffleReminderQuote(topic),
                icon: const Icon(Icons.shuffle, size: 16),
              ),
              IconButton(
                key: Key('reminder-preview-${topic.name}'),
                tooltip: 'Preview push notification',
                visualDensity: VisualDensity.compact,
                onPressed: () => _previewReminder(topic),
                icon: const Icon(Icons.notifications_none, size: 18),
              ),
            ],
          ),
          Text(
            'Preview shows the quote in the push notification.',
            style: GoogleFonts.inter(fontSize: 9, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  String _scopeLabel(PerformanceScope scope) {
    final name = scope.name;
    return '${name[0].toUpperCase()}${name.substring(1)}';
  }

  /// Overall grade for one scope. Metrics that are [kNotRecorded] are ignored
  /// so missing tracking data never drags the acceptance grade down.
  String? _scopeOverallGrade(PerformanceScopeResult scope) =>
      _averageGrade(scope.metrics.map((metric) => metric.grade));

  /// Overall acceptance grade across all four scopes (daily/yearly).
  String? _overallAcceptanceGrade() {
    final report = _performanceReport;
    if (report == null) return null;
    return _averageGrade(
      report.scopes
          .expand((scope) => scope.metrics)
          .map((metric) => metric.grade),
    );
  }

  String? _averageGrade(Iterable<String> grades) {
    var points = 0.0;
    var count = 0;
    for (final grade in grades) {
      final point = _gradePoint(grade);
      if (point == null) continue;
      points += point;
      count++;
    }
    if (count == 0) return null;
    final average = points / count;
    if (average >= 3.5) return 'A';
    if (average >= 2.5) return 'B';
    if (average >= 1.5) return 'C';
    if (average >= 0.75) return 'D';
    if (average > 0) return 'E';
    return 'F';
  }

  double? _gradePoint(String grade) {
    switch (grade) {
      case 'A':
        return 4;
      case 'B':
        return 3;
      case 'C':
        return 2;
      case 'D':
        return 1;
      case 'E':
        return 0.5;
      case 'F':
        return 0;
      default:
        return null; // Not Recorded
    }
  }

  Widget _buildGradeBadge(String grade) {
    final color = _gradeColor(grade);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.8)),
      ),
      child: Text(
        grade,
        maxLines: 1,
        style: GoogleFonts.spaceGrotesk(
          fontSize: grade == kNotRecorded ? 8.5 : 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  Widget _buildGradeScopeCard(PerformanceScopeResult scope) {
    final byMetric = <PerformanceMetric, PerformanceMetricResult>{
      for (final metric in scope.metrics) metric.metric: metric,
    };
    final overall = _scopeOverallGrade(scope);
    return Container(
      key: Key('performance-scope-${scope.scope.name}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _scopeLabel(scope.scope),
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textWhite,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (overall != null) ...[
                Text(
                  'OVERALL',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 8,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                    color: AppColors.textSlate,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              _buildGradeBadge(overall ?? kNotRecorded),
            ],
          ),
          const SizedBox(height: 8),
          for (final metric in PerformanceMetric.values)
            if (byMetric[metric] != null) _buildMetricRow(byMetric[metric]!),
        ],
      ),
    );
  }

  Widget _buildMetricRow(PerformanceMetricResult result) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(
            _metricIcon(result.metric),
            size: 14,
            color: AppColors.textSlate,
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 54,
            child: Text(
              _metricLabel(result.metric),
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: AppColors.textWhite,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              _metricDetailText(result),
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 10,
                color: AppColors.textSlate,
              ),
            ),
          ),
          const SizedBox(width: 6),
          _buildGradeBadge(result.grade),
        ],
      ),
    );
  }

  /// Actual value, target and achievement percentage for each metric
  /// (Phase 4: show actual values, targets, percentages and letter grades).
  String _metricDetailText(PerformanceMetricResult result) {
    switch (result.metric) {
      case PerformanceMetric.exercise:
        final count = result.value ?? 0;
        return count == 0 ? 'No sessions' : '$count session(s)';
      case PerformanceMetric.dietCalories:
        if (result.actual != null && result.target != null) {
          final percent = result.achievementPercent?.toStringAsFixed(0);
          return '${result.actual} / ${result.target} kcal'
              '${percent == null ? '' : ' · $percent%'}';
        }
        return 'No target recorded';
      case PerformanceMetric.dietWater:
        if (result.actual != null && result.target != null) {
          final actual = (result.actual! / 1000).toStringAsFixed(1);
          final target = (result.target! / 1000).toStringAsFixed(1);
          final percent = result.achievementPercent?.toStringAsFixed(0);
          return '$actual / $target L'
              '${percent == null ? '' : ' · $percent%'}';
        }
        return 'No target recorded';
      case PerformanceMetric.sleep:
        final hours = result.averageHours;
        return hours == null
            ? 'No sleep logged'
            : '${hours.toStringAsFixed(1)} h avg';
    }
  }

  IconData _metricIcon(PerformanceMetric metric) {
    switch (metric) {
      case PerformanceMetric.exercise:
        return Icons.fitness_center;
      case PerformanceMetric.dietCalories:
        return Icons.local_fire_department;
      case PerformanceMetric.dietWater:
        return Icons.water_drop;
      case PerformanceMetric.sleep:
        return Icons.bedtime_outlined;
    }
  }

  String _metricLabel(PerformanceMetric metric) {
    switch (metric) {
      case PerformanceMetric.exercise:
        return 'Exercise';
      case PerformanceMetric.dietCalories:
        return 'Calories';
      case PerformanceMetric.dietWater:
        return 'Water';
      case PerformanceMetric.sleep:
        return 'Sleep';
    }
  }

  Widget _buildMotivationalQuotesMenuButton() {
    return InkWell(
      onTap: _openMotivationalQuotesMenu,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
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
                Icons.lightbulb_outlined,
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
                    'MOTIVATIONAL QUOTES',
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
                    'Random motivational quotes for calorie, water and workout push reminders',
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

  /// Opens the motivational quotes menu (bottom sheet).
  void _openMotivationalQuotesMenu() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => const MotivationalQuotesMenu(),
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
