import 'dart:async';
import 'dart:collection';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../models/workout_models.dart';
import '../state/navigation_preferences.dart';
import '../state/session_state.dart';
import '../state/workout_state.dart';
import '../theme/nav_animations.dart';
import 'agent_chat_screen.dart';
import 'calories_screen.dart';
import 'diet_screen.dart';
import 'exercise_logger_screen.dart';
import 'home_screen.dart';
import 'keys_screen.dart';
import 'local_model_screen.dart';
import 'plan_screen.dart';
import 'pose_tracking_screen.dart';
import 'saved_workouts_screen.dart';
import 'tui_settings_screen.dart';
import 'workout_input_screen.dart';
import 'workout_result_screen.dart';

/// Application shell: a Material 3 [NavigationBar] plus a real [Navigator].
///
/// The navigator is important: Flutter [Hero] animations can only fly between
/// *routes*, so every screen now lives on its own route instead of being
/// swapped inside a widget tree.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _RouteChangeObserver extends NavigatorObserver {
  _RouteChangeObserver(this.onChanged);

  final ValueChanged<String?> onChanged;

  @override
  void didPush(Route route, Route? previousRoute) =>
      onChanged(route.settings.name);

  @override
  void didPop(Route route, Route? previousRoute) =>
      onChanged(previousRoute?.settings.name);

  // Deliberately no didRemove/didReplace: pushNamedAndRemoveUntil reports the
  // routes it removed underneath the new tab, which used to reset the
  // selection back to Home after the new route had already been pushed.
}

