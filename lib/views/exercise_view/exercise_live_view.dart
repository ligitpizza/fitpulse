import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'dart:async';

import '../../controllers/exercise_controller.dart';
import '../../controllers/pedometer_controller.dart';
import '../../controllers/location_controller.dart';
import '../../models/exercise_model/exercise_model.dart';
import '../../models/analytic_model/analytics_app_state.dart';
import '../../services/exercise_notification_service.dart';
import '../../services/exercise_calorie_calculator.dart';
import '../analytic_view/analytics_personal_settings_view.dart';


class LiveExerciseView extends StatefulWidget {
  final ExerciseType exerciseType;
  final int? stepGoal;

  const LiveExerciseView({
    Key? key,
    required this.exerciseType,
    this.stepGoal,
  }) : super(key: key);

  @override
  State<LiveExerciseView> createState() => _LiveExerciseViewState();
}

class _LiveExerciseViewState extends State<LiveExerciseView>
    with WidgetsBindingObserver {
  final MapController _mapController = MapController();
  final NotificationService _notificationService = NotificationService();
  Timer? _timer;

  // Workout state
  bool _isTracking = false;
  bool _gpsDisabled = false;

  // Wall-clock based timing
  DateTime? _startTime;
  Duration _pausedDuration = Duration.zero;
  DateTime? _pausedAt;
  int _elapsedSeconds = 0;

  int _initialSteps = 0;

  // Goals from settings
  int? _loadedStepGoal;
  double? _loadedDistanceGoal;
  int? _loadedTimeGoal;
  int? _loadedCalorieGoal;

  // Dynamic user weight - fetched from weight log, fallback 70 kg
  double _userWeightKg = 70.0;

  // Calorie calculator (uses _userWeightKg for all estimates)
  final _calorieCalculator = CalorieCalculator();

  // Goal achievement tracking
  bool _stepGoalNotified = false;
  bool _distanceGoalNotified = false;
  bool _timeGoalNotified = false;
  bool _calorieGoalNotified = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadGoals();
    _loadUserWeight();
    _initializeTracking();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isTracking) {
      _syncElapsedFromWallClock();
    }
  }

  void _syncElapsedFromWallClock() {
    if (_startTime == null) return;
    final wallElapsed =
        DateTime.now().difference(_startTime!) - _pausedDuration;
    if (mounted) {
      setState(() {
        _elapsedSeconds = wallElapsed.inSeconds.clamp(0, 999999);
      });
    }
  }

  Future<void> _loadGoals() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _loadedStepGoal = widget.stepGoal ?? prefs.getInt('step_goal') ?? 5000;
      _loadedDistanceGoal = prefs.getDouble('distance_goal') ?? 5.0;
      _loadedTimeGoal = prefs.getInt('time_goal') ?? 30;
      _loadedCalorieGoal = prefs.getInt('calorie_goal') ?? 500;
    });
  }

  /// Fetch the latest weight entry logged in WeightLogPage.
  /// Falls back to 70 kg if the user hasn't logged any weight yet.
  Future<void> _loadUserWeight() async {
    final weightKg = await CalorieCalculator.getUserWeightKg();
    if (mounted) {
      setState(() => _userWeightKg = weightKg);
    }
  }

  Future<void> _initializeTracking() async {
    final pedometerController =
    Provider.of<PedometerController>(context, listen: false);
    final locationController =
    Provider.of<LocationController>(context, listen: false);
    final appState =
    Provider.of<AnalyticsAppState>(context, listen: false);

    await _notificationService.initialize();

    final pedometerInit = await pedometerController.initialize();

    if (!pedometerInit && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pedometer not available. Steps won\'t be tracked.'),
          backgroundColor: Colors.orange,
        ),
      );
    }

    if (!appState.gpsTracking) {
      setState(() => _gpsDisabled = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showGpsDisabledDialog();
      });
      return;
    }

    final locationInit = await locationController.initialize();

    if (!locationInit && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Location not available. GPS tracking disabled.'),
          backgroundColor: Colors.orange,
        ),
      );
    }

    await locationController.getCurrentLocation();
  }

  void _showGpsDisabledDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.gps_off, color: Colors.orange),
            const SizedBox(width: 10),
            const Flexible(
              child: Text('GPS Tracking Disabled'),
            ),
          ],
        ),
        content: const Text(
          'GPS tracking is currently turned off in your settings.\n\n'
              'Distance and map tracking will not be available during this workout.\n\n'
              'Would you like to go to Settings to enable it?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Continue Without GPS'),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.settings, size: 18),
            label: const Text('Go to Settings'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF7C6FDC),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const AnalyticsPersonalSettingsView(),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  void _startWorkout() async {
    final pedometerController =
    Provider.of<PedometerController>(context, listen: false);
    final locationController =
    Provider.of<LocationController>(context, listen: false);
    final appState =
    Provider.of<AnalyticsAppState>(context, listen: false);

    pedometerController.resetSession();

    final now = DateTime.now();
    setState(() {
      _isTracking = true;
      _startTime = now;
      _elapsedSeconds = 0;
      _pausedDuration = Duration.zero;
      _pausedAt = null;
      _stepGoalNotified = false;
      _distanceGoalNotified = false;
      _timeGoalNotified = false;
      _calorieGoalNotified = false; // ← NEW
    });

    await WakelockPlus.enable();

    await pedometerController.startTracking();

    if (appState.gpsTracking) {
      locationController.resetRoute();
      await locationController.startTracking();
    }

    _initialSteps = pedometerController.totalSteps;
    pedometerController.resetSession();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${widget.exerciseType.displayName} started!'),
          backgroundColor: Colors.green,
          duration: const Duration(seconds: 2),
        ),
      );
    }

    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      _syncElapsedFromWallClock();
      _checkGoals();
    });
  }

  // ── Calorie estimate via CalorieCalculator ──────────────────────────────
  // Delegates to CalorieCalculator.estimateCaloriesFromSteps() which scales
  // the per-step coefficient by the user's actual body weight (_userWeightKg),
  // fetched from the latest WeightLogPage entry at workout start.
  int _estimateCalories(int steps) {
    return _calorieCalculator.estimateCaloriesFromSteps(
      steps,
      weightKg: _userWeightKg,
    );
  }

  void _checkGoals() {
    final pedometerController =
    Provider.of<PedometerController>(context, listen: false);
    final locationController =
    Provider.of<LocationController>(context, listen: false);

    if (_loadedStepGoal != null && !_stepGoalNotified) {
      if (pedometerController.sessionSteps >= _loadedStepGoal!) {
        _notificationService.notifyStepGoalReached(
          pedometerController.sessionSteps,
          _loadedStepGoal!,
        );
        _stepGoalNotified = true;
      }
    }

    if (_loadedDistanceGoal != null && !_distanceGoalNotified) {
      if (locationController.totalDistance >= _loadedDistanceGoal!) {
        _notificationService.notifyDistanceGoalReached(
          locationController.totalDistance,
          _loadedDistanceGoal!,
        );
        _distanceGoalNotified = true;
      }
    }

    if (_loadedTimeGoal != null && !_timeGoalNotified) {
      final minutesElapsed = _elapsedSeconds ~/ 60;
      if (minutesElapsed >= _loadedTimeGoal!) {
        _notificationService.notifyTimeGoalReached(_loadedTimeGoal!);
        _timeGoalNotified = true;
      }
    }

    // ← NEW: calorie goal check
    if (_loadedCalorieGoal != null && !_calorieGoalNotified) {
      final estimatedCal = _estimateCalories(pedometerController.sessionSteps);
      if (estimatedCal >= _loadedCalorieGoal!) {
        // Re-use time goal notification or add a new one in your notification service
        _calorieGoalNotified = true;
      }
    }
  }

  void _pauseWorkout() {
    setState(() {
      _isTracking = false;
      _pausedAt = DateTime.now();
    });
    _timer?.cancel();
  }

  void _resumeWorkout() {
    if (_pausedAt != null) {
      _pausedDuration += DateTime.now().difference(_pausedAt!);
      _pausedAt = null;
    }
    setState(() {
      _isTracking = true;
    });
    _startTimer();
  }

  void _showStopConfirmation() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Finish Workout?'),
        content: Text(
          'Duration: ${_formatDuration(_elapsedSeconds)}\n'
              'This will save your workout to the exercise log.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _showTitleDialog();
            },
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Finish'),
          ),
        ],
      ),
    );
  }

  void _showTitleDialog() {
    final autoTitle =
        '${widget.exerciseType.displayName} ${_formatDuration(_elapsedSeconds)}';
    final titleController = TextEditingController(text: autoTitle);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Name your workout'),
        content: TextField(
          controller: titleController,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: 'e.g. Morning Walk',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onSubmitted: (_) {
            Navigator.pop(ctx);
            _stopWorkout(titleController.text.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _stopWorkout('');
            },
            child: const Text('Skip'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _stopWorkout(titleController.text.trim());
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF7C6FDC),
              foregroundColor: Colors.white,
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _stopWorkout(String title) async {
    _timer?.cancel();
    _timer = null;
    if (mounted) {
      setState(() {
        _isTracking = false;
      });
    }

    await WakelockPlus.disable();
    await _notificationService.cancelProgressNotification();

    final pedometerController =
    Provider.of<PedometerController>(context, listen: false);
    final locationController =
    Provider.of<LocationController>(context, listen: false);
    final exerciseController =
    Provider.of<ExerciseController>(context, listen: false);

    pedometerController.stopTracking();
    locationController.stopTracking();

    final exercise = Exercise(
      title: title,
      type: widget.exerciseType,
      startTime: _startTime!,
      durationMinutes: (_elapsedSeconds / 60).round().clamp(1, 9999),
      distanceKm: double.parse(
          locationController.totalDistance.toStringAsFixed(2)),
      steps: pedometerController.sessionSteps,
      energyExpended: _estimateCalories(pedometerController.sessionSteps),
      routePoints: locationController.routePoints.toList(),
      stepGoal: _loadedStepGoal,
      distanceGoal: _loadedDistanceGoal,
      timeGoal: _loadedTimeGoal,
    );

    final success = await exerciseController.createExercise(exercise);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(success
              ? 'Workout saved!'
              : 'Failed to save: ${exerciseController.error ?? "unknown error"}'),
          backgroundColor: success ? Colors.green : Colors.red,
        ),
      );
      Navigator.pop(context);
    }
  }

  void _showExitConfirmation() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exit Workout?'),
        content: const Text(
            'Your workout is still in progress. Exit without saving?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              final pedometerController =
              Provider.of<PedometerController>(context, listen: false);
              final locationController =
              Provider.of<LocationController>(context, listen: false);

              _timer?.cancel();
              _timer = null;
              WakelockPlus.disable();
              pedometerController.stopTracking();
              locationController.stopTracking();

              Navigator.pop(context);
              Navigator.pop(context);
            },
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Exit'),
          ),
        ],
      ),
    );
  }

  String _formatDuration(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final secs = seconds % 60;

    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:'
          '${minutes.toString().padLeft(2, '0')}:'
          '${secs.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:'
        '${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AnalyticsAppState>();
    final isDark = appState.darkMode;
    final panelBg = isDark ? const Color(0xFF121212) : Colors.white;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.grey[400] : Colors.grey[600];
    final statCardColor = isDark ? const Color(0xFF1E1E1E) : Colors.grey[100]!;
    final statIconColor = isDark ? Colors.grey[400] : Colors.grey[700];

    // Responsive breakpoints
    final screenHeight = MediaQuery.of(context).size.height;
    final isSmallScreen = screenHeight < 700;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_startTime != null) {
          _showExitConfirmation();
        } else {
          Navigator.pop(context);
        }
      },

      child: Scaffold(
        backgroundColor: panelBg,
        body: Consumer3<PedometerController, LocationController,
            ExerciseController>(
          builder: (context, pedometerController, locationController,
              exerciseController, child) {
            final currentSteps = pedometerController.sessionSteps;
            final currentDistance = locationController.totalDistance;
            final currentSpeed = locationController.currentSpeed ?? 0.0;
            final currentCalories = _estimateCalories(currentSteps); // ← NEW

            final stepGoalProgress = _loadedStepGoal != null
                ? (currentSteps / _loadedStepGoal!).clamp(0.0, 1.0)
                : 0.0;
            // ← NEW: distance goal progress
            final distanceGoalProgress = _loadedDistanceGoal != null && _loadedDistanceGoal! > 0
                ? (currentDistance / _loadedDistanceGoal!).clamp(0.0, 1.0)
                : 0.0;
            // ← NEW: calorie goal progress
            final calorieGoalProgress = _loadedCalorieGoal != null && _loadedCalorieGoal! > 0
                ? (currentCalories / _loadedCalorieGoal!).clamp(0.0, 1.0)
                : 0.0;

            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_isTracking && locationController.currentLatLng != null) {
                try {
                  _mapController.move(
                      locationController.currentLatLng!, 17.0);
                } catch (_) {}
              }
            });

            return SafeArea(
              child: Column(
                children: [
                  // ── Map View ───────────────────────────────────────────
                  Expanded(
                    flex: isSmallScreen ? 2 : 3,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.only(
                        bottomLeft: Radius.circular(24),
                        bottomRight: Radius.circular(24),
                      ),
                      child: Stack(
                        children: [
                          locationController.currentLatLng != null
                              ? FlutterMap(
                            mapController: _mapController,
                            options: MapOptions(
                              initialCenter:
                              locationController.currentLatLng!,
                              initialZoom: 17.0,
                              minZoom: 3.0,
                              maxZoom: 19.0,
                              keepAlive: true,
                              interactionOptions: InteractionOptions(
                                flags: InteractiveFlag.all &
                                ~InteractiveFlag.rotate,
                              ),
                            ),
                            children: [
                              TileLayer(
                                urlTemplate:
                                'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                                userAgentPackageName:
                                'com.example.assignment_excercise_module',
                                maxZoom: 19,
                              ),
                              if (locationController
                                  .routeLatLngs.length >=
                                  2)
                                PolylineLayer(
                                  polylines: [
                                    Polyline(
                                      points: locationController
                                          .routeLatLngs,
                                      color: const Color(0xFF2196F3),
                                      strokeWidth: 5.0,
                                      borderColor: Colors.white,
                                      borderStrokeWidth: 2.0,
                                    ),
                                  ],
                                ),
                              MarkerLayer(
                                markers: [
                                  if (locationController
                                      .routeLatLngs.isNotEmpty)
                                    Marker(
                                      point: locationController
                                          .routeLatLngs.first,
                                      width: 40,
                                      height: 40,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: Colors.green,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                              color: Colors.white,
                                              width: 3),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black
                                                  .withOpacity(0.3),
                                              blurRadius: 6,
                                              offset:
                                              const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: const Icon(Icons.flag,
                                            color: Colors.white,
                                            size: 20),
                                      ),
                                    ),
                                  if (_isTracking &&
                                      locationController
                                          .currentLatLng !=
                                          null)
                                    Marker(
                                      point: locationController
                                          .currentLatLng!,
                                      width: 50,
                                      height: 50,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color:
                                          const Color(0xFF2196F3),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                              color: Colors.white,
                                              width: 4),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.blue
                                                  .withOpacity(0.5),
                                              blurRadius: 10,
                                              spreadRadius: 2,
                                            ),
                                          ],
                                        ),
                                        child: const Icon(
                                            Icons.navigation,
                                            color: Colors.white,
                                            size: 24),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          )
                              : Container(
                            color: isDark
                                ? const Color(0xFF1A1A2E)
                                : Colors.blueGrey[100],
                            child: Center(
                              child: Column(
                                mainAxisAlignment:
                                MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    _gpsDisabled
                                        ? Icons.gps_off
                                        : Icons.gps_not_fixed,
                                    size: 52,
                                    color: _gpsDisabled
                                        ? Colors.orange
                                        : Colors.blue,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    _gpsDisabled
                                        ? 'GPS tracking is disabled'
                                        : 'Getting your location...',
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.black54,
                                      fontWeight: _gpsDisabled
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  if (_gpsDisabled)
                                    TextButton.icon(
                                      icon: const Icon(Icons.settings,
                                          size: 16),
                                      label: const Text(
                                          'Enable in Settings'),
                                      onPressed:
                                      _showGpsDisabledDialog,
                                    )
                                  else
                                    const CircularProgressIndicator(
                                        color: Colors.blue),
                                ],
                              ),
                            ),
                          ),

                          // Back button
                          Positioned(
                            top: 16,
                            left: 16,
                            child: GestureDetector(
                              onTap: () {
                                if (_startTime != null) {
                                  _showExitConfirmation();
                                } else {
                                  Navigator.pop(context);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(0.1),
                                      blurRadius: 8,
                                    ),
                                  ],
                                ),
                                child: const Icon(Icons.arrow_back,
                                    color: Colors.black87),
                              ),
                            ),
                          ),

                          // Exercise type badge
                          Positioned(
                            top: 16,
                            right: 16,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 8),
                              decoration: BoxDecoration(
                                color: widget.exerciseType.color
                                    .withOpacity(0.9),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                widget.exerciseType.displayName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),

                          if (_isTracking)
                            Positioned(
                              bottom: 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.green.withOpacity(0.9),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.lock_clock,
                                        color: Colors.white, size: 14),
                                    SizedBox(width: 4),
                                    Text('Runs in background',
                                        style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 10)),
                                  ],
                                ),
                              ),
                            ),

                          Positioned(
                            bottom: 8,
                            right: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.8),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text('© OpenStreetMap',
                                  style: TextStyle(
                                      fontSize: 10,
                                      color: Colors.black54)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── Stats Panel ─────────────────────────────────────────
                  Expanded(
                    flex: isSmallScreen ? 3 : 2,
                    child: Container(
                      color: panelBg,
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          isSmallScreen ? 6 : 10,
                          16,
                          isSmallScreen ? 6 : 10,
                        ),
                        child: Column(
                          children: [
                            // ── Timer ─────────────────────────────────────
                            Text(
                              _startTime != null
                                  ? _formatDuration(_elapsedSeconds)
                                  : '00:00',
                              style: TextStyle(
                                fontSize: isSmallScreen ? 32 : 40,
                                fontWeight: FontWeight.bold,
                                color: textColor,
                              ),
                            ),
                            Text(
                              _startTime != null
                                  ? 'Started at ${TimeOfDay.fromDateTime(_startTime!).format(context)}'
                                  : 'Ready to start',
                              style: TextStyle(
                                  fontSize: 12, color: subTextColor),
                            ),

                            SizedBox(height: isSmallScreen ? 8 : 12),

                            // ── 4 Stat Tiles (2×2 grid) ───────────────────
                            // Row 1: Steps | Distance
                            Row(
                              children: [
                                _buildStatCard(
                                  icon: Icons.directions_walk,
                                  label: 'Steps',
                                  value: currentSteps.toString(),
                                  goal: _loadedStepGoal != null
                                      ? '/$_loadedStepGoal'
                                      : null,
                                  progress: stepGoalProgress,
                                  progressColor: Colors.green,
                                  cardColor: statCardColor,
                                  iconColor: statIconColor,
                                  textColor: textColor,
                                  subColor: subTextColor,
                                  isSmall: isSmallScreen,
                                ),
                                const SizedBox(width: 8),
                                _buildStatCard(
                                  icon: Icons.straighten,
                                  label: 'Distance',
                                  value: currentDistance.toStringAsFixed(2),
                                  unit: 'km',
                                  // ← NEW: distance goal progress bar
                                  goal: _loadedDistanceGoal != null
                                      ? '/${_loadedDistanceGoal!.toStringAsFixed(1)}'
                                      : null,
                                  progress: distanceGoalProgress,
                                  progressColor: Colors.blue,
                                  cardColor: statCardColor,
                                  iconColor: statIconColor,
                                  textColor: textColor,
                                  subColor: subTextColor,
                                  isSmall: isSmallScreen,
                                ),
                              ],
                            ),

                            SizedBox(height: isSmallScreen ? 6 : 8),

                            // Row 2: Speed | Calories (NEW)
                            Row(
                              children: [
                                _buildStatCard(
                                  icon: Icons.speed,
                                  label: 'Speed',
                                  value: currentSpeed.toStringAsFixed(1),
                                  unit: 'km/h',
                                  cardColor: statCardColor,
                                  iconColor: statIconColor,
                                  textColor: textColor,
                                  subColor: subTextColor,
                                  isSmall: isSmallScreen,
                                ),
                                const SizedBox(width: 8),
                                // ← NEW: Calories tile
                                _buildStatCard(
                                  icon: Icons.local_fire_department,
                                  label: 'Calories',
                                  value: currentCalories.toString(),
                                  unit: 'cal',
                                  goal: _loadedCalorieGoal != null
                                      ? '/$_loadedCalorieGoal'
                                      : null,
                                  progress: calorieGoalProgress,
                                  progressColor: Colors.orange,
                                  cardColor: statCardColor,
                                  iconColor: statIconColor,
                                  textColor: textColor,
                                  subColor: subTextColor,
                                  isSmall: isSmallScreen,
                                ),
                              ],
                            ),

                            SizedBox(height: isSmallScreen ? 10 : 14),

                            // ── Control Buttons ───────────────────────────
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_startTime != null) ...[
                                  _buildControlButton(
                                    icon: Icons.stop,
                                    color: Colors.red,
                                    onPressed: _showStopConfirmation,
                                    size: isSmallScreen ? 50 : 60,
                                    iconSize: isSmallScreen ? 24 : 30,
                                  ),
                                  const SizedBox(width: 20),
                                ],
                                _buildControlButton(
                                  icon: _startTime == null
                                      ? Icons.play_arrow
                                      : _isTracking
                                      ? Icons.pause
                                      : Icons.play_arrow,
                                  color: const Color(0xFF4CAF50),
                                  size: isSmallScreen ? 54 : 62,
                                  iconSize: isSmallScreen ? 28 : 32,
                                  onPressed: () {
                                    if (_startTime == null) {
                                      _startWorkout();
                                    } else if (_isTracking) {
                                      _pauseWorkout();
                                    } else {
                                      _resumeWorkout();
                                    }
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // ── UPDATED: accepts isSmall + progressColor for flexible layout ───────────
  Widget _buildStatCard({
    required IconData icon,
    required String label,
    required String value,
    String? unit,
    String? goal,
    double? progress,
    Color progressColor = const Color(0xFF4CAF50),
    required Color cardColor,
    required Color? iconColor,
    required Color textColor,
    required Color? subColor,
    bool isSmall = false,
  }) {
    // Build the unit/goal line: e.g. "km /5.0" or "cal /500"
    String? subLine;
    if (goal != null && unit != null) {
      subLine = '$unit$goal';
    } else if (goal != null) {
      subLine = goal;
    } else if (unit != null) {
      subLine = unit;
    }

    return Expanded(
      child: Container(
        padding: EdgeInsets.all(isSmall ? 8 : 10),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon, size: isSmall ? 16 : 20, color: iconColor),
            SizedBox(height: isSmall ? 2 : 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: isSmall ? 15 : 17,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
                maxLines: 1,
              ),
            ),
            if (subLine != null)
              Text(
                subLine,
                style: TextStyle(
                  fontSize: isSmall ? 9 : 11,
                  color: subColor,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            SizedBox(height: isSmall ? 1 : 2),
            Text(
              label,
              style: TextStyle(
                fontSize: isSmall ? 9 : 10,
                color: subColor,
              ),
            ),
            // Goal progress bar (steps, distance, calories)
            if (progress != null) ...[
              SizedBox(height: isSmall ? 3 : 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progress,
                  backgroundColor: Colors.grey[300],
                  valueColor: AlwaysStoppedAnimation<Color>(
                    progress >= 1.0 ? Colors.green : progressColor,
                  ),
                  minHeight: isSmall ? 2 : 3,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required Color color,
    required VoidCallback onPressed,
    double size = 60,
    double iconSize = 30,
  }) {
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: color.withOpacity(0.3),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Icon(icon, color: Colors.white, size: iconSize),
      ),
    );
  }
}