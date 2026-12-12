import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'dart:ui' as dart_ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import 'package:camera/camera.dart';

import '../models/pose_history_models.dart';
import '../services/camera_orientation.dart';
import '../services/live_exercise_classifier.dart';
import '../services/live_pose_stability.dart';
import '../services/live_tracking_history_service.dart';
import '../services/pose_analysis_service.dart';
import '../theme/app_colors.dart';
import '../web/web_camera_compat.dart';
import '../web/web_pose.dart';
import '../widgets/pose_skeleton_3d_painter.dart';
import '../widgets/pose_skeleton_painter.dart';
import '../widgets/api_key_dialog.dart';
import 'live_tracking_history_screen.dart';

class PoseTrackingScreen extends StatefulWidget {
  final VoidCallback onBackToHome;

  const PoseTrackingScreen({super.key, required this.onBackToHome});

  @override
  State<PoseTrackingScreen> createState() => _PoseTrackingScreenState();
}

class _PoseTrackingScreenState extends State<PoseTrackingScreen>
    with TickerProviderStateMixin {
  final ImagePicker _picker = ImagePicker();

  /// Owned here so the Save snackbar can jump to History without looking up a
  /// `DefaultTabController` (which lives below this widget in the tree).
  late TabController _poseTabController;

  File? _selectedMediaFile;
  Uint8List? _selectedMediaBytes;
  double? _selectedMediaAspectRatio;
  bool _isVideo = false;
  VideoPlayerController? _videoPlayerController;

  PoseAnalysisResult? _analysisResult;
  bool _isAnalyzing = false;
  String? _error;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  // Live camera squat tracking
  CameraController? _cameraController;

  /// Tracks the async teardown so a camera switch cannot lock the new
  /// controller before the old one has released the shared CameraX lock.
  Future<void>? _cameraReleasePending;
  List<CameraDescription> _availableCameras = const [];
  CameraDescription? _activeCameraDescription;
  String? _activeCameraName;
  bool _mirrorLiveCamera = false;
  bool _isLiveTracking = false;
  bool _isFinalizingLive = false;
  DateTime? _sessionStartedAt;
  bool _hasSavedSession = false;
  bool _isProcessingFrame = false;
  bool _isStreamingLiveFrames = false;
  bool _recordingOwnsFrameStream = false;
  bool _recordingFallbackUsed = false;
  int _liveFrameCount = 0;
  DateTime? _lastLiveFrameAt;
  Timer? _frameWatchdogTimer;
  String? _liveDetectionStatus;

  /// Additional rotation applied to stored landmarks before painting.
  /// CameraPreview and MoveNet already share the upright source coordinate
  /// space on current sessions; legacy replay sessions carry their own value.
  int _liveStreamRotationDegrees = 0;

  /// Orbit angles for the separate 3D skeleton viewport. Keeping these in the
  /// screen state lets the 2D camera overlay stay locked to the recorded frame
  /// while the user rotates only the 3D view.
  double _pose3DYaw = 0;
  double _pose3DPitch = -0.08;

  /// Kept after teardown so an explicit Save records the orientation used for
  /// this session's skeletons even after the controller is released.
  int _lastSessionRotationDegrees = 0;

  /// Counters never consume held or jumping landmarks. The overlay still
  /// follows every fresh detection, but activity needs a continuous subject.
  final LivePoseStabilityGate _poseStabilityGate = LivePoseStabilityGate();

  // Recorded camera video for the current (or just-stopped) session.
  String? _recordedVideoPath;
  String? _recordedVideoBase64;
  String? _recordedVideoMimeType;
  DateTime? _videoRecordingStartedAt;
  DateTime? _lastPoseFrameRecordedAt;
  List<PoseReplayFrame> _livePoseFrames = <PoseReplayFrame>[];
  List<PoseKeypoint> _liveKeypoints = const [];
  int _squatCount = 0;
  double _lastKneeAngle = 180;
  double _lastElbowAngle = 180;
  String _liveFeedback = 'Stand in frame and start moving';

  // Live exercise identification from tracked landmark motion
  final LiveExerciseClassifier _exerciseClassifier = LiveExerciseClassifier();
  String _liveExerciseName = LiveExerciseKind.unknown.name;
  LiveExerciseCategory _liveExerciseCategory = LiveExerciseCategory.unknown;
  double _minKneeAngleSeen = 180;
  double _minElbowAngleSeen = 180;
  int _curlCount = 0;
  int _pushupCount = 0;
  int _coreCount = 0;

  /// Rep count for the exercise currently on screen, including the new neck,
  /// shoulder, back, tricep, chest and leg patterns that have no legacy field.
  int _currentRepCount = 0;

  // Real-time landmark tracking on a playing video stream
  final GlobalKey _videoBoundaryKey = GlobalKey();
  Timer? _videoFrameTimer;
  bool _isProcessingVideoFrame = false;
  String? _videoTrackStatus;
  bool _videoEnded = false;

  // Replay landmarks are sampled at 5 fps and capped so a long session cannot
  // bloat the encrypted history JSON (3600 samples = 12 minutes at 5 fps).
  static const Duration _poseReplayFrameInterval = Duration(milliseconds: 200);
  static const int _maxPoseReplayFrames = 3600;

  // Preset demo workouts for testing
  static const _demoExercises = [
    {
      'name': 'Barbell Back Squat',
      'emoji': '🏋️',
      'description': 'Primary lower body compound movement. Deep hip flexion with upright torso and vertical bar path.',
      'confidence': 'High (98%)',
      'muscles': 'Primary: Quadriceps, Gluteus Maximus | Secondary: Hamstrings, Core, Erector Spinae',
      'keyPoints': [
        'Knee and hip flexion reach optimal parallel depth below 90 degrees',
        'Torso angle stays consistent with neutral spinal curvature',
        'Weight balanced evenly through mid-foot and heel',
      ],
      'formTips': [
        'Brace abdominal wall creating 360-degree intra-abdominal pressure',
        'Drive knees slightly outward tracking over 2nd & 3rd toes',
        'Lead ascent with chest and hips rising at the same speed',
      ],
      'keypoints': [
        PoseKeypoint(name: 'head', x: 0.50, y: 0.10, confidence: 0.98),
        PoseKeypoint(name: 'left_shoulder', x: 0.38, y: 0.24, confidence: 0.95),
        PoseKeypoint(
          name: 'right_shoulder',
          x: 0.62,
          y: 0.24,
          confidence: 0.95,
        ),
        PoseKeypoint(name: 'left_elbow', x: 0.30, y: 0.36, confidence: 0.90),
        PoseKeypoint(name: 'right_elbow', x: 0.70, y: 0.36, confidence: 0.90),
        PoseKeypoint(name: 'left_wrist', x: 0.34, y: 0.28, confidence: 0.88),
        PoseKeypoint(name: 'right_wrist', x: 0.66, y: 0.28, confidence: 0.88),
        PoseKeypoint(name: 'left_hip', x: 0.40, y: 0.52, confidence: 0.94),
        PoseKeypoint(name: 'right_hip', x: 0.60, y: 0.52, confidence: 0.94),
        PoseKeypoint(name: 'left_knee', x: 0.32, y: 0.73, confidence: 0.92),
        PoseKeypoint(name: 'right_knee', x: 0.68, y: 0.73, confidence: 0.92),
        PoseKeypoint(name: 'left_ankle', x: 0.36, y: 0.92, confidence: 0.90),
        PoseKeypoint(name: 'right_ankle', x: 0.64, y: 0.92, confidence: 0.90),
      ],
    },
    {
      'name': 'Standard Push-Up',
      'emoji': '💪',
      'description': 'Fundamental upper body horizontal pushing exercise engaging chest, anterior deltoids, and core stabilizers.',
      'confidence': 'High (96%)',
      'muscles': 'Primary: Pectoralis Major, Triceps Brachii | Secondary: Anterior Deltoids, Core',
      'keyPoints': [
        'Rigid plank line maintained from cervical spine to heels',
        'Humeral abduction angle maintained at safe ~45 degrees',
        'Full range of motion achieved with chest 1-2 inches above ground',
      ],
      'formTips': [
        'Squeeze glutes and engage rectus abdominis to avoid lumbar hyperextension',
        'Push floor away actively at lockout to achieve scapular protraction',
        'Maintain neutral neck gazing 6 inches in front of hands',
      ],
      'keypoints': [
        PoseKeypoint(name: 'head', x: 0.16, y: 0.40, confidence: 0.95),
        PoseKeypoint(name: 'left_shoulder', x: 0.32, y: 0.37, confidence: 0.93),
        PoseKeypoint(
          name: 'right_shoulder',
          x: 0.32,
          y: 0.53,
          confidence: 0.93,
        ),
        PoseKeypoint(name: 'left_elbow', x: 0.46, y: 0.30, confidence: 0.88),
        PoseKeypoint(name: 'right_elbow', x: 0.46, y: 0.60, confidence: 0.88),
        PoseKeypoint(name: 'left_wrist', x: 0.54, y: 0.28, confidence: 0.85),
        PoseKeypoint(name: 'right_wrist', x: 0.54, y: 0.62, confidence: 0.85),
        PoseKeypoint(name: 'left_hip', x: 0.66, y: 0.38, confidence: 0.91),
        PoseKeypoint(name: 'right_hip', x: 0.66, y: 0.52, confidence: 0.91),
        PoseKeypoint(name: 'left_knee', x: 0.80, y: 0.37, confidence: 0.89),
        PoseKeypoint(name: 'right_knee', x: 0.80, y: 0.53, confidence: 0.89),
        PoseKeypoint(name: 'left_ankle', x: 0.92, y: 0.36, confidence: 0.84),
        PoseKeypoint(name: 'right_ankle', x: 0.92, y: 0.54, confidence: 0.84),
      ],
    },
    {
      'name': 'Conventional Deadlift',
      'emoji': '⚡',
      'description': 'Posterior chain powerhouse movement. Posterior hip hinge pattern with strict neutral spine extension.',
      'confidence': 'High (97%)',
      'muscles': 'Primary: Hamstrings, Gluteus, Erector Spinae | Secondary: Latissimus Dorsi, Forearms',
      'keyPoints': [
        'Hinge initiated by driving hips backward while knees remain softly flexed',
        'Scapulae positioned directly over barbell during setup',
        'Full lockout with hips and knees extending simultaneously',
      ],
      'formTips': [
        'Pull slack out of barbell before driving away from floor',
        'Keep bar in continuous contact with shins and thighs',
        'Engage lats by imagining squeezing oranges in armpits',
      ],
      'keypoints': [
        PoseKeypoint(name: 'head', x: 0.50, y: 0.12, confidence: 0.96),
        PoseKeypoint(name: 'left_shoulder', x: 0.39, y: 0.26, confidence: 0.94),
        PoseKeypoint(
          name: 'right_shoulder',
          x: 0.61,
          y: 0.26,
          confidence: 0.94,
        ),
        PoseKeypoint(name: 'left_elbow', x: 0.35, y: 0.44, confidence: 0.89),
        PoseKeypoint(name: 'right_elbow', x: 0.65, y: 0.44, confidence: 0.89),
        PoseKeypoint(name: 'left_wrist', x: 0.36, y: 0.60, confidence: 0.87),
        PoseKeypoint(name: 'right_wrist', x: 0.64, y: 0.60, confidence: 0.87),
        PoseKeypoint(name: 'left_hip', x: 0.43, y: 0.51, confidence: 0.95),
        PoseKeypoint(name: 'right_hip', x: 0.57, y: 0.51, confidence: 0.95),
        PoseKeypoint(name: 'left_knee', x: 0.41, y: 0.73, confidence: 0.90),
        PoseKeypoint(name: 'right_knee', x: 0.59, y: 0.73, confidence: 0.90),
        PoseKeypoint(name: 'left_ankle', x: 0.40, y: 0.91, confidence: 0.88),
        PoseKeypoint(name: 'right_ankle', x: 0.60, y: 0.91, confidence: 0.88),
      ],
    },
  ];

  int _demoIndex = 0;

  @override
  void initState() {
    super.initState();
    _poseTabController = TabController(length: 2, vsync: this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.95, end: 1.05).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    // Load TF.js / MoveNet while the user is still choosing media, so the
    // first tracked video frame does not stall the UI for several seconds.
    if (kIsWeb) unawaited(WebPoseService.ensureInitialized());
  }

  @override
  void dispose() {
    _poseTabController.dispose();
    _pulseController.dispose();
    _videoFrameTimer?.cancel();
    _videoPlayerController?.removeListener(_onVideoUpdate);
    _stopLiveTracking();
    _videoPlayerController?.dispose();
    WebPoseService.clearVideoSource();
    super.dispose();
  }

  void _stopLiveTracking() {
    final controller = _cameraController;
    _frameWatchdogTimer?.cancel();
    _frameWatchdogTimer = null;
    _cameraController = null;
    _activeCameraDescription = null;
    _isLiveTracking = false;
    _isProcessingFrame = false;
    if (controller != null) {
      final release = _releaseCamera(controller);
      _cameraReleasePending = release;
      unawaited(release);
    }
    _recordingOwnsFrameStream = false;
    _recordingFallbackUsed = false;
    _liveStreamRotationDegrees = 0;
    _poseStabilityGate.reset();
  }

  /// Stops the frame stream before disposing the controller. Web frame capture
  /// uses the canvas fallback (see [WebCameraCompat]), so there is no
  /// MediaStreamTrackProcessor frame left open when the camera is torn down.
  Future<void> _releaseCamera(CameraController controller) async {
    // A callback-owned recording keeps the plugin's image-analysis subscription
    // alive internally; calling stopImageStream() on it would tear down the
    // stream the detector still needs.
    if (_isStreamingLiveFrames && !_recordingOwnsFrameStream) {
      try {
        await controller.stopImageStream();
      } catch (_) {}
      _isStreamingLiveFrames = false;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await _unlockLiveOrientation(controller);
    try {
      await controller.dispose();
    } catch (_) {}
  }

  /// CameraX can keep a capture-orientation lock across controller instances,
  /// so release it even though new sessions no longer request one.
  Future<void> _unlockLiveOrientation(CameraController controller) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await controller.unlockCaptureOrientation();
    } catch (_) {}
  }

  bool get _hasRecordedVideo =>
      (_recordedVideoPath != null && _recordedVideoPath!.isNotEmpty) ||
      (_recordedVideoBase64 != null && _recordedVideoBase64!.isNotEmpty);

  /// Finalises the camera recording into data that can be saved with the
  /// session. Web blob URLs die with the page, so those bytes are kept as
  /// base64; native recordings are copied into app documents.
  Future<void> _finalizeVideoRecording(CameraController controller) async {
    if (!controller.value.isRecordingVideo) return;
    try {
      final video = await controller.stopVideoRecording();
      final bytes = await video.readAsBytes();
      if (kIsWeb) {
        _recordedVideoBase64 = base64Encode(bytes);
        _recordedVideoMimeType = video.mimeType;
      } else {
        Directory directory;
        if (Platform.isAndroid) {
          final ext = await getExternalStorageDirectory();
          if (ext != null) {
            // Android/media/<package>/live_tracking (visible media location)
            final mediaPath = ext.path.replaceFirst(
              RegExp(r'/Android/data/[^/]+/files?'),
              '/Android/media/com.insectcs.workoutapp',
            );
            directory = Directory('$mediaPath/live_tracking');
          } else {
            directory = await getApplicationDocumentsDirectory();
          }
        } else {
          directory = await getApplicationDocumentsDirectory();
        }
        if (!await directory.exists()) {
          await directory.create(recursive: true);
        }
        final extension = video.mimeType == 'video/mp4' ? 'mp4' : 'webm';
        final file = File(
          '${directory.path}/live_tracking_'
          '${DateTime.now().microsecondsSinceEpoch}.$extension',
        );
        await file.writeAsBytes(bytes);
        _recordedVideoPath = file.path;
        _recordedVideoMimeType = video.mimeType;
      }
    } catch (e) {
      debugPrint('Could not save live tracking video: $e');
    } finally {
      _videoRecordingStartedAt = null;
    }
  }

  List<PoseKeypointSnapshot> _keypointSnapshots(List<PoseKeypoint> keypoints) {
    return keypoints
        .map(
          (point) => PoseKeypointSnapshot(
            name: point.name,
            x: point.x,
            y: point.y,
            confidence: point.confidence,
            z: point.z,
          ),
        )
        .toList();
  }

  /// Stores a compact skeleton sample timed against the replay video. Frames
  /// are throttled to 5 fps and skipped when only recording is available.
  void _recordPoseFrame(List<PoseKeypoint> keypoints) {
    final recordingStartedAt = _videoRecordingStartedAt;
    if (recordingStartedAt == null ||
        keypoints.isEmpty ||
        _livePoseFrames.length >= _maxPoseReplayFrames) {
      return;
    }

    final now = DateTime.now();
    final last = _lastPoseFrameRecordedAt;
    if (last != null && now.difference(last) < _poseReplayFrameInterval) {
      return;
    }

    final tMs = now.difference(recordingStartedAt).inMilliseconds;
    if (tMs < 0) return;

    final frame = PoseReplayFrame.fromSnapshots(
      tMs,
      _keypointSnapshots(keypoints),
    );
    if (frame == null) return;

    _lastPoseFrameRecordedAt = now;
    _livePoseFrames.add(frame);
  }

  /// Snapshots the current live session into device-local history. The explicit
  /// Save button uses this while or after tracking; [allowVideoOnly] lets Stop
  /// keep a recorded session even when no pose was detected.
  bool _persistCompletedSession({bool allowVideoOnly = false}) {
    final startedAt = _sessionStartedAt;
    if (_hasSavedSession || startedAt == null) return false;

    final noTracking =
        allowVideoOnly &&
        _identifiedRepCount == 0 &&
        _liveKeypoints.isEmpty &&
        _livePoseFrames.isEmpty;

    // Ignore empty sessions unless they carry a recorded video.
    if (!noTracking &&
        _identifiedRepCount == 0 &&
        _liveExerciseName == LiveExerciseKind.unknown.name &&
        !_hasRecordedVideo &&
        _livePoseFrames.isEmpty) {
      return false;
    }

    final session = LiveTrackingSession(
      id: 'live-${DateTime.now().microsecondsSinceEpoch}',
      startedAt: startedAt,
      endedAt: DateTime.now(),
      exerciseName: noTracking ? 'No live tracking' : _liveExerciseName,
      repCount: _identifiedRepCount,
      squatCount: _squatCount,
      curlCount: _curlCount,
      pushupCount: _pushupCount,
      coreCount: _coreCount,
      kneeAngle: _lastKneeAngle,
      elbowAngle: _lastElbowAngle,
      minKneeAngle: _minKneeAngleSeen == 180 ? null : _minKneeAngleSeen,
      minElbowAngle: _minElbowAngleSeen == 180 ? null : _minElbowAngleSeen,
      feedback: noTracking
          ? 'No live tracking happened. The captured camera video is saved below.'
          : _liveFeedback,
      engine: kIsWeb ? 'MoveNet (TF.js)' : 'ML Kit',
      cameraName: _activeCameraName,
      keypoints: _keypointSnapshots(_liveKeypoints),
      videoPath: _recordedVideoPath,
      videoBase64: _recordedVideoBase64,
      videoMimeType: _recordedVideoMimeType,
      poseFrames: List<PoseReplayFrame>.from(_livePoseFrames),
      landmarksMirroredX: _mirrorLiveCamera,
      streamRotationDegrees: _lastSessionRotationDegrees,
    );
    _sessionStartedAt = null;
    _hasSavedSession = true;
    unawaited(LiveTrackingHistoryStore.save(session));
    return true;
  }

  bool get _canSaveLiveSession =>
      _sessionStartedAt != null && !_hasSavedSession;

  Future<void> _saveLiveSession() async {
    // Finish the recording first so the saved session includes the captured
    // video, then snapshot the tracking data into history.
    if (_isLiveTracking) await _stopLiveTrackingSession();
    final wasAutoSaved = _hasSavedSession;
    final saved = _persistCompletedSession() || wasAutoSaved;
    setState(() {});
    if (!mounted) return;
    // Use the controller owned by this State. Looking up `DefaultTabController`
    // from `context` fails because that widget is a *descendant* of the screen,
    // and an exception here would also stop Flutter from dismissing the bar.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved
              ? 'Live tracking saved. Open the History tab to view it.'
              : 'No live tracking data to save yet.',
        ),
        action: saved
            ? SnackBarAction(
                label: 'View',
                onPressed: () {
                  if (!mounted) return;
                  _poseTabController.animateTo(1);
                },
              )
            : null,
        duration: const Duration(seconds: 3),
        showCloseIcon: true,
      ),
    );
  }

  /// Resets all live tracking counters and exercise identification state.
  void _resetLiveTrackingState() {
    PoseAnalysisService.resetLiveTracking();
    _poseStabilityGate.reset();
    _liveKeypoints = const [];
    _exerciseClassifier.reset();
    _squatCount = 0;
    _lastKneeAngle = 180;
    _lastElbowAngle = 180;
    _liveFeedback = 'Detecting landmarks...';
    _liveExerciseName = LiveExerciseKind.unknown.name;
    _liveExerciseCategory = LiveExerciseCategory.unknown;
    _minKneeAngleSeen = 180;
    _minElbowAngleSeen = 180;
    _curlCount = 0;
    _pushupCount = 0;
    _coreCount = 0;
    _currentRepCount = 0;
    _sessionStartedAt = null;
    _hasSavedSession = false;
    _liveDetectionStatus = null;
  }

  Future<void> _pickImage() async {
    _videoPlayerController?.pause();
    WebPoseService.clearVideoSource();
    try {
      final XFile? picked = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 88,
        maxWidth: 1080,
        maxHeight: 1080,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final aspectRatio = await _measureImageAspectRatio(bytes);
      if (!mounted) return;
      setState(() {
        _selectedMediaFile = kIsWeb ? null : File(picked.path);
        _selectedMediaBytes = bytes;
        _selectedMediaAspectRatio = aspectRatio;
        _isVideo = false;
        _analysisResult = null;
        _error = null;
      });
      await _analyzeCurrentMedia();
    } catch (e) {
      if (mounted) setState(() => _error = 'Error picking image: $e');
    }
  }

  Future<double?> _measureImageAspectRatio(Uint8List bytes) async {
    try {
      final codec = await dart_ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final width = frame.image.width;
      final height = frame.image.height;
      frame.image.dispose();
      codec.dispose();
      if (width <= 0 || height <= 0) return null;
      return width / height;
    } catch (_) {
      return null;
    }
  }

  /// Android gallery picks often return a `content://` URI rather than a file
  /// path. Passing that straight to `File()` mangles it into a `file://` URL
  /// that ExoPlayer cannot open, so use the dedicated content-uri controller.
  VideoPlayerController _createVideoController(XFile picked) {
    if (kIsWeb) return VideoPlayerController.networkUrl(Uri.parse(picked.path));
    final path = picked.path;
    if (path.startsWith('content://')) {
      return VideoPlayerController.contentUri(Uri.parse(path));
    }
    if (path.startsWith('file://')) {
      return VideoPlayerController.file(File.fromUri(Uri.parse(path)));
    }
    return VideoPlayerController.file(File(path));
  }

  Future<void> _pickVideo() async {
    _videoPlayerController?.pause();
    try {
      final XFile? picked = await _picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 2),
      );
      if (picked == null) return;

      // Show progress before the (potentially slow) player initialization.
      if (mounted) {
        setState(() {
          _isAnalyzing = true;
          _error = null;
          _videoTrackStatus = kIsWeb ? 'Loading video...' : null;
        });
      }

      _videoPlayerController?.removeListener(_onVideoUpdate);
      _videoPlayerController?.dispose();
      _videoPlayerController = null;
      WebPoseService.clearVideoSource();

      final VideoPlayerController controller = _createVideoController(picked);

      await controller.initialize();
      // No looping: playback stops at the end and a replay button appears.
      controller.setLooping(false);
      controller.setVolume(0.0);
      controller.addListener(_onVideoUpdate);
      _videoPlayerController = controller;
      controller.play();

      // On web, attach the picked file's blob URL to a hidden <video>
      // element that the pose detector reads frames from (kept in sync
      // with the Flutter player below).
      if (kIsWeb) {
        WebPoseService.setVideoSource(picked.path);
      }

      // Video analysis is entirely local; reading the whole file into memory
      // here used to stall the UI for seconds and was never used.
      if (!mounted) return;
      setState(() {
        _selectedMediaFile = kIsWeb || picked.path.startsWith('content://')
            ? null
            : File(picked.path);
        _selectedMediaBytes = null;
        _selectedMediaAspectRatio = null;
        _isVideo = true;
        _videoPlayerController = controller;
        _videoEnded = false;
        _analysisResult = null;
        _error = null;
        _liveKeypoints = const [];
        _videoTrackStatus = kIsWeb
            ? (WebPoseService.lastStatus ?? 'Starting pose tracking...')
            : null;
        _resetLiveTrackingState();
      });

      await _analyzeCurrentMedia();
      // Start real-time landmark tracking on the playing video stream
      if (mounted) _startVideoFrameTracking();
    } catch (e) {
      _videoPlayerController?.removeListener(_onVideoUpdate);
      _videoPlayerController?.dispose();
      _videoPlayerController = null;
      WebPoseService.clearVideoSource();
      if (mounted) {
        setState(() {
          _isAnalyzing = false;
          _error =
              'Could not open this video on your device. '
              'Try a different MP4 file. Details: $e';
        });
      }
    }
  }

  /// Tracks video playback state: completion (for the replay button) and
  /// position sync for the hidden web detection video.
  void _onVideoUpdate() {
    if (!mounted) return;
    final controller = _videoPlayerController;
    if (controller == null || !controller.value.isInitialized) return;
    final value = controller.value;

    if (kIsWeb) {
      WebPoseService.syncPlayback(
        playing: value.isPlaying,
        positionSec: value.position.inMilliseconds / 1000.0,
      );
    }

    final ended =
        value.position >= value.duration &&
        value.duration > Duration.zero &&
        !value.isPlaying;
    if (ended && !_videoEnded) {
      setState(() => _videoEnded = true);
    } else if (!ended && _videoEnded) {
      // Seek back or replay resets the flag
      setState(() => _videoEnded = false);
    }
  }

  void _replayVideo() {
    final controller = _videoPlayerController;
    if (controller == null) return;
    controller.seekTo(Duration.zero).then((_) {
      controller.play();
    });
    setState(() {
      _videoEnded = false;
      _resetLiveTrackingState();
      _liveFeedback = 'Replaying - tracking restarted';
    });
  }

  Future<void> _takePhoto() async {
    _videoPlayerController?.pause();
    WebPoseService.clearVideoSource();
    try {
      final XFile? picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 88,
        maxWidth: 1080,
        maxHeight: 1080,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final aspectRatio = await _measureImageAspectRatio(bytes);
      if (!mounted) return;
      setState(() {
        _selectedMediaFile = kIsWeb ? null : File(picked.path);
        _selectedMediaBytes = bytes;
        _selectedMediaAspectRatio = aspectRatio;
        _isVideo = false;
        _analysisResult = null;
        _error = null;
      });
      await _analyzeCurrentMedia();
    } catch (e) {
      if (mounted) setState(() => _error = 'Camera unavailable: $e');
    }
  }

  /// Starts live camera tracking: the person performs an upper-body, lower-body
  /// or core exercise in front of the camera and landmarks plot in real time.
  ///
  /// Device cameras are enumerated first (which triggers the browser/platform
  /// permission prompt), and when more than one is detected the user chooses
  /// which one to use. Android uses bundled TFLite MoveNet, iOS uses ML Kit,
  /// and web uses TF.js MoveNet.
  Future<void> _startLiveExerciseTracking() async {
    _stopVideoFrameTracking();
    _videoPlayerController?.pause();
    _stopLiveTracking();
    _sessionStartedAt = null;
    _hasSavedSession = false;

    setState(() {
      _isAnalyzing = true;
      _error = null;
      _analysisResult = null;
    });

    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw Exception('No camera found on this device');
      }
      _availableCameras = cameras;

      if (!mounted) return;
      final camera = cameras.length == 1
          ? cameras.first
          : await _showCameraPicker(cameras);
      if (camera == null || !mounted) {
        setState(() => _isAnalyzing = false);
        return;
      }

      await _startLiveWithCamera(camera);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _isLiveTracking = false;
        _error = _describeCameraError(e);
      });
    }
  }

  /// Opens [camera] and starts streaming frames to the pose detector.
  Future<void> _startLiveWithCamera(CameraDescription camera) async {
    setState(() {
      _isAnalyzing = true;
      _error = null;
    });

    CameraController? controller;
    try {
      // Must run before the web Camera object is created: camera_web caches
      // MediaStreamTrackProcessor support in its constructor.
      WebCameraCompat.disableMediaStreamTrackProcessor();

      controller = CameraController(
        camera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: kIsWeb
            ? ImageFormatGroup.unknown
            : Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );

      await controller.initialize();
      // camera_web throws if the browser has no torch constraint, even for
      // FlashMode.off - flash control is only meaningful on native devices.
      if (!kIsWeb) {
        await controller.setFlashMode(FlashMode.off);
      }

      // Do not force landscapeLeft. CameraPreview applies preview rotation
      // itself, and CameraX's ImageAnalysis rotation metadata is accounted for
      // before MoveNet receives pixels. Keep overlay coordinates in the same
      // upright source frame CameraPreview renders. Sensor orientation, actual
      // frame target rotation, device orientation, and rear/front convention
      // are tracked separately; no hard-coded landscape transform is applied.
      _liveStreamRotationDegrees = 0;

      if (!mounted) {
        unawaited(_releaseCamera(controller));
        return;
      }

      // Publish the active camera *before* the frame stream starts. Previously
      // the controller was only stored after video recording had started, so
      // every early frame was dropped by _processLiveFrame.
      setState(() {
        _recordedVideoPath = null;
        _recordedVideoBase64 = null;
        _recordedVideoMimeType = null;
        _videoRecordingStartedAt = null;
        _lastPoseFrameRecordedAt = null;
        _livePoseFrames = <PoseReplayFrame>[];
        _cameraController = controller;
        _activeCameraDescription = camera;
        _isLiveTracking = true;
        _isAnalyzing = false;
        _isVideo = false;
        _selectedMediaFile = null;
        _selectedMediaBytes = null;
        _selectedMediaAspectRatio = null;
        _activeCameraName = _displayCameraName(camera);
        _mirrorLiveCamera = camera.lensDirection == CameraLensDirection.front;
        _liveKeypoints = const [];
        _liveFrameCount = 0;
        _lastSessionRotationDegrees = _liveStreamRotationDegrees;
        _lastLiveFrameAt = DateTime.now();
        _recordingOwnsFrameStream = false;
        _recordingFallbackUsed = false;
        _resetLiveTrackingState();
        _sessionStartedAt = DateTime.now();
        _liveFeedback = 'Stand in frame and start exercising';
      });

      if (!kIsWeb && Platform.isAndroid) {
        // camera_android_camerax unbinds ImageAnalysis when a plain recording
        // starts. Passing the stream callback to the recording keeps the same
        // frames feeding both the MP4 and MoveNet on hardware level < 3.
        try {
          await controller.startVideoRecording(onAvailable: _processLiveFrame);
          _recordingOwnsFrameStream = true;
          _videoRecordingStartedAt = DateTime.now();
          _lastPoseFrameRecordedAt = null;
        } catch (e) {
          // A plain recording would unbind CameraX image analysis again. Keep
          // MoveNet alive and save the session without a replay video instead.
          debugPrint('Recording with frame callback unavailable: $e');
          await controller.startImageStream(_processLiveFrame);
          _isStreamingLiveFrames = true;
          if (mounted) {
            setState(() {
              _liveDetectionStatus = 'Tracking without video on this device';
            });
          }
        }
      } else {
        await controller.startImageStream(_processLiveFrame);
        _isStreamingLiveFrames = true;
        // Recording is optional. Starting it must not delay the frame stream or
        // the live UI on devices where opening a video session is slow.
        unawaited(_startRecordingIfPossible(controller));
      }
      _startFrameWatchdog();
    } catch (e) {
      _isStreamingLiveFrames = false;
      _cameraController = null;
      _activeCameraDescription = null;
      _liveStreamRotationDegrees = 0;
      if (controller != null) unawaited(_releaseCamera(controller));
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _isLiveTracking = false;
        _error = _describeCameraError(e);
      });
    }
  }

  /// Starts the history recording without blocking live pose tracking. Devices
  /// that cannot stream frames and record at the same time simply save a
  /// session without a replay video.
  Future<void> _startRecordingIfPossible(CameraController controller) async {
    try {
      await controller.startVideoRecording();
      // Pose samples are timed from the recording, not from camera startup:
      // recording begins asynchronously after the frame stream is already live.
      if (mounted) {
        _videoRecordingStartedAt = DateTime.now();
        _lastPoseFrameRecordedAt = null;
      }
    } catch (e) {
      debugPrint('Live video recording unavailable: $e');
    }
  }

  /// Warns only when the camera transport itself stalls. Pose detection being
  /// empty is a different state and is reported by [_processLiveFrame].
  void _startFrameWatchdog() {
    _frameWatchdogTimer?.cancel();
    _lastLiveFrameAt = DateTime.now();
    _frameWatchdogTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_isLiveTracking || _cameraController == null) return;
      final last = _lastLiveFrameAt;
      if (last == null ||
          DateTime.now().difference(last) < const Duration(seconds: 3)) {
        return;
      }
      if (_recordingOwnsFrameStream && !_recordingFallbackUsed) {
        unawaited(_recoverFromBlockedRecording(_cameraController!));
      } else if (!mounted) {
        return;
      } else if (_liveFrameCount == 0) {
        setState(() {
          _liveDetectionStatus = 'No camera frames received';
          _liveFeedback = 'Camera frames are unavailable on this device';
        });
      }
    });
  }

  /// If a device cannot stream frames while recording, drop the video and keep
  /// MoveNet tracking alive. This never changes the lens or camera settings.
  Future<void> _recoverFromBlockedRecording(CameraController controller) async {
    _recordingFallbackUsed = true;
    try {
      if (controller.value.isRecordingVideo) {
        await controller.stopVideoRecording();
      }
    } catch (_) {}
    _recordingOwnsFrameStream = false;
    try {
      await controller.startImageStream(_processLiveFrame);
      _isStreamingLiveFrames = true;
      _lastLiveFrameAt = DateTime.now();
      if (mounted) {
        setState(() {
          _liveDetectionStatus = 'Tracking without video on this device';
          _liveFeedback = 'Stand in frame and start squatting';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _liveDetectionStatus = 'Camera frames stopped: $e');
      }
    }
  }

  /// Shows the cameras detected on this device and lets the user pick one.
  Future<CameraDescription?> _showCameraPicker(
    List<CameraDescription> cameras, {
    CameraDescription? current,
  }) {
    return showDialog<CameraDescription>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF141A24),
        title: Text(
          'Select camera',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppColors.textLight,
          ),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${cameras.length} camera${cameras.length == 1 ? '' : 's'} detected on this device',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textSlate,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final camera in cameras)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            backgroundColor: AppColors.orangeBorder,
                            child: Icon(
                              _cameraIcon(camera.lensDirection),
                              color: AppColors.primaryOrange,
                              size: 18,
                            ),
                          ),
                          title: Text(
                            _displayCameraName(camera),
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              color: AppColors.textLight,
                            ),
                          ),
                          subtitle: Text(
                            _cameraDirectionLabel(camera.lensDirection),
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppColors.textSlate,
                            ),
                          ),
                          trailing: camera == current
                              ? Icon(
                                  Icons.check_circle,
                                  color: AppColors.emerald,
                                )
                              : null,
                          onTap: () => Navigator.of(dialogContext).pop(camera),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  /// Re-opens the camera picker so the user can switch between detected
  /// cameras without stopping the tracking session.
  Future<void> _switchCamera() async {
    if (_availableCameras.length < 2) {
      try {
        _availableCameras = await availableCameras();
      } catch (_) {}
    }
    if (!mounted) return;
    if (_availableCameras.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Only one camera is available')),
      );
      return;
    }

    final current = _cameraController?.description;
    final camera = await _showCameraPicker(_availableCameras, current: current);
    if (camera == null || !mounted || camera == current) return;

    _stopLiveTracking();
    // CameraX keeps the capture-orientation lock on a shared platform instance;
    // let the old controller release it before locking the replacement camera.
    final release = _cameraReleasePending;
    if (release != null) await release;
    await _startLiveWithCamera(camera);
  }

  IconData _cameraIcon(CameraLensDirection direction) {
    switch (direction) {
      case CameraLensDirection.front:
        return Icons.camera_front;
      case CameraLensDirection.back:
        return Icons.camera_rear;
      case CameraLensDirection.external:
        return Icons.videocam;
    }
  }

  String _cameraDirectionLabel(CameraLensDirection direction) {
    switch (direction) {
      case CameraLensDirection.front:
        return 'Front-facing';
      case CameraLensDirection.back:
        return 'Back-facing';
      case CameraLensDirection.external:
        return 'External / webcam';
    }
  }

  String _displayCameraName(CameraDescription camera) {
    final name = camera.name.trim();
    if (name.isNotEmpty) return name;
    return '${_cameraDirectionLabel(camera.lensDirection)} camera';
  }

  String _describeCameraError(Object error) {
    final detail = error.toString();
    final lower = detail.toLowerCase();
    if (lower.contains('denied') ||
        lower.contains('notallowed') ||
        lower.contains('permission')) {
      return 'Camera access was denied. Allow camera permission in your browser '
          'or device settings, then try again.';
    }
    if (lower.contains('notfound') || lower.contains('no camera')) {
      return 'No camera found on this device. Connect a camera and try again.';
    }
    if (lower.contains('notreadable') || lower.contains('trackstart')) {
      return 'The camera is busy or unavailable. Close other apps using it and '
          'try again.';
    }
    if (kIsWeb) {
      return 'Could not start live camera: $detail. Web cameras require HTTPS '
          '(or localhost) and browser permission.';
    }
    return 'Could not start live camera: $detail';
  }

  Future<void> _stopLiveTrackingSession() async {
    final controller = _cameraController;
    _cameraController = null;
    _activeCameraDescription = null;
    _isLiveTracking = false;
    _isProcessingFrame = false;
    if (mounted) setState(() => _isFinalizingLive = true);

    if (controller != null) {
      if (_isStreamingLiveFrames) {
        try {
          await controller.stopImageStream();
        } catch (_) {}
        _isStreamingLiveFrames = false;
      }
      await _finalizeVideoRecording(controller);
      await _unlockLiveOrientation(controller);
      try {
        await controller.dispose();
      } catch (_) {}
      // Give the web plugin a moment to release the stopped video track.
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    _frameWatchdogTimer?.cancel();
    _frameWatchdogTimer = null;
    _recordingOwnsFrameStream = false;
    _recordingFallbackUsed = false;
    _poseStabilityGate.reset();
    _stopVideoFrameTracking();
    WebPoseService.clearVideoSource();

    // A session with a recording but no detected pose still belongs in
    // history: it documents the captured video and says tracking did not run.
    if (_hasRecordedVideo &&
        _sessionStartedAt != null &&
        !_hasSavedSession &&
        _identifiedRepCount == 0 &&
        _liveKeypoints.isEmpty &&
        _livePoseFrames.isEmpty) {
      _persistCompletedSession(allowVideoOnly: true);
    }

    _liveStreamRotationDegrees = 0;
    if (!mounted) return;
    setState(() {
      _isFinalizingLive = false;
      _isVideo = false;
      _selectedMediaFile = null;
      _selectedMediaBytes = null;
      _selectedMediaAspectRatio = null;
      _analysisResult = null;
      // Keep the last keypoints and camera name so the explicit Save button
      // can still snapshot them after tracking has stopped.
    });
  }

  int _frameRotationDegrees(
    CameraController controller,
    CameraDescription camera,
  ) {
    final value = controller.value;
    // Match CameraPreview's applicable orientation. CameraX reports the
    // rotation that makes each raw analysis frame match this target.
    final targetOrientation = value.isRecordingVideo
        ? (value.recordingOrientation ??
              value.lockedCaptureOrientation ??
              value.deviceOrientation)
        : (value.previewPauseOrientation ??
              value.lockedCaptureOrientation ??
              value.deviceOrientation);
    return cameraFrameRotationDegrees(
      sensorOrientationDegrees: camera.sensorOrientation,
      targetRotationDegrees: deviceOrientationToTargetRotationDegrees(
        targetOrientation,
      ),
      isFrontFacing: camera.lensDirection != CameraLensDirection.back,
    );
  }

  Future<void> _processLiveFrame(CameraImage image) async {
    _lastLiveFrameAt = DateTime.now();
    _liveFrameCount++;
    if (_isProcessingFrame) return;
    _isProcessingFrame = true;

    try {
      final controller = _cameraController;
      final camera = _activeCameraDescription ?? controller?.description;
      if (controller == null ||
          !controller.value.isInitialized ||
          camera == null) {
        return;
      }

      final keypoints = kIsWeb
          ? await WebPoseService.detectFromCameraImageWeb(
              image,
              mirrorX: _mirrorLiveCamera,
            )
          : await PoseAnalysisService.detectFromCameraImage(
              image,
              camera: camera,
              mirrorX: _mirrorLiveCamera,
              frameRotationDegrees: !kIsWeb && Platform.isAndroid
                  ? _frameRotationDegrees(controller, camera)
                  : null,
            );

      if (!mounted) return;
      if (keypoints == null || keypoints.isEmpty) {
        final detail = kIsWeb
            ? null
            : PoseAnalysisService.lastNativeDetectionError;
        final moveNetDetail = kIsWeb
            ? null
            : PoseAnalysisService.lastMoveNetDiagnostics;
        // A missed frame must never leave the previous skeleton on screen or
        // keep a counter armed: both are the classic "landmarks generate
        // activity by themselves" symptom. Internal resets are separate from
        // rendered rebuilds; repeated empty frames with unchanged text do not
        // need to rebuild CameraPreview.
        _poseStabilityGate.reset();
        _exerciseClassifier.disarm();

        final String? nextDetectionStatus;
        final String nextFeedback;
        if (detail != null) {
          nextDetectionStatus = 'Detection issue: $detail';
          nextFeedback = 'Pose detection could not read this camera frame';
        } else if (moveNetDetail != null) {
          // A silent empty result is distinguishable from camera transport
          // failure without needing logcat on device.
          nextDetectionStatus =
              'MoveNet: $moveNetDetail · $_liveFrameCount frames';
          nextFeedback = 'No person detected - adjust position or lighting';
        } else {
          nextDetectionStatus = null;
          nextFeedback = 'No person detected - step back into frame';
        }

        final renderedStateChanged =
            _liveKeypoints.isNotEmpty ||
            _liveDetectionStatus != nextDetectionStatus ||
            _liveFeedback != nextFeedback;
        if (renderedStateChanged) {
          setState(() {
            _liveKeypoints = const [];
            _liveDetectionStatus = nextDetectionStatus;
            _liveFeedback = nextFeedback;
          });
        }
        return;
      }

      final now = DateTime.now();
      final stable = _poseStabilityGate.accept(keypoints, now);

      if (stable) {
        // One classifier owns identification and every rep counter, so the
        // displayed name and the counter can never disagree.
        _applyExerciseReading(_exerciseClassifier.update(keypoints, now));
        // Only confirmed poses reach the replay video.
        _recordPoseFrame(keypoints);
      }

      setState(() {
        _liveDetectionStatus = null;
        // Keypoints stay in detector coordinates for counters and history;
        // only the drawn overlay is rotated for the preview.
        _liveKeypoints = keypoints;
        if (!stable) {
          _liveFeedback = 'Stabilizing tracking on this person...';
        }
      });
    } catch (e) {
      debugPrint('Live frame processing error: $e');
      final nextDetectionStatus = 'Frame error: $e';
      if (mounted && _liveDetectionStatus != nextDetectionStatus) {
        setState(() => _liveDetectionStatus = nextDetectionStatus);
      }
    } finally {
      _isProcessingFrame = false;
    }
  }

  /// Copies a classifier reading into the visible UI and history state.
  void _applyExerciseReading(LiveExerciseReading reading) {
    _liveExerciseName = reading.kind.name;
    _liveExerciseCategory = reading.category;
    _liveFeedback = reading.feedback;
    _squatCount = _exerciseClassifier.countFor(LiveExerciseKind.squat);
    _curlCount = _exerciseClassifier.countFor(LiveExerciseKind.bicepCurl);
    _pushupCount = _exerciseClassifier.countFor(LiveExerciseKind.pushUp);
    _coreCount = _exerciseClassifier.countFor(LiveExerciseKind.crunch);
    // The classifier already returns the count for the identified kind, so new
    // exercise groups work without adding another per-family field.
    _currentRepCount = reading.repCount;
    final knee = reading.kneeAngle;
    final elbow = reading.elbowAngle;
    if (knee != null) {
      _lastKneeAngle = knee;
      if (knee < _minKneeAngleSeen) _minKneeAngleSeen = knee;
    }
    if (elbow != null) {
      _lastElbowAngle = elbow;
      if (elbow < _minElbowAngleSeen) _minElbowAngleSeen = elbow;
    }
  }

  /// Starts sampling frames from the playing video stream and re-detecting
  /// landmarks on each sample with ML Kit. Detection is per-frame and
  /// subject-agnostic: it re-identifies whatever person(s) appear in the
  /// video and re-plots the skeleton in real time as they move.
  void _startVideoFrameTracking() {
    _videoFrameTimer?.cancel();
    _videoFrameTimer = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _captureAndTrackVideoFrame(),
    );
  }

  void _stopVideoFrameTracking() {
    _videoFrameTimer?.cancel();
    _videoFrameTimer = null;
  }

  Future<void> _captureAndTrackVideoFrame() async {
    final controller = _videoPlayerController;
    if (controller == null ||
        !controller.value.isInitialized ||
        !controller.value.isPlaying ||
        _isProcessingVideoFrame) {
      return;
    }

    _isProcessingVideoFrame = true;
    try {
      // On web, RepaintBoundary.toImage() cannot capture the video platform
      // view (frames come out blank), so we detect directly on the <video>
      // element. On mobile we capture the frame and run ML Kit on the PNG.
      final List<PoseKeypoint>? keypoints;
      if (kIsWeb) {
        keypoints = await WebPoseService.detectFromVideoElement();
      } else {
        final boundary =
            _videoBoundaryKey.currentContext?.findRenderObject()
                as RenderRepaintBoundary?;
        if (boundary == null || !boundary.attached) return;
        final image = await boundary.toImage(pixelRatio: 1.0);
        final byteData = await image.toByteData(
          format: dart_ui.ImageByteFormat.png,
        );
        image.dispose();
        if (byteData == null || !mounted) return;
        keypoints = await PoseAnalysisService.detectFromVideoFrameBytes(
          byteData.buffer.asUint8List(),
        );
      }
      if (!mounted) return;

      if (keypoints != null && keypoints.isNotEmpty) {
        final detected = keypoints;
        _applyExerciseReading(_exerciseClassifier.update(detected));
        setState(() {
          _liveKeypoints = detected;
          _videoTrackStatus = null;
        });
      } else if (kIsWeb) {
        // Surface engine status so tracking problems are visible on screen
        final status = WebPoseService.lastStatus;
        if (status != null && status != _videoTrackStatus) {
          setState(() => _videoTrackStatus = status);
        }
      }
      // If detection returns null (no person / detection hiccup), keep the
      // previous skeleton for one tick to avoid flicker.
    } catch (e) {
      debugPrint('Video frame tracking error: $e');
    } finally {
      _isProcessingVideoFrame = false;
    }
  }

  void _cycleDemoExercise() {
    _videoPlayerController?.pause();
    _stopVideoFrameTracking();
    WebPoseService.clearVideoSource();
    final demo = _demoExercises[_demoIndex % _demoExercises.length];
    _demoIndex++;
    final kpList = demo['keypoints'] as List<PoseKeypoint>;

    setState(() {
      _selectedMediaFile = null;
      _selectedMediaBytes = null;
      _selectedMediaAspectRatio = null;
      _isVideo = false;
      _error = null;
      _analysisResult = PoseAnalysisResult(
        exerciseName: demo['name'] as String,
        confidence: demo['confidence'] as String,
        description: demo['description'] as String,
        keyPoints: (demo['keyPoints'] as List<String>),
        formTips: (demo['formTips'] as List<String>),
        musclesWorked: demo['muscles'] as String,
        detectedKeypoints: kpList,
        engineUsed: 'ML Kit Biomechanics Engine',
      );
    });
  }

  Future<void> _analyzeCurrentMedia() async {
    // Web video paths are blob URLs with no local File; video analysis is
    // local landmark tracking and does not need the raw bytes.
    if (!_isVideo &&
        _selectedMediaBytes == null &&
        _selectedMediaFile == null) {
      return;
    }
    if (!mounted) return;

    // Live video tracking runs locally; still-image analysis uses Gemini and
    // needs a validated key. Capture a BuildContext while mounted: reading
    // State.context after an await would throw if the screen was popped.
    if (!_isVideo) {
      final analysisContext = context;
      final allowed = await ensureAiAccess(analysisContext);
      if (!allowed || !mounted) return;
    }

    setState(() {
      _isAnalyzing = true;
      _error = null;
    });

    try {
      PoseAnalysisResult result;
      if (_isVideo) {
        // Don't base64-encode whole videos to the cloud API - that takes
        // minutes on web and is the cause of the endless "analyzing" state.
        // Video exercise ID is derived from live per-frame landmark tracking
        // instead, which starts immediately.
        result = PoseAnalysisResult(
          exerciseName: 'Live Video Exercise',
          confidence: 'Tracking',
          description:
              'Analyzing movement from live per-frame landmark tracking. '
              'The skeleton overlay follows the subject in the video in real time.',
          keyPoints: const [
            'Landmark tracking runs locally on every captured frame',
            'Skeleton re-detects any subject in the stream automatically',
            'Squat reps are counted from live knee-angle analysis',
          ],
          formTips: const [
            'Keep the full body visible in the video for accurate tracking',
            'Ensure good lighting so landmark confidence stays high',
            'Squat below parallel to register a full rep',
          ],
          musclesWorked: 'Primary: Quadriceps, Gluteus Maximus | Secondary: Hamstrings, Core',
          detectedKeypoints: const [],
          engineUsed: kIsWeb
              ? 'MoveNet (TF.js) Real-time Tracking'
              : 'Google ML Kit Real-time Tracking',
        );
      } else if (_selectedMediaBytes != null) {
        result = await PoseAnalysisService.analyzeImageBytes(
          _selectedMediaBytes!,
          mimeType: 'image/jpeg',
        );
      } else {
        result = await PoseAnalysisService.analyzeImage(_selectedMediaFile!);
      }

      setState(() {
        _analysisResult = result;
        _isAnalyzing = false;
      });
    } catch (e) {
      setState(() {
        _isAnalyzing = false;
        _error =
            'Analysis failed: ${e.toString().replaceAll('Exception: ', '')}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            _buildPoseTabs(),
            Expanded(
              child: TabBarView(
                controller: _poseTabController,
                children: [
                  SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    child: Column(
                      children: [
                        const SizedBox(height: 16),
                        _buildInputControls(),
                        if (_isAnalyzing) ...[
                          const SizedBox(height: 24),
                          _buildAnalyzingIndicator(),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 16),
                          _buildErrorCard(),
                        ],
                        if (_selectedMediaFile != null ||
                            _selectedMediaBytes != null ||
                            (_isVideo && _videoPlayerController != null) ||
                            _isLiveTracking) ...[
                          const SizedBox(height: 16),
                          _isLiveTracking
                              ? _buildLiveTrackingPreview()
                              : _buildMediaPreview(),
                          if (_isLiveTracking) ...[
                            const SizedBox(height: 12),
                            _buildPose3DViewport(),
                          ],
                          if (_isLiveTracking ||
                              (_isVideo && _videoPlayerController != null)) ...[
                            const SizedBox(height: 14),
                            _buildLiveStatsCard(),
                          ],
                        ],
                        if (_analysisResult != null) ...[
                          const SizedBox(height: 20),
                          _buildResultSection(),
                        ],
                        if (_selectedMediaFile == null &&
                            _selectedMediaBytes == null &&
                            _analysisResult == null &&
                            !_isAnalyzing &&
                            !_isLiveTracking)
                          _buildEmptyState(),
                      ],
                    ),
                  ),
                  const LiveTrackingHistoryScreen(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPoseTabs() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: TabBar(
        controller: _poseTabController,
        indicatorColor: AppColors.primaryOrange,
        indicatorWeight: 3,
        labelColor: AppColors.primaryOrange,
        unselectedLabelColor: AppColors.textSlate,
        labelStyle: TextStyle(
          fontFamily: 'SpaceGrotesk',
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
        tabs: [
          Tab(text: 'Live Tracking'),
          Tab(text: 'History'),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: widget.onBackToHome,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Icon(
                Icons.arrow_back_ios_new,
                color: AppColors.textSlate,
                size: 16,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'POSE TRACKING',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textWhite,
                    letterSpacing: 1.5,
                  ),
                ),
                Text(
                  'Live Camera • Real-time Landmark Tracking',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.orangeSoft,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.orangeBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome,
                  color: AppColors.primaryOrange,
                  size: 12,
                ),
                const SizedBox(width: 4),
                Text(
                  'ML KIT',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryOrange,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputControls() {
    return Column(
      children: [
        // Primary media action buttons
        Row(
          children: [
            Expanded(
              child: _buildActionButton(
                icon: Icons.image_outlined,
                label: 'Image',
                subtitle: 'Photo/Gallery',
                onTap: _pickImage,
                isPrimary: false,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildActionButton(
                icon: Icons.videocam_outlined,
                label: 'Video',
                subtitle: 'User Movement',
                onTap: _pickVideo,
                isPrimary: false,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildActionButton(
                icon: Icons.camera_alt_outlined,
                label: 'Camera',
                subtitle: 'Snap Live',
                onTap: _takePhoto,
                isPrimary: false,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // Live Exercise Tracking button (replaces the bundled test workout video)
        GestureDetector(
          onTap: _isFinalizingLive
              ? null
              : _isLiveTracking
              ? _stopLiveTrackingSession
              : _startLiveExerciseTracking,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF24160E), Color(0xFF141A24)],
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _isLiveTracking
                    ? AppColors.emerald
                    : AppColors.orangeBorder,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: _isLiveTracking
                        ? AppColors.rose
                        : AppColors.primaryOrange,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    _isLiveTracking ? Icons.stop : Icons.play_arrow,
                    color: Colors.black,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isFinalizingLive
                            ? 'SAVING CAPTURED VIDEO...'
                            : _isLiveTracking
                            ? 'STOP LIVE TRACKING'
                            : 'LIVE EXERCISE TRACKING (PERSON IN FRONT OF CAMERA)',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: _isLiveTracking
                              ? AppColors.emerald
                              : AppColors.primaryOrange,
                          letterSpacing: 0.8,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'Point the camera at yourself - landmarks plot in real time',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          color: AppColors.textSlate,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        _buildSaveLiveTrackingButton(),
      ],
    );
  }

  Widget _buildSaveLiveTrackingButton() {
    final canSave = _canSaveLiveSession;
    return OutlinedButton.icon(
      key: const Key('save-live-tracking'),
      onPressed: canSave ? _saveLiveSession : null,
      icon: Icon(
        _hasSavedSession ? Icons.check_circle_outline : Icons.save_outlined,
        size: 16,
      ),
      label: Text(
        _hasSavedSession
            ? 'SAVED TO HISTORY'
            : canSave
            ? 'SAVE LIVE TRACKING'
            : 'SAVE LIVE TRACKING (START FIRST)',
        style: GoogleFonts.spaceGrotesk(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.6,
        ),
        overflow: TextOverflow.ellipsis,
      ),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        side: BorderSide(
          color: canSave ? AppColors.primaryOrange : AppColors.border,
        ),
        foregroundColor: canSave
            ? AppColors.primaryOrange
            : AppColors.textMuted,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required String subtitle,
    required VoidCallback onTap,
    required bool isPrimary,
  }) {
    return SizedBox(
      height: 92,
      child: FilledButton.tonal(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
          backgroundColor: isPrimary
              ? AppColors.orangeSoft
              : AppColors.cardSurface,
          side: BorderSide(
            color: isPrimary ? AppColors.orangeBorder : AppColors.border,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22),
            const SizedBox(height: 4),
            Text(label),
            Text(
              subtitle,
              style: GoogleFonts.inter(fontSize: 9, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaPreview() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.orangeBorder),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio:
                  _isVideo &&
                      _videoPlayerController != null &&
                      _videoPlayerController!.value.isInitialized
                  ? _videoPlayerController!.value.aspectRatio
                  : 4 / 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_isVideo &&
                      _videoPlayerController != null &&
                      _videoPlayerController!.value.isInitialized)
                    RepaintBoundary(
                      key: _videoBoundaryKey,
                      child: VideoPlayer(_videoPlayerController!),
                    )
                  else if (_selectedMediaFile != null)
                    Image.file(_selectedMediaFile!, fit: BoxFit.cover)
                  else if (_selectedMediaBytes != null)
                    Image.memory(_selectedMediaBytes!, fit: BoxFit.cover),

                  // Real-time skeleton overlay: for video streams the landmarks
                  // are re-detected every frame, so the skeleton follows whichever
                  // subject is moving in the video. Falls back to the static
                  // analysis skeleton for images.
                  if (_isVideo && _liveKeypoints.isNotEmpty)
                    CustomPaint(
                      painter: PoseSkeletonPainter(
                        keypoints: _liveKeypoints,
                        lineColor: AppColors.emerald,
                        minConfidence: 0.12,
                      ),
                    )
                  else if (_analysisResult != null)
                    CustomPaint(
                      painter: PoseSkeletonPainter(
                        keypoints: _analysisResult!.detectedKeypoints,
                        sourceAspectRatio:
                            _isVideo ||
                                (_selectedMediaFile == null &&
                                    _selectedMediaBytes == null)
                            ? null
                            : _selectedMediaAspectRatio,
                        fit: BoxFit.cover,
                      ),
                    ),

                  // Overlay badge
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppColors.orangeBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isVideo ? Icons.videocam : Icons.photo,
                            color: AppColors.primaryOrange,
                            size: 12,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _isVideo ? 'VIDEO STREAM' : 'IMAGE FRAME',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryOrange,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Replay button shown when the video finishes (no looping)
                  if (_isVideo && _videoEnded)
                    Positioned.fill(
                      child: Container(
                        color: Colors.black.withValues(alpha: 0.55),
                        child: Center(
                          child: GestureDetector(
                            onTap: _replayVideo,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.primaryOrange,
                                borderRadius: BorderRadius.circular(28),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.replay,
                                    color: Colors.black,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'REPLAY VIDEO',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.black,
                                      letterSpacing: 1,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Video play/pause toggle button
                  if (_isVideo &&
                      _videoPlayerController != null &&
                      !_videoEnded)
                    Positioned(
                      bottom: 10,
                      right: 10,
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _videoPlayerController!.value.isPlaying
                                ? _videoPlayerController!.pause()
                                : _videoPlayerController!.play();
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.7),
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.orangeBorder),
                          ),
                          child: Icon(
                            _videoPlayerController!.value.isPlaying
                                ? Icons.pause
                                : Icons.play_arrow,
                            color: AppColors.primaryOrange,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Video seek slider with time labels
            if (_isVideo &&
                _videoPlayerController != null &&
                _videoPlayerController!.value.isInitialized)
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: _videoPlayerController!,
                builder: (context, value, _) {
                  final durationMs = value.duration.inMilliseconds;
                  final positionMs = value.position.inMilliseconds.clamp(
                    0,
                    durationMs > 0 ? durationMs : 0,
                  );
                  return Container(
                    color: Colors.black,
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                    child: Row(
                      children: [
                        Text(
                          _formatDuration(value.position),
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            color: AppColors.textSlate,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 6,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 12,
                              ),
                              activeTrackColor: AppColors.primaryOrange,
                              inactiveTrackColor: AppColors.border,
                              thumbColor: AppColors.primaryOrange,
                            ),
                            child: Slider(
                              value: durationMs > 0
                                  ? positionMs.toDouble()
                                  : 0.0,
                              max: durationMs > 0 ? durationMs.toDouble() : 1.0,
                              onChanged: durationMs > 0
                                  ? (v) {
                                      _videoPlayerController!.seekTo(
                                        Duration(milliseconds: v.round()),
                                      );
                                    }
                                  : null,
                            ),
                          ),
                        ),
                        Text(
                          _formatDuration(value.duration),
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            color: AppColors.textSlate,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  static String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _buildLiveTrackingPreview() {
    final controller = _cameraController;
    final initialized = controller != null && controller.value.isInitialized;
    // CameraPreview owns both the texture rotation and the aspect ratio. All
    // overlays are passed as its child so they inherit exactly the same box;
    // wrapping it in a second AspectRatio is what stretched the video while
    // recording. PoseSkeletonPainter receives full-frame normalized coordinates
    // in that same output box; no extra rotation or aspect stretch is applied.
    final overlayStack = Stack(
      fit: StackFit.expand,
      children: [
        if (_displayLiveKeypoints.isNotEmpty)
          RepaintBoundary(
            child: CustomPaint(
              painter: PoseSkeletonPainter(
                keypoints: _displayLiveKeypoints,
                lineColor: AppColors.emerald,
                minConfidence: 0.12,
              ),
            ),
          ),

        // LIVE badge
        Positioned(
          top: 10,
          left: 10,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.rose.withValues(alpha: 0.7)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.circle, color: AppColors.rose, size: 8),
                const SizedBox(width: 5),
                Text(
                  'LIVE POSE TRACKING',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: AppColors.rose,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),
        ),

        // Landmark count badge
        Positioned(
          top: 10,
          right: 10,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: AppColors.emerald.withValues(alpha: 0.5),
              ),
            ),
            child: Text(
              '$_liveFrameCount FRAMES · ${_liveKeypoints.length} LANDMARKS',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 9,
                fontWeight: FontWeight.bold,
                color: AppColors.emerald,
                letterSpacing: 0.8,
              ),
            ),
          ),
        ),

        // Active camera + switch control
        Positioned(
          top: 42,
          left: 10,
          right: 10,
          child: Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _activeCameraName ?? 'Camera',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      color: AppColors.textLight,
                    ),
                  ),
                ),
              ),
              if (_availableCameras.length > 1)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: IconButton(
                    icon: const Icon(Icons.switch_camera, size: 16),
                    color: AppColors.primaryOrange,
                    tooltip: 'Switch camera',
                    onPressed: _switchCamera,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                  ),
                ),
            ],
          ),
        ),

        // Surface native detector/frame errors instead of silently
        // showing a static "no person detected" message.
        if (_liveDetectionStatus != null)
          Positioned(
            top: 74,
            left: 10,
            right: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: AppColors.amber.withValues(alpha: 0.7),
                ),
              ),
              child: Text(
                _liveDetectionStatus!,
                style: GoogleFonts.inter(fontSize: 10, color: AppColors.amber),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),

        // Real-time coaching feedback
        Positioned(
          bottom: 10,
          left: 10,
          right: 10,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.orangeBorder),
            ),
            child: Text(
              _liveFeedback,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textLight,
              ),
            ),
          ),
        ),
      ],
    );

    final fallbackAspectRatio =
        MediaQuery.orientationOf(context) == Orientation.landscape
        ? 4 / 3
        : 3 / 4;
    final preview = initialized
        ? CameraPreview(controller, child: overlayStack)
        : AspectRatio(aspectRatio: fallbackAspectRatio, child: overlayStack);

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.emerald.withValues(alpha: 0.5)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: preview,
        ),
      ),
    );
  }

  /// Separate perspective viewport for the live skeleton. The camera image and
  /// 2D overlay stay untouched; only this card rotates with the drag gesture.
  Widget _buildPose3DViewport() {
    final hasKeypoints = _liveKeypoints.isNotEmpty;
    return Container(
      height: 190,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.emerald.withValues(alpha: 0.45)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasKeypoints)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (details) {
                    setState(() {
                      _pose3DYaw += details.delta.dx * 0.01;
                    });
                  },
                  onVerticalDragUpdate: (details) {
                    setState(() {
                      _pose3DPitch = (_pose3DPitch - details.delta.dy * 0.006)
                          .clamp(-0.6, 0.5);
                    });
                  },
                  child: CustomPaint(
                    painter: PoseSkeleton3DPainter(
                      keypoints: _liveKeypoints,
                      yaw: _pose3DYaw,
                      pitch: _pose3DPitch,
                      lineColor: AppColors.emerald,
                      pointColor: AppColors.textWhite,
                    ),
                  ),
                ),
              )
            else
              Center(
                child: Text(
                  '3D VIEW · WAITING FOR LANDMARKS',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    color: AppColors.textMuted,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            Positioned(
              top: 8,
              left: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '3D SKELETON · DRAG TO ROTATE',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: AppColors.emerald,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 6,
              child: IconButton(
                icon: const Icon(Icons.restore, size: 16),
                color: AppColors.emerald,
                tooltip: 'Reset 3D view to 0,0',
                onPressed: () {
                  setState(() {
                    _pose3DYaw = 0;
                    _pose3DPitch = -0.08;
                  });
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Keypoints are detected in the camera's upright frame. CameraPreview applies
  /// texture rotation internally, so normally no second landmark rotation is
  /// needed. Angles and rep counting use the unrotated stream.
  List<PoseKeypoint> get _displayLiveKeypoints =>
      PoseAnalysisService.rotateStream(
        _liveKeypoints,
        _liveStreamRotationDegrees,
      );

  /// Label for the rep counter: the identified exercise name + " COUNTER",
  /// e.g. "BICEP CURL COUNTER" instead of a hardcoded "SQUATS COUNTED".
  String get _counterLabel {
    if (_liveExerciseCategory == LiveExerciseCategory.unknown) {
      return 'EXERCISE COUNTER';
    }
    return '${_liveExerciseName.toUpperCase()} COUNTER';
  }

  /// Rep count for the exercise currently being identified. The classifier
  /// keeps a separate counter per exercise kind, so switching movements never
  /// mixes totals.
  int get _identifiedRepCount => _currentRepCount;

  Widget _buildLiveStatsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.emerald.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _counterLabel,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textSlate,
                    letterSpacing: 1.2,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '$_identifiedRepCount',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        color: AppColors.emerald,
                        height: 1,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        'reps',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Container(width: 1, height: 52, color: AppColors.border),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'KNEE ANGLE',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textSlate,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${_lastKneeAngle.round()}°',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryOrange,
                    height: 1,
                  ),
                ),
              ],
            ),
          ),
          Container(width: 1, height: 52, color: AppColors.border),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ELBOW ANGLE',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textSlate,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${_lastElbowAngle.round()}°',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    color: AppColors.rose,
                    height: 1,
                  ),
                ),
                Text(
                  _liveDetectionStatus ??
                      _videoTrackStatus ??
                      'Streaming landmarks in real time',
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    color:
                        _liveDetectionStatus != null ||
                            _videoTrackStatus != null
                        ? AppColors.amber
                        : AppColors.textMuted,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnalyzingIndicator() {
    return ScaleTransition(
      scale: _pulseAnimation,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 24),
        decoration: BoxDecoration(
          color: AppColors.cardSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.orangeBorder),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.primaryOrange,
              ),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tracking movements & identifying exercise...',
                  style: GoogleFonts.inter(
                    color: AppColors.textLight,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  'Running ML Kit pose estimation model',
                  style: GoogleFonts.inter(
                    color: AppColors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0x1AF43F5E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x4DF43F5E)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: AppColors.rose, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _error!,
              style: GoogleFonts.inter(color: AppColors.rose, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultSection() {
    final result = _analysisResult!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Live identification banner (from per-frame landmark tracking)
        if (_isVideo) ...[
          _buildLiveIdentificationBanner(),
          const SizedBox(height: 14),
        ],

        // Exercise identification card
        _buildExerciseCard(result),
        const SizedBox(height: 14),

        // Standalone skeleton visualization if no media file selected
        if (_selectedMediaFile == null &&
            result.detectedKeypoints.isNotEmpty) ...[
          _buildSkeletonVisualization(result),
          const SizedBox(height: 14),
        ],

        // Key Biomechanical Observations
        _buildSection(
          title: 'Pose & Movement Analysis',
          icon: Icons.accessibility_new,
          children: result.keyPoints
              .map((kp) => _buildBulletItem(kp, AppColors.amber))
              .toList(),
        ),
        const SizedBox(height: 14),

        // Form Coaching Tips
        _buildSection(
          title: 'Coaching & Correction Cues',
          icon: Icons.tips_and_updates_outlined,
          children: result.formTips
              .map((tip) => _buildBulletItem(tip, AppColors.emerald))
              .toList(),
        ),
        const SizedBox(height: 14),

        // Muscles worked
        _buildMusclesCard(result.musclesWorked),
      ],
    );
  }

  Widget _buildLiveIdentificationBanner() {
    final identified = _liveExerciseCategory != LiveExerciseCategory.unknown;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      decoration: BoxDecoration(
        color: identified
            ? AppColors.emerald.withValues(alpha: 0.12)
            : AppColors.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: identified
              ? AppColors.emerald.withValues(alpha: 0.45)
              : AppColors.border,
        ),
      ),
      child: Row(
        children: [
          Icon(
            identified ? Icons.check_circle_outline : Icons.radar,
            color: identified ? AppColors.emerald : AppColors.textMuted,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'IDENTIFIED FROM LIVE TRACKING',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textMuted,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _liveExerciseCategory.label,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: identified
                        ? AppColors.primaryOrange
                        : AppColors.textMuted,
                    letterSpacing: 1.0,
                  ),
                ),
                Text(
                  _liveExerciseName,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: identified ? AppColors.emerald : AppColors.textSlate,
                  ),
                ),
                if (_identifiedRepCount > 0)
                  Text(
                    '$_identifiedRepCount rep${_identifiedRepCount == 1 ? '' : 's'} counted',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSlate,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            'Deepest knee bend: ${_minKneeAngleSeen.round()}° • elbow: ${_minElbowAngleSeen.round()}°',
            style: GoogleFonts.inter(fontSize: 10, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildExerciseCard(PoseAnalysisResult result) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.orangeSoft, AppColors.orangeFade],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.orangeBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.sports_gymnastics,
                color: AppColors.primaryOrange,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'IDENTIFIED EXERCISE',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryOrange,
                  letterSpacing: 1.2,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.emerald.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.emerald.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  result.confidence,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: AppColors.emerald,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            result.exerciseName,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppColors.textWhite,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            result.description,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AppColors.textSlate,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.bolt, color: AppColors.primaryOrange, size: 14),
              const SizedBox(width: 4),
              Text(
                'Engine: ${result.engineUsed}',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletonVisualization(PoseAnalysisResult result) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              children: [
                Icon(
                  Icons.accessibility_new,
                  color: AppColors.primaryOrange,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Text(
                  '3D SKELETAL LANDMARKS',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textSlate,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          AspectRatio(
            aspectRatio: 9 / 14,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: CustomPaint(
                painter: PoseSkeletonPainter(
                  keypoints: result.detectedKeypoints,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: Center(
              child: Text(
                'Visualizing ${result.detectedKeypoints.length} landmark coordinates mapped in real time',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.primaryOrange, size: 16),
              const SizedBox(width: 8),
              Text(
                title.toUpperCase(),
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textSlate,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _buildBulletItem(String text, Color bulletColor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 6, right: 10),
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: bulletColor,
              shape: BoxShape.circle,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppColors.textLight,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMusclesCard(String muscles) {
    final parts = muscles.split('|').map((s) => s.trim()).toList();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.fitness_center,
                color: AppColors.primaryOrange,
                size: 16,
              ),
              const SizedBox(width: 8),
              Text(
                'TARGET MUSCULATURE',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textSlate,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...parts.map(
            (p) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                p,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppColors.textLight,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.only(top: 36),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: AppColors.orangeSoft,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.orangeBorder, width: 2),
            ),
            child: Icon(
              Icons.accessibility_new,
              color: AppColors.primaryOrange,
              size: 36,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Pose Tracking & Exercise ID',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: AppColors.textWhite,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Upload a workout image or video, or start\n"Live Exercise Tracking" to point the camera at\nyourself and see landmarks plot in real time.',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AppColors.textMuted,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 22),
          GestureDetector(
            onTap: _cycleDemoExercise,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.orangeBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.remove_red_eye_outlined,
                    color: AppColors.primaryOrange,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Preview Demo Skeletal Models',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primaryOrange,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _buildFeatureChip(Icons.center_focus_strong, 'Google ML Kit'),
              _buildFeatureChip(Icons.video_collection, 'Video & Image'),
              _buildFeatureChip(Icons.sports_gymnastics, 'Exercise ID'),
              _buildFeatureChip(Icons.auto_graph, 'Joint Biomechanics'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFeatureChip(IconData icon, String label) {
    return Chip(
      avatar: Icon(icon, color: AppColors.primaryOrange, size: 14),
      label: Text(label),
      visualDensity: VisualDensity.compact,
    );
  }
}