class _MainShellState extends State<MainShell>
    with SingleTickerProviderStateMixin {
  final WorkoutState _state = WorkoutState.instance;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  static const String homeRoute = '/home';
  static const String planRoute = '/plan';
  static const String caloriesRoute = '/calories';
  static const String dietRoute = '/diet';
  static const String keysRoute = '/keys';
  static const String localModelRoute = '/local-model';
  static const String inputRoute = '/generate';
  static const String resultRoute = '/result';
  static const String savedRoute = '/saved';
  static const String loggerRoute = '/logger';
  static const String poseRoute = '/pose';
  static const String agentRoute = '/agent';
  static const String tuiRoute = '/tui';

  late final _RouteChangeObserver _observer;

  // Only the NavigationBar listens to this, so route changes no longer rebuild
  // the Navigator and its currently mounted screens.
  final ValueNotifier<int> _selectedTab = ValueNotifier<int>(0);
  final ValueNotifier<NavPressEvent> _pressEvent = ValueNotifier<NavPressEvent>(
    const NavPressEvent(-1, 0),
  );
  int _pressSequence = 0;
  String _currentRoute = homeRoute;
  String? _preselectedExercise;

  /// Extra end-of-list space in Minimal Mode, on top of any existing list
  /// padding and system insets, so the final item can scroll clear of the dock.
  static const double _minimalNavigationClearance = 72;

  // Scroll-driven auto-hide. A single ancestor NotificationListener observes
  // every descendant Scrollable (including nested ones and those with their
  // own controllers), so no controller listeners are added or removed.
  static const Duration _navSlideDuration = Duration(milliseconds: 300);
  static const double _scrollDeltaThreshold = 8;
  final Map<Object, double> _scrollOffsets = HashMap.identity();
  double _pendingScrollDelta = 0;
  late final AnimationController _navAnimation = AnimationController(
    vsync: this,
    duration: _navSlideDuration,
  );
  late final CurvedAnimation _navCurve = CurvedAnimation(
    parent: _navAnimation,
    curve: Curves.easeOut,
  );
  // Animation value 1 = visible, 0 = slid below the screen and collapsed.
  late final Animation<Offset> _navSlide = Tween<Offset>(
    begin: const Offset(0, 1),
    end: Offset.zero,
  ).animate(_navCurve);
  bool _navHidden = false;
  bool _navOffstage = false;

  static const List<String> _tabs = [
    homeRoute,
    planRoute,
    caloriesRoute,
    inputRoute,
    savedRoute,
    loggerRoute,
    poseRoute,
    localModelRoute,
  ];

  /// The seven swipeable sections in their existing bottom-nav order.
  /// Local Model is intentionally not a bottom-nav section, so it is not part
  /// of the swipe sequence or its boundaries.
  static const List<String> _swipeSections = [
    homeRoute,
    planRoute,
    caloriesRoute,
    inputRoute,
    savedRoute,
    loggerRoute,
    poseRoute,
  ];

  int _tabForRoute(String? route) {
    switch (route) {
      case planRoute:
        return 1;
      case caloriesRoute:
        return 2;
      // Diet and Keys are opened from Home, so Home stays highlighted.
      case dietRoute:
      case keysRoute:
      case localModelRoute:
      case agentRoute:
      case tuiRoute:
        return 0;
      case inputRoute:
      case resultRoute:
        return 3;
      case savedRoute:
        return 4;
      case loggerRoute:
        return 5;
      case poseRoute:
        return 6;
      default:
        return 0;
    }
  }

  @override
  void initState() {
    super.initState();
    // The navigator pushes its first route *while* this widget is still being
    // built, so route-change callbacks must never call setState synchronously.
    // Always defer them to the end of the current frame.
    _observer = _RouteChangeObserver((route) {
      final routeName = route ?? homeRoute;
      _currentRoute = routeName;
      final tab = _tabForRoute(routeName);
      _updateAfterBuild(() {
        // Any navigation to another section brings the bar back.
        _showNavigation();
        if (_selectedTab.value != tab) _selectedTab.value = tab;
        // Rebuild so route-dependent UI (for example the Minimal dock is
        // hidden while the AI agent route is on top) updates.
        if (mounted) setState(() {});
      });
    });
    _navAnimation.value = 1; // Visible before any scroll happens.
    _navAnimation.addStatusListener(_handleNavAnimationStatus);
    NavigationPreferences.style.addListener(_handleNavigationStyleChanged);
    _state.addListener(_handleStateChanged);
    unawaited(_state.ensureLoaded());
  }

  @override
  void dispose() {
    _state.removeListener(_handleStateChanged);
    NavigationPreferences.style.removeListener(_handleNavigationStyleChanged);
    _navAnimation.removeStatusListener(_handleNavAnimationStatus);
    _selectedTab.dispose();
    _pressEvent.dispose();
    _navCurve.dispose();
    _navAnimation.dispose();
    super.dispose();
  }

  /// Returning to Default (or switching to Minimal again) always starts with
  /// the bar visible; only the Minimal dock ever auto-hides while scrolling.
  void _handleNavigationStyleChanged() {
    _showNavigation();
  }

  void _handleNavAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        _navHidden &&
        !_navOffstage &&
        mounted) {
      setState(() => _navOffstage = true);
    }
  }

  /// Brings the bar back immediately (used on top scroll and section changes).
  void _showNavigation() {
    _pendingScrollDelta = 0;
    if (!_navHidden && !_navOffstage && _navAnimation.isCompleted) return;
    setState(() {
      _navHidden = false;
      _navOffstage = false;
    });
    _navAnimation.forward();
  }

  void _setNavigationHidden(bool hidden) {
    if (hidden && !NavigationPreferences.style.value.isMinimal) return;
    if (_navHidden == hidden) return;
    setState(() {
      _navHidden = hidden;
      if (!hidden) _navOffstage = false;
    });
    if (hidden) {
      _navAnimation.reverse();
    } else {
      _navAnimation.forward();
    }
  }

  /// One ancestor listener for every descendant scrollable. Nothing is
  /// attached to any scroll controller, so nested scrollers (and screens with
  /// their own controllers) keep working unchanged.
  bool _handleScrollNotification(ScrollNotification notification) {
    // The Default bar is never touched.
    if (!NavigationPreferences.style.value.isMinimal) return false;
    final metrics = notification.metrics;
    if (metrics.axis == Axis.horizontal) return false;
    // BuildContext identifies the Scrollable; metrics objects are recreated on
    // every notification, so they cannot be used as a stable key.
    final key = notification.context ?? metrics;

    if (notification is ScrollStartNotification) {
      _scrollOffsets[key] = metrics.pixels;
      _pendingScrollDelta = 0;
    } else if (notification is ScrollUpdateNotification) {
      final previous = _scrollOffsets[key];
      _scrollOffsets[key] = metrics.pixels;
      if (metrics.pixels <= 0) {
        _pendingScrollDelta = 0;
        _setNavigationHidden(false);
        return false;
      }
      // `scrollDelta` is authoritative when a scrollable supplies it. The
      // offset baseline remains as a fallback for custom scroll notifications.
      final delta =
          notification.scrollDelta ??
          (previous == null ? 0.0 : metrics.pixels - previous);
      if (delta == 0) return false;
      // Accumulate movement so slow drags (tiny per-frame deltas) still work,
      // while a direction change resets the accumulator to avoid flicker.
      if (_pendingScrollDelta != 0 && delta.sign != _pendingScrollDelta.sign) {
        _pendingScrollDelta = 0;
      }
      _pendingScrollDelta += delta;
      if (_pendingScrollDelta > _scrollDeltaThreshold) {
        _pendingScrollDelta = 0;
        _setNavigationHidden(true);
      } else if (_pendingScrollDelta < -_scrollDeltaThreshold) {
        _pendingScrollDelta = 0;
        _setNavigationHidden(false);
      }
    } else if (notification is ScrollEndNotification) {
      _scrollOffsets.remove(key);
      _pendingScrollDelta = 0;
      if (metrics.pixels <= 0) _setNavigationHidden(false);
    }
    // Keep the notification flowing to any other listeners down the tree.
    return false;
  }

  void _handleStateChanged() {
    _updateAfterBuild(() {
      if (mounted) setState(() {});
    });
  }

  void _updateAfterBuild(VoidCallback update) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) update();
    });
  }

  /// Push a new screen on top of the current one (keeps Hero transitions).
  void _open(String route, {String? exercise}) {
    _preselectedExercise = exercise;
    _currentRoute = route;
    _showNavigation();
    _navigatorKey.currentState?.pushNamed(route);
  }

  /// Tells the navigation icons which tab was tapped. The incrementing
  /// sequence makes repeat taps on the same tab replay its animation.
  void _animateTabPress(String route) {
    final index = _tabs.indexOf(route);
    if (index < 0) return;
    _pressEvent.value = NavPressEvent(index, ++_pressSequence);
  }

  /// Drawn glyph with the motion that matches its destination's name.
  Widget _navIcon(
    int index,
    NavIconAnimation animation, {
    bool selected = false,
  }) {
    return AnimatedNavIcon(
      index: index,
      animation: animation,
      pressEvent: _pressEvent,
      selected: selected,
    );
  }

  static const List<NavIconAnimation> _navAnimations = [
    NavIconAnimation.homeHop,
    NavIconAnimation.planFlip,
    NavIconAnimation.calorieFlicker,
    NavIconAnimation.generateSparkle,
    NavIconAnimation.savedDrop,
    NavIconAnimation.loggerTick,
    NavIconAnimation.poseWiggle,
  ];

  static const List<String> _navLabels = [
    'Home',
    'Plan',
    'Calories',
    'Generate',
    'Saved',
    'Logger',
    'Pose',
  ];

  /// Builds the bottom bar for the active [style]. No route is rebuilt here:
  /// only the bar widget changes, so a style switch is visible immediately.
  Widget _buildNavigationBar(
    BuildContext context,
    NavigationStyle style,
    int selectedIndex,
  ) {
    if (style.isMinimal) {
      // Only the Minimal dock slides away; Default keeps its normal layout.
      return SizeTransition(
        key: const Key('bottom-navigation'),
        sizeFactor: _navCurve,
        alignment: const Alignment(-1.0, 1.0),
        child: SlideTransition(
          position: _navSlide,
          child: _navOffstage
              ? const SizedBox.shrink()
              : _buildCircularNavigation(context, selectedIndex),
        ),
      );
    }
    // Default is intentionally untouched: the familiar labelled bar with the
    // custom animated glyphs stays exactly as it was before Customisation.
    return NavigationBar(
      key: const Key('navigation-bar-default'),
      selectedIndex: selectedIndex,
      onDestinationSelected: (index) => _switchTab(_tabs[index]),
      destinations: [
        for (var i = 0; i < _navLabels.length; i++)
          NavigationDestination(
            icon: _navIcon(i, _navAnimations[i]),
            selectedIcon: _navIcon(i, _navAnimations[i], selected: true),
            label: _navLabels[i],
          ),
      ],
    );
  }

  /// Compact floating pill dock for the Minimal style.
  ///
  /// All seven destinations keep their original drawn icons, animations,
  /// routes and callbacks. Labels are dropped; every destination has its own
  /// circular touch target, evenly shared across a responsive, centred dock.
  Widget _buildCircularNavigation(BuildContext context, int selectedIndex) {
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fallbackWidth = MediaQuery.sizeOf(context).width;
          final maxWidth =
              constraints.maxWidth.isFinite && constraints.maxWidth > 0
              ? constraints.maxWidth
              : fallbackWidth;
          final compact = maxWidth < 360;
          final pillPadding = compact ? 3.0 : 4.0;
          final horizontalInset = compact ? 12.0 : 16.0;
          const borderWidth = 1.0;
          final count = _navLabels.length;
          final availableWidth =
              (maxWidth - horizontalInset * 2)
                  .clamp(0.0, maxWidth)
                  .toDouble();
          final slotsWidth =
              (availableWidth - pillPadding * 2)
                  .clamp(0.0, availableWidth)
                  .toDouble();
          final rawTarget = slotsWidth / count;
          final target = rawTarget < 32.0
              ? rawTarget
              : rawTarget.clamp(32.0, 40.0).toDouble();
          final dockWidth =
              target * count + pillPadding * 2 + borderWidth * 2;

          return Align(
            alignment: Alignment.topCenter,
            child: Container(
              key: const Key('circular-navigation'),
              width: dockWidth,
              padding: EdgeInsets.all(pillPadding),
              margin: EdgeInsets.zero,
              decoration: BoxDecoration(
                color: scheme.surfaceContainer.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                  width: borderWidth,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var i = 0; i < count; i++)
                    _buildCircularDestination(
                      i,
                      selectedIndex,
                      target,
                      scheme,
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// One circular navigation button in the Minimal floating dock.
  Widget _buildCircularDestination(
    int index,
    int selectedIndex,
    double target,
    ColorScheme scheme,
  ) {
    final selected = index == selectedIndex;
    final route = _tabs[index];
    final activeColor = scheme.secondaryContainer;
    final activeBorder = scheme.primary.withValues(alpha: 0.45);
    final activeGlow = scheme.primary.withValues(alpha: 0.18);
    final inactiveBorder = scheme.outlineVariant.withValues(alpha: 0.55);

    return Semantics(
      button: true,
      selected: selected,
      label: _navLabels[index],
      child: Tooltip(
        message: _navLabels[index],
        child: Container(
          width: target,
          height: target,
          margin: EdgeInsets.zero,
          padding: EdgeInsets.zero,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? activeColor : Colors.transparent,
            border: Border.all(color: selected ? activeBorder : inactiveBorder),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: activeGlow,
                      blurRadius: 12,
                      spreadRadius: 0.5,
                    ),
                  ]
                : null,
          ),
          child: ClipOval(
            child: SizedBox(
              width: target,
              height: target,
              child: InkWell(
                key: Key('nav-circle-${route.substring(1)}'),
                onTap: () => _switchTab(route),
                customBorder: const CircleBorder(),
                child: Center(
                  child: _navIcon(
                    index,
                    _navAnimations[index],
                    selected: selected,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Horizontal swipe navigation (Minimal mode only). Clamping at both ends
  /// preserves the existing section boundaries instead of wrapping around.
  void _handleSectionSwipe(_SectionSwipeDirection direction) {
    if (!NavigationPreferences.style.value.isMinimal) return;
    final current = _selectedTab.value;
    final next = direction == _SectionSwipeDirection.next
        ? current + 1
        : current - 1;
    if (next < 0 || next >= _swipeSections.length) return;
    _showNavigation();
    // _switchTab also replays the destination's icon animation, keeping the
    // active navigation glyph in sync with the swiped-to section.
    _switchTab(_swipeSections[next]);
  }

  /// Bottom navigation: reset to that tab's root route.
  void _switchTab(String route) {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;

    _showNavigation();
    _animateTabPress(route);

    final previousRoute = _currentRoute;
    _currentRoute = route;
    _selectedTab.value = _tabForRoute(route);

    // Already on this tab's root route - avoid a redundant route transition.
    if (previousRoute == route) return;

    if (route == homeRoute) {
      navigator.popUntil((r) => r.isFirst);
      return;
    }

    // Keeps home underneath and replaces any pushed routes in one transaction,
    // instead of popping them one by one and then pushing the new tab.
    navigator.pushNamedAndRemoveUntil(route, (r) => r.isFirst);
  }

  /// Reverse navigation (also reverses the Hero flight).
  void _back() {
    _showNavigation();
    final navigator = _navigatorKey.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.pop();
    } else {
      _switchTab(homeRoute);
    }
  }

  /// Route content shared by both navigation styles. The restricted arena
  /// recognizer and ancestor scroll listener remain scoped to route content;
  /// no unrestricted parent gesture detector wraps the app.
  Widget _buildRouteContent(bool minimal) {
    Widget routeContent = _SectionSwipeScope(
      enabled: minimal,
      isRouteExcluded: () => _currentRoute == agentRoute,
      onSwipe: _handleSectionSwipe,
      // A single ancestor listener sees scrolls from every route, without
      // owning any scroll controller.
      child: NotificationListener<ScrollNotification>(
        key: const Key('scroll-navigation-observer'),
        onNotification: _handleScrollNotification,
        child: Navigator(
          key: _navigatorKey,
          initialRoute: homeRoute,
          observers: [_observer],
          onGenerateRoute: (settings) => MaterialPageRoute(
            settings: settings,
            builder: (_) => _buildScreen(settings.name ?? homeRoute),
          ),
        ),
      ),
    );

    if (minimal) {
      routeContent = _ScrollPaddingScope(
        bottomPadding: _minimalNavigationClearance,
        child: routeContent,
      );
    }
    return routeContent;
  }

  Widget _buildNavigationBarListenable(
    BuildContext context,
    NavigationStyle style,
  ) {
    return ValueListenableBuilder<int>(
      valueListenable: _selectedTab,
      builder: (context, selectedIndex, _) =>
          _buildNavigationBar(context, style, selectedIndex),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<NavigationStyle>(
      valueListenable: NavigationPreferences.style,
      builder: (context, style, _) {
        if (style.isMinimal) return _buildMinimalShell(context);
        return _buildDefaultShell(context);
      },
    );
  }

  /// Existing Default Mode shell, kept as a separate full-width column.
  Widget _buildDefaultShell(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Column(
              children: [
                Expanded(child: _buildRouteContent(false)),
                _buildNavigationBarListenable(
                  context,
                  NavigationStyle.defaultStyle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Minimal Mode shell: content fills the display; the existing compact dock
  /// floats over it without reserving any bottom layout space.
  Widget _buildMinimalShell(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconBrightness = scheme.brightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness: iconBrightness,
      ),
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(child: _buildRouteContent(true)),
                  // The Minimal dock is hidden while the AI agent route is
                  // on top (AI agent mode).
                  if (_currentRoute != agentRoute)
                    Positioned(
                      key: const Key('minimal-floating-navigation'),
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _buildNavigationBarListenable(
                        context,
                        NavigationStyle.minimal,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScreen(String route) {
    switch (route) {
      case planRoute:
        return PlanScreen(onBack: _back);
      case caloriesRoute:
        return CaloriesScreen(onBack: _back);
      case dietRoute:
        return DietScreen(onBack: _back);
      case keysRoute:
        return KeysScreen(onBack: _back);
      case inputRoute:
        return WorkoutInputScreen(
          state: _state,
          initialExercise: _preselectedExercise,
          onBackToHome: _back,
          onGenerated: () => _open(resultRoute),
        );
      case resultRoute:
        return WorkoutResultScreen(
          state: _state,
          onBackToInput: _back,
          onSaved: () => _switchTab(savedRoute),
          onGoHome: () => _switchTab(homeRoute),
          onLogExercise: (exercise) => _open(loggerRoute, exercise: exercise),
        );
      case savedRoute:
        return SavedWorkoutsScreen(
          state: _state,
          onBackToHome: _back,
          onNavigateToInput: () => _open(inputRoute),
          onViewWorkout: (WorkoutModel workout) {
            _state.setCurrentWorkout(workout);
            _open(resultRoute);
          },
        );
      case localModelRoute:
        return const LocalModelScreen();
      case agentRoute:
        return const AgentChatScreen();
      case tuiRoute:
        return TuiSettingsScreen(onBack: _back);
      case loggerRoute:
        return ExerciseLoggerScreen(
          state: _state,
          initialExerciseName: _preselectedExercise,
          onBackToHome: _back,
        );
      case poseRoute:
        return PoseTrackingScreen(onBackToHome: _back);
      case homeRoute:
      default:
        return HomeScreen(
          state: _state,
          // Collapses the profile settings panel whenever another bottom
          // navigation tab is selected (or this tab is re-selected).
          tabSwitch: _pressEvent,
          onTabChange: (tabIndex) {
            if (tabIndex >= 0 && tabIndex < _tabs.length) {
              _switchTab(_tabs[tabIndex]);
            }
          },
          onNavigateToInput: (exercise) =>
              _open(inputRoute, exercise: exercise),
          onOpenDiet: () => _open(dietRoute),
          onOpenKeys: () => _open(keysRoute),
          onOpenAgent: () => _open(agentRoute),
          onOpenLocalModel: () => _open(localModelRoute),
          onOpenTui: () => _open(tuiRoute),
          onSignOut: () => unawaited(SessionState.signOut()),
        );
    }
  }
}

/// Adds temporary scroll extent for a floating bottom dock without changing
/// any individual screen or reducing the viewport. Existing scrollables keep
/// their own padding; this adds only enough end space to clear the overlay.
class _ScrollPaddingScope extends SingleChildRenderObjectWidget {
  const _ScrollPaddingScope({required this.bottomPadding, required Widget child})
    : super(child: child);

  final double bottomPadding;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _ScrollPaddingRenderBox(bottomPadding);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _ScrollPaddingRenderBox renderObject,
  ) {
    renderObject.bottomPadding = bottomPadding;
  }
}

class _ScrollPaddingRenderBox extends RenderProxyBox {
  _ScrollPaddingRenderBox(this._bottomPadding);

  double _bottomPadding;
  set bottomPadding(double value) {
    if (_bottomPadding == value) return;
    _bottomPadding = value;
    _paddedMax.clear();
    markNeedsLayout();
  }

  final Map<ScrollPosition, double> _paddedMax = HashMap.identity();

  @override
  void performLayout() {
    super.performLayout();
    if (_bottomPadding <= 0) return;
    _extendDescendantScrollExtents(this);
  }

  void _extendDescendantScrollExtents(RenderObject root) {
    void visit(RenderObject object) {
      _extendScrollExtent(object);
      object.visitChildren(visit);
    }

    visit(root);
  }

  void _extendScrollExtent(RenderObject object) {
    if (object is! RenderViewportBase || object.axis != Axis.vertical) return;
    final offset = object.offset;
    if (offset is! ScrollPosition) return;
    if (!offset.hasPixels || !offset.haveDimensions) return;

    final currentMax = offset.maxScrollExtent;
    final paddedMax = _paddedMax[offset];
    if (paddedMax != null && _closeTo(currentMax, paddedMax)) return;

    final targetMax = currentMax + _bottomPadding;
    _paddedMax[offset] = targetMax;
    offset.applyContentDimensions(offset.minScrollExtent, targetMax);
  }

  bool _closeTo(double a, double b) => (a - b).abs() < 0.01;

  @override
  void detach() {
    _paddedMax.clear();
    super.detach();
  }
}

/// Direction of an arena-recognised horizontal section swipe.
enum _SectionSwipeDirection { next, previous }

/// Restricted swipe recognizer for Minimal mode.
///
/// It joins Flutter's gesture arena and only claims victory after a deliberate
/// horizontal movement (>= 80 logical px, horizontal >= 1.5x vertical). Text
/// fields, sliders, buttons, chips and other interactive controls are excluded
/// by hit testing; vertical scrollables and horizontal carousels win the arena
/// before this recognizer reaches its threshold.
class _SectionSwipeScope extends StatelessWidget {
  const _SectionSwipeScope({
    required this.enabled,
    required this.isRouteExcluded,
    required this.onSwipe,
    required this.child,
  });

  final bool enabled;
  final bool Function() isRouteExcluded;
  final ValueChanged<_SectionSwipeDirection> onSwipe;
  final Widget child;

  static bool _isInteractiveAt(Offset position, int viewId) {
    final result = HitTestResult();
    GestureBinding.instance.hitTestInView(result, position, viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderEditable) return true;
      final type = target.runtimeType.toString();
      if (type.contains('RenderSlider') ||
          type.contains('RenderRangeSlider') ||
          type.contains('RenderToggleable') ||
          type.contains('RenderSegmentedButton') ||
          type.contains('RenderChip') ||
          type.contains('RenderInputPadding')) {
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return RawGestureDetector(
      key: const Key('section-swipe-scope'),
      behavior: HitTestBehavior.deferToChild,
      gestures:
          <Type, GestureRecognizerFactoryWithHandlers<_SectionSwipeRecognizer>>{
            _SectionSwipeRecognizer:
                GestureRecognizerFactoryWithHandlers<_SectionSwipeRecognizer>(
                  () => _SectionSwipeRecognizer(
                    onSwipe: onSwipe,
                    isExcludedAt: _isInteractiveAt,
                    isRouteExcluded: isRouteExcluded,
                  ),
                  (_) {},
                ),
          },
      child: child,
    );
  }
}

class _SectionSwipeRecognizer extends OneSequenceGestureRecognizer {
  _SectionSwipeRecognizer({
    required this.onSwipe,
    required this.isExcludedAt,
    required this.isRouteExcluded,
  });

  static const double swipeThreshold = 80;
  static const double horizontalDominance = 1.5;

  final ValueChanged<_SectionSwipeDirection> onSwipe;
  final bool Function(Offset position, int viewId) isExcludedAt;
  final bool Function() isRouteExcluded;

  int? _pointer;
  double _dx = 0;
  double _dy = 0;
  bool _accepted = false;
  bool _excluded = false;

  @override
  String get debugDescription => 'section swipe';

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    _dx = 0;
    _dy = 0;
    _accepted = false;
    _excluded = isRouteExcluded() || isExcludedAt(event.position, event.viewId);
  }

  @override
  void handleEvent(PointerEvent event) {
    final pointer = _pointer;
    if (pointer == null || event.pointer != pointer) return;

    if (event is PointerMoveEvent) {
      _dx += event.delta.dx;
      _dy += event.delta.dy;
      if (_accepted || _excluded) return;
      final horizontal = _dx.abs();
      final vertical = _dy.abs();
      if (horizontal >= swipeThreshold &&
          horizontal >= horizontalDominance * vertical) {
        _accepted = true;
        acceptGesture(pointer);
      }
    } else if (event is PointerUpEvent) {
      _finish(pointer);
    } else if (event is PointerCancelEvent) {
      resolvePointer(pointer, GestureDisposition.rejected);
      stopTrackingPointer(pointer);
    }
  }

  void _finish(int pointer) {
    if (_accepted) {
      onSwipe(
        _dx < 0 ? _SectionSwipeDirection.next : _SectionSwipeDirection.previous,
      );
    } else {
      resolvePointer(pointer, GestureDisposition.rejected);
    }
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    _dx = 0;
    _dy = 0;
    _accepted = false;
    _excluded = false;
  }
}
