import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../core/ai_subtitle_service.dart';
import '../core/bilibili_service.dart';
import '../core/dynamic_range.dart';
import '../core/dynamic_range_probe_service.dart';
import '../core/media_utils.dart';
import '../core/player_preferences.dart';
import '../core/download_service.dart';
import '../core/ai_super_resolution_service.dart';
import '../core/app_version.dart';
import '../core/file_associations.dart';
import '../core/interpolation_service.dart';
import '../core/thumbnail_service.dart';
import '../core/update_service.dart';
import '../models/media_entry.dart';
import '../theme/luma_theme.dart';
import '../widgets/luma_mark.dart';

const _interpolationSettings = <String, String>{
  'interpolation': 'yes',
  'video-sync': 'display-resample',
  'tscale': 'oversample',
  'interpolation-threshold': '0',
};

const _interpolationDisabledSettings = <String, String>{
  'interpolation': 'no',
  'video-sync': 'audio',
  'display-fps-override': '0',
};

const _interpolationFrameRates = <double>[60, 90, 120, 144, 165, 240];

Map<String, String> _interpolationSettingsFor(double? targetFps) {
  return {
    ..._interpolationSettings,
    if (targetFps != null) 'display-fps-override': targetFps.toStringAsFixed(3),
  };
}

String _formatByteValue(num bytes) {
  final value = bytes < 0 ? 0.0 : bytes.toDouble();
  if (value >= 1024 * 1024 * 1024) {
    return '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
  if (value >= 1024 * 1024) {
    return '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (value >= 1024) {
    return '${(value / 1024).toStringAsFixed(1)} KB';
  }
  return '${value.toStringAsFixed(0)} B';
}

int _estimateSuperResolutionBytes({
  required Duration duration,
  required double fps,
  required int width,
  required int height,
}) {
  final frames = (duration.inMilliseconds / 1000 * fps).ceil();
  final cappedTo4k = width > 1920 || height > 1080;
  final bytesPerFrame = cappedTo4k ? 2200000 : 1000000;
  return frames * bytesPerFrame;
}

LumaColors _glassPanelColors(LumaColors colors) {
  return colors.copyWith(
    panel: const Color(0xE611171C),
    panelRaised: const Color(0xF21A2229),
    panelSoft: const Color(0xD9141B21),
    border: const Color(0x38FFFFFF),
    borderSoft: const Color(0x1FFFFFFF),
    textPrimary: const Color(0xFFF7FAFC),
    textSecondary: const Color(0xFFC8D0D8),
    textMuted: const Color(0xFF8D98A4),
    mint: const Color(0xFF6BE7C5),
    mintSoft: const Color(0xB316372F),
    amber: const Color(0xFFFFC66D),
    danger: const Color(0xFFFF7B72),
    controlBackground: const Color(0xE612171C),
    controlTextPrimary: const Color(0xFFF7FAFC),
    controlTextSecondary: const Color(0xFFC8D0D8),
    controlBorder: const Color(0x38FFFFFF),
    overlayBackground: const Color(0xF20B0F13),
  );
}

const _videoExtensions = <String>[
  'mp4',
  'mkv',
  'webm',
  'mov',
  'avi',
  'm4v',
  'ts',
  'flv',
  'wmv',
  'm3u8',
  'm4s',
];

const _subtitleExtensions = <String>['srt', 'ass', 'ssa', 'vtt'];

const _anime4kShaderFiles = <String>[
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_M.glsl',
  'Anime4K_Upscale_CNN_x2_M.glsl',
];

enum _StageMenuAction {
  showFps,
  playbackStats,
  addSubtitle,
  download,
  fileAssociations,
}

enum _InspectorTab { playback, enhancements }

const double _windowRadius = 18;
const double _panelRadius = 14;
const double _cardRadius = 8;
const double _controlRadius = 8;
const double _dialogRadius = 14;
const double _inspectorBreakpoint = 1120;

class _SeekPreviewState {
  const _SeekPreviewState({
    required this.position,
    this.image,
    this.loading = false,
  });

  final Duration position;
  final Uint8List? image;
  final bool loading;
}

class _PlaybackStats {
  const _PlaybackStats({
    this.networkBytesPerSecond,
    this.cachedBytes,
    this.cachedDuration,
    this.bufferingPercentage,
    this.fps,
    this.resolution,
  });

  final double? networkBytesPerSecond;
  final int? cachedBytes;
  final Duration? cachedDuration;
  final double? bufferingPercentage;
  final double? fps;
  final String? resolution;
}

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    this.initialSource,
    this.lightTheme = false,
    this.onToggleTheme,
  });

  final String? initialSource;
  final bool lightTheme;
  final VoidCallback? onToggleTheme;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  static const _windowChannel = MethodChannel('luna_player/window');

  late final Player _player;
  final _nativeVideoKey = GlobalKey();
  final _position = ValueNotifier<Duration>(Duration.zero);
  final _duration = ValueNotifier<Duration>(Duration.zero);
  final _volume = ValueNotifier<double>(100);
  final _buffering = ValueNotifier<bool>(false);
  final _fps = ValueNotifier<double?>(null);
  final _seekPreview = ValueNotifier<_SeekPreviewState?>(null);
  final _playbackStats = ValueNotifier<_PlaybackStats?>(null);
  final _dynamicRange = ValueNotifier<DynamicRangeInfo?>(null);
  final _compactInspectorRevision = ValueNotifier<int>(0);
  final _downloadService = MediaDownloadService();
  final _bilibiliService = BilibiliService();
  final _aiSubtitleService = AiSubtitleService();
  final _dynamicRangeProbeService = DynamicRangeProbeService();
  final _aiSuperResolutionService = AiSuperResolutionService();
  final _experimentalInterpolationService = ExperimentalInterpolationService();
  final _updateService = UpdateService();
  final _thumbnailService = ThumbnailService();
  final _fileAssociationService = FileAssociationService();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _recent = <MediaEntry>[];

  Window? _window;
  ListenerId? _windowListenerId;
  MediaEntry? _currentMedia;
  // Keeps media_kit's HTTP header cache alive until audio-add opens the stream.
  // ignore: unused_field
  Media? _externalAudioMedia;
  String? _error;
  String? _subtitleTitle;
  String? _subtitleSource;
  double _rate = 1;
  double _lastAudibleVolume = 100;
  bool _playing = false;
  bool _loadingMedia = false;
  bool _interpolationEnabled = false;
  bool _switchingInterpolation = false;
  double? _interpolationTargetFps = 60;
  bool _experimentalInterpolationEnabled = false;
  bool _switchingExperimentalInterpolation = false;
  double? _experimentalInterpolationProgress;
  String _experimentalInterpolationStatus = '';
  String? _experimentalOutputPath;
  MediaEntry? _experimentalOriginalMedia;
  Duration _experimentalOriginalPosition = Duration.zero;
  bool _aiSuperResolutionEnabled = false;
  bool _switchingAiSuperResolution = false;
  double? _aiSuperResolutionProgress;
  String _aiSuperResolutionStatus = '';
  String? _aiSuperResolutionOutputPath;
  MediaEntry? _aiSuperResolutionOriginalMedia;
  Duration _aiSuperResolutionOriginalPosition = Duration.zero;
  bool _showFps = false;
  bool _showPlaybackStats = false;
  bool _lowPerformanceMode = false;
  int? _tempFreeBytes;
  bool _anime4kEnabled = false;
  bool _anime4kPreferred = false;
  bool _switchingAnime4k = false;
  bool _anime4kAppliedForCurrentMedia = false;
  bool _currentVideoIsLarge = false;
  double? _videoAspectRatio;
  bool _restoreAnime4kAfterSuperResolution = true;
  bool _anime4kAutoPausedForLargeMedia = false;
  bool _aiSubtitlesEnabled = false;
  bool _aiSubtitleBusy = false;
  bool _subtitlesEnabled = true;
  String _aiSubtitleLanguage = 'zh';
  String? _aiSubtitleText;
  String? _lastAiSubtitleKey;
  DateTime? _aiSubtitleExpiresAt;
  int _aiSubtitleRequestSerial = 0;
  bool _readingFps = false;
  int? _lastCachedBytes;
  DateTime? _lastStatsSampleAt;
  bool _downloading = false;
  double? _downloadProgress;
  String _downloadStatus = '';
  String _downloadTitle = '';
  bool _checkingUpdate = false;
  bool _installingUpdate = false;
  double? _updateProgress;
  bool _controlsHovered = false;
  _InspectorTab _inspectorTab = _InspectorTab.playback;
  bool _isMaximized = false;
  bool _isFullscreen = false;
  bool _isGlassPlayback = false;
  bool _preferredGlassPlayback = false;
  bool _switchingGlassPlayback = false;
  Rect? _glassWindowAnchorBounds;
  double _windowAspectRatioBeforeGlass = 0;
  bool _windowMaximizedBeforeGlass = false;
  bool _windowResizableBeforeGlass = true;
  bool _controlsVisible = true;
  DateTime? _controlsHoldUntil;
  Timer? _controlsTimer;
  Timer? _fpsTimer;
  Timer? _playbackStatsTimer;
  Timer? _thumbnailDebounce;
  Timer? _aiSubtitleTimer;
  Timer? _anime4kApplyTimer;
  Timer? _dynamicRangeTimer;
  Timer? _nativeInputTimer;
  VideoParams? _latestVideoParams;
  int _dynamicRangeSerial = 0;
  Future<void>? _timelineScrubPause;
  bool? _resumeAfterTimelineScrub;
  bool _timelineSeekInFlight = false;
  int _timelineSeekSerial = 0;
  int? _nativeVideoHandle;
  bool _nativeBoundsSyncScheduled = false;

  @override
  void initState() {
    super.initState();
    _windowChannel.setMethodCallHandler(_handleWindowMethod);
    _buffering.addListener(_scheduleNativeVideoBoundsSync);
    _seekPreview.addListener(_scheduleNativeVideoBoundsSync);
    _preferredGlassPlayback = PlayerPreferences.loadGlassPlayback();
    _player = Player(
      configuration: PlayerConfiguration(
        title: 'Luna Player',
        vo: 'gpu-next',
        libass: true,
        bufferSize: Platform.numberOfProcessors <= 4
            ? 16 * 1024 * 1024
            : 32 * 1024 * 1024,
      ),
    );
    _window = WindowManager.instance.getCurrent();
    _isMaximized = _window?.isMaximized ?? false;
    _windowListenerId = _window?.addListener(_handleWindowEvent);
    _bindPlayerStreams();
    final initialSource = widget.initialSource?.trim();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadPerformanceProfile();
      await _initializeNativeVideoHost();
      await _applyMpvDefaults();
      if (initialSource != null && initialSource.isNotEmpty) {
        await _openSourceArgument(initialSource);
      } else if (_preferredGlassPlayback && mounted) {
        await _setGlassPlayback(true);
      }
    });
  }

  Future<dynamic> _handleWindowMethod(MethodCall call) async {
    switch (call.method) {
      case 'nativeVideoPointerActivity':
        _handlePointerActivity();
      case 'nativeVideoTap':
        unawaited(_handleStageTap());
      case 'nativeVideoDoubleTap':
        unawaited(_toggleFullscreen());
      case 'nativeVideoContextMenu':
        final arguments = call.arguments;
        if (arguments is Map) {
          final ratio = View.of(context).devicePixelRatio;
          final x = (arguments['x'] as num?)?.toDouble() ?? 0;
          final y = (arguments['y'] as num?)?.toDouble() ?? 0;
          _showStageContextMenu(
            TapDownDetails(globalPosition: Offset(x / ratio, y / ratio)),
          );
        }
    }
    return null;
  }

  Future<void> _initializeNativeVideoHost() async {
    try {
      final handle = await _windowChannel.invokeMethod<int>(
        'createNativeVideoHost',
      );
      if (handle == null) {
        return;
      }
      _nativeVideoHandle = handle;
      await _setMpvProperty('wid', handle.toString());
      await _setMpvProperty('vid', 'auto');
      await _setMpvProperty('gpu-api', 'd3d11');
      await _setMpvProperty('gpu-context', 'd3d11');
      _scheduleNativeVideoBoundsSync();
    } catch (_) {
      _showMessage('原生视频输出初始化失败，已回退为音频播放');
    }
  }

  void _scheduleNativeVideoBoundsSync() {
    if (_nativeBoundsSyncScheduled) {
      return;
    }
    _nativeBoundsSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _nativeBoundsSyncScheduled = false;
      unawaited(_syncNativeVideoBounds());
    });
  }

  Future<void> _syncNativeVideoBounds() async {
    if (_nativeVideoHandle == null || !mounted) {
      return;
    }
    final renderObject = _nativeVideoKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return;
    }
    final ratio = View.of(context).devicePixelRatio;
    final origin = renderObject.localToGlobal(Offset.zero);
    final visible =
        _currentMedia != null &&
        _error == null &&
        renderObject.size.width > 1 &&
        renderObject.size.height > 1;
    try {
      await _windowChannel.invokeMethod<void>('setNativeVideoBounds', {
        'x': (origin.dx * ratio).round(),
        'y': (origin.dy * ratio).round(),
        'width': (renderObject.size.width * ratio).round(),
        'height': (renderObject.size.height * ratio).round(),
        'visible': visible,
      });
    } catch (_) {
      // Flutter can still render controls when the native host is unavailable.
    }
  }

  void _refreshNativeVideoInput() {
    unawaited(
      _windowChannel
          .invokeMethod<void>('refreshNativeVideoInput')
          .catchError((_) {}),
    );
  }

  void _bindPlayerStreams() {
    _subscriptions
      ..add(
        _player.stream.position.listen((value) {
          if (!_timelineSeekInFlight) {
            _position.value = value;
          }
        }),
      )
      ..add(
        _player.stream.duration.listen((value) {
          _duration.value = value;
        }),
      )
      ..add(
        _player.stream.volume.listen((value) {
          _volume.value = value;
        }),
      )
      ..add(
        _player.stream.rate.listen((value) {
          if (mounted && value != _rate) {
            setState(() => _rate = value);
          }
        }),
      )
      ..add(
        _player.stream.buffering.listen((value) {
          _buffering.value = value;
        }),
      )
      ..add(
        _player.stream.playing.listen((value) {
          if (!mounted) {
            return;
          }
          setState(() {
            _playing = value;
            _loadingMedia = false;
          });
          if (value) {
            _scheduleControlsHide();
          } else {
            _cancelControlsTimer();
            if (!_controlsVisible) {
              setState(() => _controlsVisible = true);
            }
          }
        }),
      )
      ..add(
        _player.stream.videoParams.listen((params) {
          _latestVideoParams = params;
          final width = params.dw ?? params.w;
          final height = params.dh ?? params.h;
          final rotate = params.rotate ?? 0;
          final swapDimensions = rotate % 180 != 0;
          final displayWidth = swapDimensions ? height : width;
          final displayHeight = swapDimensions ? width : height;
          if (!mounted) {
            return;
          }
          if (displayWidth != null &&
              displayHeight != null &&
              displayWidth > 0 &&
              displayHeight > 0) {
            final aspectRatio = displayWidth / displayHeight;
            if (_videoAspectRatio == null ||
                (_videoAspectRatio! - aspectRatio).abs() > 0.001) {
              _videoAspectRatio = aspectRatio;
              if (_isGlassPlayback) {
                unawaited(_fitGlassWindowToAspectRatio());
              }
            }
          }
          if (displayWidth != null &&
              displayHeight != null &&
              (displayWidth > 1920 || displayHeight > 1080)) {
            _anime4kApplyTimer?.cancel();
            _currentVideoIsLarge = true;
            unawaited(
              _autoDisableAnime4kForLargeMedia(displayWidth, displayHeight),
            );
          } else if (displayWidth != null && displayHeight != null) {
            _currentVideoIsLarge = false;
            _anime4kApplyTimer?.cancel();
            _anime4kApplyTimer = Timer(const Duration(milliseconds: 350), () {
              unawaited(_applyAnime4kForCurrentMedia());
            });
          }
          _scheduleDynamicRangeDetection(params);
        }),
      )
      ..add(
        _player.stream.completed.listen((value) {
          if (value && mounted) {
            setState(() => _controlsVisible = true);
          }
        }),
      )
      ..add(
        _player.stream.error.listen((message) {
          if (!mounted || message.trim().isEmpty) {
            return;
          }
          if (_experimentalInterpolationEnabled &&
              _currentMedia?.source == _experimentalOutputPath) {
            unawaited(_disableExperimentalInterpolation());
            _showMessage('实验性插帧文件无法播放，已恢复原视频。${message.trim()}');
            return;
          }
          if (_aiSuperResolutionEnabled &&
              _currentMedia?.source == _aiSuperResolutionOutputPath) {
            unawaited(_disableAiSuperResolution());
            _showMessage('AI 超分文件无法播放，已恢复原视频。${message.trim()}');
            return;
          }
          setState(() {
            _error = message.trim();
            _loadingMedia = false;
            _controlsVisible = true;
          });
        }),
      );
  }

  void _scheduleDynamicRangeDetection(VideoParams params) {
    _dynamicRangeTimer?.cancel();
    final serial = ++_dynamicRangeSerial;
    _dynamicRangeTimer = Timer(const Duration(milliseconds: 120), () {
      unawaited(_refreshDynamicRange(params, serial));
    });
  }

  Future<void> _refreshDynamicRange(VideoParams params, int serial) async {
    var profile = await _getMpvProperty('video-params/dolbyvision');
    var level = await _getMpvProperty('track-list/0/dolby-vision-level');
    if (profile == null || profile.trim().isEmpty || profile == 'no') {
      for (var index = 0; index < 8; index++) {
        final candidate = await _getMpvProperty(
          'track-list/$index/dolby-vision-profile',
        );
        if (candidate == null || candidate.trim().isEmpty) {
          continue;
        }
        profile = candidate;
        level = await _getMpvProperty('track-list/$index/dolby-vision-level');
        break;
      }
    }
    if (!mounted ||
        serial != _dynamicRangeSerial ||
        _latestVideoParams != params) {
      return;
    }
    final info = detectDynamicRange(
      primaries: params.primaries,
      transfer: params.gamma,
      signalPeak: params.sigPeak,
      dolbyVisionProfile: profile,
      dolbyVisionLevel: level,
    );
    final preferred = _preferDynamicRange(_dynamicRange.value, info);
    if (preferred != null) {
      _dynamicRange.value = preferred;
      await _configureDynamicRange(preferred);
    }
  }

  DynamicRangeInfo? _preferDynamicRange(
    DynamicRangeInfo? current,
    DynamicRangeInfo? candidate,
  ) {
    if (candidate == null) {
      return current;
    }
    if (current?.isDolbyVision == true && !candidate.isDolbyVision) {
      return current;
    }
    return candidate;
  }

  Future<void> _configureDynamicRange(DynamicRangeInfo? info) async {
    if (info == null) {
      await _setMpvProperty('hdr-compute-peak', 'no');
      return;
    }
    await _setMpvProperty(
      'hdr-compute-peak',
      _lowPerformanceMode ? 'no' : 'yes',
    );
    await _setMpvProperty(
      'tone-mapping',
      _lowPerformanceMode ? 'clip' : 'bt.2446a',
    );
    await _setMpvProperty('gamut-mapping-mode', 'auto');
  }

  Future<void> _probeDynamicRange(
    MediaEntry entry,
    String source,
    Map<String, String>? headers,
  ) async {
    final info = await _dynamicRangeProbeService.probe(
      source: source,
      headers: headers,
    );
    if (!mounted || info == null || _currentMedia?.source != entry.source) {
      return;
    }
    final preferred = _preferDynamicRange(_dynamicRange.value, info);
    if (preferred == null) {
      return;
    }
    _dynamicRange.value = preferred;
    await _configureDynamicRange(preferred);
  }

  Future<void> _applyMpvDefaults() async {
    await _setMpvProperty('hwdec', 'auto-safe');
    await _setMpvProperty('gpu-api', 'd3d11');
    await _setMpvProperty('gpu-context', 'd3d11');
    await _setMpvProperty('target-colorspace-hint', 'yes');
    await _setMpvProperty('target-colorspace-hint-mode', 'target');
    await _setMpvProperty('d3d11-output-csp', 'auto');
    await _setMpvProperty(
      'demuxer-readahead-secs',
      _lowPerformanceMode ? '3' : '8',
    );
    if (_lowPerformanceMode) {
      await _applyMpvSettings(const {
        'cache-secs': '8',
        'scale': 'bilinear',
        'cscale': 'bilinear',
        'dscale': 'bilinear',
        'correct-downscaling': 'no',
        'linear-downscaling': 'no',
        'sigmoid-upscaling': 'no',
        'deband': 'no',
        'framedrop': 'vo',
        'interpolation': 'no',
        'video-sync': 'audio',
      });
    }
  }

  Future<void> _loadPerformanceProfile() async {
    var processors = Platform.numberOfProcessors;
    var memoryMb = 0;
    var availableMemoryMb = 0;
    var tempFreeBytes = 0;
    var lowPerformance = processors <= 4;
    try {
      final info = await _windowChannel.invokeMapMethod<String, dynamic>(
        'getPerformanceInfo',
      );
      processors = (info?['processors'] as num?)?.toInt() ?? processors;
      memoryMb = (info?['totalMemoryMb'] as num?)?.toInt() ?? 0;
      availableMemoryMb = (info?['availableMemoryMb'] as num?)?.toInt() ?? 0;
      tempFreeBytes = (info?['tempFreeBytes'] as num?)?.toInt() ?? 0;
      final reportedLowPerformance = info?['lowPerformance'] as bool? ?? false;
      lowPerformance =
          reportedLowPerformance ||
          processors <= 4 ||
          (memoryMb > 0 && memoryMb <= 8192) ||
          (availableMemoryMb > 0 && availableMemoryMb <= 2048);
    } catch (_) {
      // Core-count fallback is sufficient when native metrics are unavailable.
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _tempFreeBytes = tempFreeBytes > 0 ? tempFreeBytes : null;
      _lowPerformanceMode = lowPerformance;
      if (lowPerformance) {
        _anime4kPreferred = false;
        _anime4kEnabled = false;
      }
    });
  }

  Future<bool> _setMpvProperty(String name, String value) async {
    try {
      final dynamic nativePlayer = _player.platform;
      if (nativePlayer == null) {
        return false;
      }
      await nativePlayer.setProperty(name, value);
      return true;
    } catch (_) {
      // The player still has working defaults if an optional mpv property is
      // unavailable on the host build.
      return false;
    }
  }

  Future<String?> _getMpvProperty(String name) async {
    try {
      final dynamic nativePlayer = _player.platform;
      return await nativePlayer?.getProperty(name) as String?;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _applyMpvSettings(Map<String, String> settings) async {
    for (final entry in settings.entries) {
      if (!await _setMpvProperty(entry.key, entry.value)) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _applyAnime4k(bool enabled) async {
    try {
      final dynamic nativePlayer = _player.platform;
      if (nativePlayer == null) {
        return false;
      }
      await nativePlayer.command(<String>[
        'change-list',
        'glsl-shaders',
        'clr',
        '',
      ]);
      if (!enabled) {
        _anime4kAppliedForCurrentMedia = false;
        return true;
      }
      final shaderPaths = <String>[];
      for (final fileName in _anime4kShaderFiles) {
        final path = findBundledTool('shaders\\$fileName');
        if (path == null) {
          return false;
        }
        shaderPaths.add(path);
      }
      for (final path in shaderPaths) {
        await nativePlayer.command(<String>[
          'change-list',
          'glsl-shaders',
          'append',
          path,
        ]);
      }
      _anime4kAppliedForCurrentMedia = true;
      return true;
    } catch (_) {
      _anime4kAppliedForCurrentMedia = false;
      return false;
    }
  }

  Future<void> _applyAnime4kForCurrentMedia() async {
    if (!mounted ||
        !_anime4kEnabled ||
        _currentVideoIsLarge ||
        _anime4kAppliedForCurrentMedia ||
        _switchingAnime4k) {
      return;
    }
    final applied = await _applyAnime4k(true);
    if (!applied && mounted) {
      setState(() => _anime4kEnabled = false);
      _showMessage('Anime4K 着色器加载失败，已切换回系统缩放');
    }
  }

  Future<void> _toggleAnime4k() async {
    if (_switchingAnime4k) {
      return;
    }
    _holdControlsVisible();
    final next = !_anime4kEnabled;
    if (next && _currentVideoIsLarge) {
      _showMessage('超过 1080p 的大视频已禁止实时轻超分，以降低闪退风险');
      return;
    }
    setState(() => _switchingAnime4k = true);
    try {
      if (next && _aiSuperResolutionEnabled) {
        _restoreAnime4kAfterSuperResolution = false;
        await _disableAiSuperResolution();
      }
      final applied = await _applyAnime4k(next);
      if (!applied) {
        throw StateError('Anime4K 着色器不可用');
      }
      if (mounted) {
        setState(() {
          _anime4kEnabled = next;
          _anime4kPreferred = next;
        });
      }
    } catch (error) {
      final restored = await _applyAnime4k(_anime4kEnabled);
      if (mounted && !restored) {
        setState(() => _anime4kEnabled = false);
      }
      _showMessage('Anime4K 设置失败：$error');
    } finally {
      if (mounted) {
        setState(() => _switchingAnime4k = false);
      }
    }
  }

  Future<void> _autoDisableAnime4kForLargeMedia(int width, int height) async {
    if (!mounted || !_anime4kEnabled || _anime4kAutoPausedForLargeMedia) {
      return;
    }
    _anime4kAutoPausedForLargeMedia = true;
    final disabled = await _applyAnime4k(false);
    if (!mounted) {
      return;
    }
    if (disabled) {
      setState(() => _anime4kEnabled = false);
    }
    _showMessage('检测到 ${width}x$height 大视频，已自动关闭 Anime4K 以降低闪退风险');
  }

  Future<void> _pickLocalMedia() async {
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '打开视频',
        type: FileType.custom,
        allowedExtensions: _videoExtensions,
      );
      final filePath = file?.path;
      if (filePath == null || filePath.isEmpty) {
        return;
      }
      await _openMedia(
        MediaEntry(
          title: mediaTitleFromSource(filePath),
          source: filePath,
          kind: MediaKind.local,
        ),
      );
    } catch (error) {
      _showMessage('无法打开文件选择器：$error');
    }
  }

  Future<void> _showNetworkDialog() async {
    final input = await showDialog<_NetworkAddressInput>(
      context: context,
      barrierColor: const Color(0xB3000000),
      builder: (context) => const _NetworkAddressDialog(),
    );
    if (input == null || !mounted) {
      return;
    }
    await _openNetworkInput(input);
  }

  Future<void> _openNetworkInput(_NetworkAddressInput input) async {
    var source = input.address;
    var audioSource = input.audioAddress;
    var title = mediaTitleFromSource(source);
    if (BilibiliService.isVideoPageUrl(source)) {
      _showMessage('正在解析 Bilibili 视频...');
      try {
        final resolved = await _bilibiliService.resolve(source);
        source = resolved.videoUrl;
        audioSource = resolved.audioUrl;
        title = resolved.title;
      } on BilibiliException catch (error) {
        _showMessage(error.message);
        return;
      } catch (error) {
        _showMessage('Bilibili 视频解析失败：$error');
        return;
      }
      if (!mounted) {
        return;
      }
    }
    await _openMedia(
      MediaEntry(
        title: title,
        source: source,
        kind: MediaKind.network,
        audioSource: audioSource,
      ),
    );
  }

  Future<void> _showStageContextMenu(TapDownDetails details) async {
    if (!mounted) {
      return;
    }
    _handlePointerActivity();
    final overlay = Overlay.of(context).context.findRenderObject();
    if (overlay is! RenderBox) {
      return;
    }
    final position = overlay.globalToLocal(details.globalPosition);
    final colors = context.luma;
    final action = await showMenu<_StageMenuAction>(
      context: context,
      color: colors.panelRaised,
      elevation: 10,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        overlay.size.width - position.dx,
        overlay.size.height - position.dy,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colors.border),
      ),
      items: [
        CheckedPopupMenuItem<_StageMenuAction>(
          value: _StageMenuAction.showFps,
          checked: _showFps,
          child: const Text('显示实时 FPS'),
        ),
        if (_currentMedia?.isNetwork == true)
          CheckedPopupMenuItem<_StageMenuAction>(
            value: _StageMenuAction.playbackStats,
            checked: _showPlaybackStats,
            child: const Text('显示网络播放统计'),
          ),
        if (_currentMedia != null)
          const PopupMenuItem<_StageMenuAction>(
            value: _StageMenuAction.addSubtitle,
            child: _ContextMenuItem(
              icon: Icons.subtitles_outlined,
              label: '添加字幕文件...',
            ),
          ),
        if (_currentMedia?.isNetwork == true)
          const PopupMenuItem<_StageMenuAction>(
            value: _StageMenuAction.download,
            child: _ContextMenuItem(
              icon: Icons.download_rounded,
              label: '下载当前视频...',
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<_StageMenuAction>(
          value: _StageMenuAction.fileAssociations,
          child: _ContextMenuItem(icon: Icons.link_rounded, label: '文件关联设置...'),
        ),
      ],
    );
    if (action == null || !mounted) {
      return;
    }
    switch (action) {
      case _StageMenuAction.showFps:
        _setFpsVisible(!_showFps);
      case _StageMenuAction.playbackStats:
        _setPlaybackStatsVisible(!_showPlaybackStats);
      case _StageMenuAction.addSubtitle:
        await _addSubtitleFile();
      case _StageMenuAction.download:
        await _downloadCurrentMedia();
      case _StageMenuAction.fileAssociations:
        await _showFileAssociationSettings();
    }
  }

  Future<void> _addSubtitleFile() async {
    if (_currentMedia == null) {
      return;
    }
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '选择字幕文件',
        type: FileType.custom,
        allowedExtensions: _subtitleExtensions,
      );
      final path = file?.path;
      if (path == null || path.isEmpty) {
        return;
      }
      if (_aiSubtitlesEnabled) {
        _setAiSubtitlesEnabled(false);
      }
      final title = mediaTitleFromSource(path);
      final trackUri = Uri.file(path).toString();
      await _player.setSubtitleTrack(SubtitleTrack.uri(trackUri, title: title));
      if (mounted) {
        setState(() {
          _subtitleTitle = title;
          _subtitleSource = trackUri;
          _subtitlesEnabled = true;
        });
      }
    } catch (error) {
      _showMessage('字幕加载失败：$error');
    }
  }

  void _setAiSubtitlesEnabled(bool enabled) {
    if (_currentMedia == null) {
      if (enabled) {
        _showMessage('请先打开一个视频');
      }
      return;
    }

    final missing = _aiSubtitleService.missingDependency;
    if (enabled && missing != null) {
      _showMessage('AI 字幕不可用：$missing');
      return;
    }

    _aiSubtitleTimer?.cancel();
    _aiSubtitleTimer = null;
    _aiSubtitleService.cancel();
    _aiSubtitleRequestSerial++;

    if (!enabled) {
      if (_subtitleSource != null) {
        final title = _subtitleTitle;
        unawaited(
          _player
              .setSubtitleTrack(
                SubtitleTrack.uri(_subtitleSource!, title: title),
              )
              .catchError((_) {}),
        );
      }
      if (mounted) {
        setState(() {
          _aiSubtitlesEnabled = false;
          _aiSubtitleBusy = false;
          _aiSubtitleText = null;
          _lastAiSubtitleKey = null;
          _aiSubtitleExpiresAt = null;
        });
      }
      return;
    }

    if (_subtitleSource != null) {
      unawaited(
        _player.setSubtitleTrack(SubtitleTrack.no()).catchError((_) {}),
      );
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _aiSubtitlesEnabled = true;
      _aiSubtitleBusy = false;
      _subtitlesEnabled = true;
      _aiSubtitleText = null;
      _lastAiSubtitleKey = null;
      _aiSubtitleExpiresAt = null;
    });
    _aiSubtitleTimer = Timer.periodic(
      Duration(milliseconds: _lowPerformanceMode ? 2600 : 1800),
      (_) => _tickAiSubtitles(),
    );
    unawaited(_refreshAiSubtitle());
  }

  void _setAiSubtitleLanguage(String language) {
    if (!AiSubtitleService.supportedLanguages.containsKey(language) ||
        language == _aiSubtitleLanguage) {
      return;
    }
    _aiSubtitleService.cancel();
    _aiSubtitleRequestSerial++;
    setState(() {
      _aiSubtitleLanguage = language;
      _aiSubtitleBusy = false;
      _aiSubtitleText = null;
      _lastAiSubtitleKey = null;
      _aiSubtitleExpiresAt = null;
    });
    if (_aiSubtitlesEnabled) {
      unawaited(_refreshAiSubtitle());
    }
  }

  Future<void> _toggleSubtitles() async {
    if (_currentMedia == null) {
      return;
    }
    _holdControlsVisible();
    final next = !_subtitlesEnabled;
    setState(() => _subtitlesEnabled = next);
    try {
      if (!next) {
        await _player.setSubtitleTrack(SubtitleTrack.no());
        return;
      }
      if (_aiSubtitlesEnabled) {
        await _player.setSubtitleTrack(SubtitleTrack.no());
        return;
      }
      final subtitleSource = _subtitleSource;
      if (subtitleSource != null) {
        await _player.setSubtitleTrack(
          SubtitleTrack.uri(subtitleSource, title: _subtitleTitle),
        );
      } else {
        await _player.setSubtitleTrack(SubtitleTrack.auto());
      }
    } catch (error) {
      if (mounted) {
        setState(() => _subtitlesEnabled = !next);
      }
      _showMessage('字幕开关切换失败：$error');
    }
  }

  void _tickAiSubtitles() {
    if (!mounted || !_aiSubtitlesEnabled) {
      return;
    }
    final expiresAt = _aiSubtitleExpiresAt;
    if (_aiSubtitleText != null &&
        expiresAt != null &&
        DateTime.now().isAfter(expiresAt)) {
      setState(() {
        _aiSubtitleText = null;
        _lastAiSubtitleKey = null;
        _aiSubtitleExpiresAt = null;
      });
    }
    unawaited(_refreshAiSubtitle());
  }

  Future<void> _refreshAiSubtitle() async {
    final media = _currentMedia;
    if (!_aiSubtitlesEnabled || _aiSubtitleBusy || !_playing || media == null) {
      return;
    }
    final requestId = ++_aiSubtitleRequestSerial;
    final end = _position.value - const Duration(milliseconds: 180);
    if (end <= const Duration(milliseconds: 900)) {
      return;
    }
    final window = Duration(milliseconds: media.isNetwork ? 6500 : 4800);
    final start = end > window ? end - window : Duration.zero;
    if (end - start < const Duration(milliseconds: 1200)) {
      return;
    }

    setState(() => _aiSubtitleBusy = true);
    try {
      final segment = await _aiSubtitleService.transcribeWindow(
        source: media.source,
        start: start,
        end: end,
        language: _aiSubtitleLanguage,
      );
      if (!mounted ||
          !_aiSubtitlesEnabled ||
          requestId != _aiSubtitleRequestSerial ||
          _currentMedia?.source != media.source) {
        return;
      }
      final text = segment?.text.trim();
      if (text != null && text.isNotEmpty) {
        final key = AiSubtitleService.normalizedTextKey(text);
        if (key != _lastAiSubtitleKey) {
          setState(() {
            _aiSubtitleText = text;
            _lastAiSubtitleKey = key;
            _aiSubtitleExpiresAt = DateTime.now().add(
              const Duration(milliseconds: 4200),
            );
          });
        } else {
          _aiSubtitleExpiresAt = DateTime.now().add(
            const Duration(milliseconds: 4200),
          );
        }
      }
    } catch (error) {
      if (mounted && _aiSubtitlesEnabled) {
        _setAiSubtitlesEnabled(false);
        _showMessage('AI 字幕识别失败：$error');
      }
    } finally {
      if (mounted && requestId == _aiSubtitleRequestSerial) {
        setState(() => _aiSubtitleBusy = false);
      }
    }
  }

  Future<void> _downloadCurrentMedia() async {
    final media = _currentMedia;
    if (_downloading || media == null || !media.isNetwork) {
      return;
    }
    final directoryUri = await FilePicker.pickDirectory(
      dialogTitle: '选择下载保存目录',
    );
    final directory = directoryUri?.toFilePath();
    if (directory == null || directory.isEmpty || !mounted) {
      return;
    }
    setState(() {
      _downloading = true;
      _downloadProgress = null;
      _downloadStatus = '准备下载...';
      _downloadTitle = media.title;
    });
    try {
      final result = await _downloadService.download(
        source: media.source,
        title: media.title,
        outputDirectory: directory,
        onProgress: (fraction, status) {
          if (!mounted) {
            return;
          }
          setState(() {
            _downloadProgress = fraction;
            _downloadStatus = status;
          });
        },
      );
      if (!mounted) {
        return;
      }
      _showMessage('下载完成：${result.path}');
    } on DownloadCancelledException {
      if (mounted) {
        _showMessage('下载已取消');
      }
    } catch (error) {
      _showMessage('下载失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _downloadProgress = null;
          _downloadStatus = '';
          _downloadTitle = '';
        });
      }
    }
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate || _installingUpdate) {
      return;
    }
    setState(() {
      _checkingUpdate = true;
    });
    try {
      final info = await _updateService.checkForUpdate(lunaPlayerVersion);
      if (!mounted) {
        return;
      }
      if (info == null) {
        _showMessage('当前已是最新版本 v$lunaPlayerVersion');
        return;
      }
      setState(() {
        _installingUpdate = true;
        _updateProgress = null;
      });
      final archive = await showDialog<File>(
        context: context,
        barrierDismissible: false,
        builder: (context) =>
            _UpdateAvailableDialog(info: info, updateService: _updateService),
      );
      if (archive == null || !mounted) {
        return;
      }
      setState(() {
        _updateProgress = 1;
      });
      _aiSubtitleTimer?.cancel();
      _aiSubtitleService.dispose();
      _downloadService.cancel();
      _aiSuperResolutionService.cancel();
      _experimentalInterpolationService.cancel();
      _thumbnailService.dispose();
      await _player.pause();
      await _updateService.installUpdate(archive);
      exit(0);
    } on UpdateUnsupportedException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      _showMessage('检查更新失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _checkingUpdate = false;
          _installingUpdate = false;
          _updateProgress = null;
        });
      }
    }
  }

  Future<void> _showFileAssociationSettings() async {
    try {
      final current = await _fileAssociationService.loadAssociatedExtensions();
      if (!mounted) {
        return;
      }
      final selected = await showDialog<Set<String>>(
        context: context,
        builder: (context) => _FileAssociationDialog(initialSelection: current),
      );
      if (selected == null) {
        return;
      }
      await _fileAssociationService.setAssociatedExtensions(selected);
      _showMessage('文件关联设置已更新');
    } catch (error) {
      _showMessage('文件关联设置失败：$error');
    }
  }

  void _requestSeekPreview(Duration position) {
    _thumbnailDebounce?.cancel();
    if (_lowPerformanceMode) {
      _seekPreview.value = _SeekPreviewState(position: position);
      return;
    }
    _seekPreview.value = _SeekPreviewState(position: position, loading: true);
    _thumbnailDebounce = Timer(const Duration(milliseconds: 200), () {
      _loadSeekThumbnail(position);
    });
  }

  Future<void> _loadSeekThumbnail(Duration position) async {
    final media = _currentMedia;
    if (media == null) {
      return;
    }
    final image = await _thumbnailService.thumbnailAt(
      source: media.source,
      position: position,
    );
    if (mounted &&
        _currentMedia?.source == media.source &&
        _seekPreview.value?.position == position) {
      _seekPreview.value = _SeekPreviewState(position: position, image: image);
    }
  }

  void _clearSeekPreview() {
    _thumbnailDebounce?.cancel();
    _seekPreview.value = null;
  }

  Future<void> _openMedia(MediaEntry entry, {bool remember = true}) async {
    if (_switchingAiSuperResolution) {
      _aiSuperResolutionService.cancel();
      if (mounted) {
        setState(() {
          _switchingAiSuperResolution = false;
          _aiSuperResolutionProgress = null;
          _aiSuperResolutionStatus = '';
        });
      }
    }
    if (_switchingExperimentalInterpolation) {
      _experimentalInterpolationService.cancel();
      if (mounted) {
        setState(() {
          _switchingExperimentalInterpolation = false;
          _experimentalInterpolationProgress = null;
          _experimentalInterpolationStatus = '';
        });
      }
    }
    if (_aiSuperResolutionEnabled &&
        entry.source != _aiSuperResolutionOutputPath) {
      await _discardAiSuperResolutionOutput();
    }
    if (_experimentalInterpolationEnabled &&
        entry.source != _experimentalOutputPath) {
      await _discardExperimentalOutput();
    }
    if (!mounted) {
      return;
    }
    final playbackSource = entry.kind == MediaKind.local
        ? Uri.file(entry.source).toString()
        : entry.source;
    final requestHeaders = entry.isNetwork
        ? BilibiliService.headersForMediaUrl(playbackSource)
        : null;
    _externalAudioMedia = null;
    _thumbnailService.clearCache();
    _anime4kApplyTimer?.cancel();
    _dynamicRangeTimer?.cancel();
    _dynamicRangeSerial++;
    _latestVideoParams = null;
    if (_anime4kAppliedForCurrentMedia) {
      await _applyAnime4k(false);
    }
    if (!entry.isNetwork && _showPlaybackStats) {
      _setPlaybackStatsVisible(false);
    }

    setState(() {
      _currentMedia = entry;
      _error = null;
      _loadingMedia = true;
      _controlsVisible = true;
      _subtitleTitle = null;
      _subtitleSource = null;
      _subtitlesEnabled = true;
      _aiSubtitleService.cancel();
      _aiSubtitleRequestSerial++;
      _aiSubtitleBusy = false;
      _aiSubtitleText = null;
      _lastAiSubtitleKey = null;
      _aiSubtitleExpiresAt = null;
      _seekPreview.value = null;
      _dynamicRange.value = null;
      _position.value = Duration.zero;
      _duration.value = Duration.zero;
      _anime4kEnabled = _anime4kPreferred;
      _anime4kAutoPausedForLargeMedia = false;
      _anime4kAppliedForCurrentMedia = false;
      _currentVideoIsLarge = false;
      _videoAspectRatio = null;
    });
    if (remember) {
      _remember(entry);
    }
    unawaited(
      _probeDynamicRange(
        entry,
        entry.isNetwork ? playbackSource : entry.source,
        requestHeaders,
      ),
    );

    try {
      if (requestHeaders != null) {
        await _player.stop();
        await _setMpvProperty(
          'http-header-fields',
          requestHeaders.entries
              .map((entry) => '${entry.key}: ${entry.value}')
              .join(','),
        );
      }
      await _player.open(
        Media(playbackSource, httpHeaders: requestHeaders),
        play: true,
      );
      _scheduleNativeVideoBoundsSync();
      _refreshNativeVideoInput();
      _nativeInputTimer?.cancel();
      var inputRefreshCount = 0;
      _nativeInputTimer = Timer.periodic(const Duration(milliseconds: 500), (
        timer,
      ) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        _refreshNativeVideoInput();
        inputRefreshCount++;
        if (inputRefreshCount >= 20) {
          timer.cancel();
        }
      });
      final audioSource = entry.audioSource;
      if (audioSource != null && audioSource.trim().isNotEmpty) {
        try {
          await _attachExternalAudio(audioSource.trim());
        } catch (error) {
          _showMessage('视频已打开，但音轨加载失败：$error');
        }
      }
      if (_preferredGlassPlayback && !_isGlassPlayback && !_isFullscreen) {
        await _setGlassPlayback(true);
      }
      await _reapplyEnhancements();
      if (_showFps) {
        await _refreshFps();
      }
      _scheduleControlsHide();
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString();
        _loadingMedia = false;
      });
    }
  }

  Future<void> _attachExternalAudio(String source) async {
    final dynamic nativePlayer = _player.platform;
    if (nativePlayer == null) {
      throw StateError('播放器不支持外挂音轨');
    }
    final media = Media(
      source,
      httpHeaders: BilibiliService.headersForMediaUrl(source),
    );
    _externalAudioMedia = media;
    await nativePlayer.command(<String>['audio-add', media.uri, 'select']);
    for (var attempt = 0; attempt < 20; attempt++) {
      if (_player.state.tracks.audio.isNotEmpty) {
        debugPrint(
          'Luna Player: external audio track loaded '
          '(${_player.state.tracks.audio.length})',
        );
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    throw StateError('音频轨没有加载');
  }

  Future<void> _reapplyEnhancements() async {
    if (_anime4kEnabled) {
      final width = _player.state.width;
      final height = _player.state.height;
      if (width != null && height != null && (width > 1920 || height > 1080)) {
        _currentVideoIsLarge = true;
        await _autoDisableAnime4kForLargeMedia(width, height);
      } else if (width != null && height != null) {
        _currentVideoIsLarge = false;
        await _applyAnime4kForCurrentMedia();
      }
    }
    if (_interpolationEnabled) {
      await _applyMpvSettings(
        _interpolationSettingsFor(_interpolationTargetFps),
      );
    }
  }

  Future<void> _openSourceArgument(String source) async {
    final uri = Uri.tryParse(source);
    final isNetwork =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    if (isNetwork && BilibiliService.isVideoPageUrl(source)) {
      await _openNetworkInput(_NetworkAddressInput(address: source));
      return;
    }
    await _openMedia(
      MediaEntry(
        title: mediaTitleFromSource(source),
        source: source,
        kind: isNetwork ? MediaKind.network : MediaKind.local,
      ),
    );
  }

  void _remember(MediaEntry entry) {
    _recent.removeWhere((item) => item.source == entry.source);
    _recent.insert(0, entry);
    if (_recent.length > 8) {
      _recent.removeRange(8, _recent.length);
    }
  }

  Future<void> _togglePlayback() async {
    if (_currentMedia == null) {
      await _pickLocalMedia();
      return;
    }
    await _player.playOrPause();
  }

  Future<void> _handleStageTap() async {
    if (_currentMedia == null) {
      return;
    }
    _handlePointerActivity();
    await _togglePlayback();
  }

  Future<void> _beginTimelineScrub() {
    if (_currentMedia == null) {
      return Future<void>.value();
    }
    final pendingPause = _timelineScrubPause;
    if (pendingPause != null) {
      return pendingPause;
    }
    _resumeAfterTimelineScrub = _playing;
    final pause = _player.pause();
    _timelineScrubPause = pause;
    return pause;
  }

  Future<void> _endTimelineScrub(Duration position) async {
    if (_currentMedia == null) {
      _timelineScrubPause = null;
      _resumeAfterTimelineScrub = null;
      return;
    }
    final request = ++_timelineSeekSerial;
    final resumePlayback = _resumeAfterTimelineScrub;
    _timelineSeekInFlight = true;
    try {
      await _beginTimelineScrub();
      await _seekTo(position);
    } finally {
      if (request == _timelineSeekSerial) {
        _timelineSeekInFlight = false;
        _timelineScrubPause = null;
        _resumeAfterTimelineScrub = null;
        if (resumePlayback == true && _currentMedia != null) {
          await _player.play();
        }
      }
    }
  }

  Future<void> _seekTo(Duration position) async {
    if (_currentMedia == null) {
      return;
    }
    final total = _duration.value;
    final clamped = total > Duration.zero && position > total
        ? total
        : position < Duration.zero
        ? Duration.zero
        : position;
    if (_aiSubtitlesEnabled) {
      _aiSubtitleService.cancel();
      _aiSubtitleRequestSerial++;
      setState(() {
        _aiSubtitleBusy = false;
        _aiSubtitleText = null;
        _lastAiSubtitleKey = null;
        _aiSubtitleExpiresAt = null;
      });
    }
    _position.value = clamped;
    try {
      final dynamic nativePlayer = _player.platform;
      if (nativePlayer != null) {
        await nativePlayer.command([
          'seek',
          (clamped.inMilliseconds / 1000).toStringAsFixed(3),
          'absolute+exact',
        ]);
      } else {
        await _player.seek(clamped);
      }
    } catch (_) {
      await _player.seek(clamped);
    }
  }

  Future<void> _seekBy(Duration offset) async {
    await _seekTo(_position.value + offset);
  }

  Future<void> _setVolume(double value) async {
    final next = value.clamp(0, 100).toDouble();
    if (next > 0) {
      _lastAudibleVolume = next;
    }
    await _player.setVolume(next);
  }

  Future<void> _toggleMute() async {
    if (_volume.value > 0) {
      _lastAudibleVolume = _volume.value;
      await _setVolume(0);
    } else {
      await _setVolume(_lastAudibleVolume <= 0 ? 60 : _lastAudibleVolume);
    }
  }

  Future<void> _setRate(double rate) async {
    await _player.setRate(rate);
  }

  void _setFpsVisible(bool value) {
    if (_showFps == value) {
      return;
    }
    setState(() => _showFps = value);
    _handlePointerActivity();
    _fpsTimer?.cancel();
    _fpsTimer = null;
    if (!value) {
      _fps.value = null;
      return;
    }
    _refreshFps();
    _fpsTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _refreshFps(),
    );
  }

  Future<void> _refreshFps() async {
    if (!_showFps || _readingFps) {
      return;
    }
    _readingFps = true;
    try {
      double? value;
      if (_experimentalInterpolationEnabled) {
        value = _interpolationTargetFps;
      } else if (_interpolationEnabled) {
        double? displayFps;
        for (final property in const ['display-fps', 'estimated-display-fps']) {
          final displayRaw = await _getMpvProperty(property);
          final parsed = double.tryParse(displayRaw?.trim() ?? '');
          if (parsed != null && parsed.isFinite && parsed > 0) {
            displayFps = parsed;
            break;
          }
        }
        final target = _interpolationTargetFps;
        if (target != null) {
          value = displayFps != null && displayFps > 0 && target > displayFps
              ? displayFps
              : target;
        } else if (displayFps != null &&
            displayFps.isFinite &&
            displayFps > 0) {
          value = displayFps;
        }
      }
      if (value == null) {
        for (final property in const ['estimated-vf-fps', 'container-fps']) {
          final raw = await _getMpvProperty(property);
          final parsed = double.tryParse(raw?.trim() ?? '');
          if (parsed != null && parsed.isFinite && parsed > 0) {
            value = parsed;
            break;
          }
        }
      }
      if (mounted && _showFps) {
        _fps.value = value;
      }
    } finally {
      _readingFps = false;
    }
  }

  void _setPlaybackStatsVisible(bool value) {
    if (_showPlaybackStats == value) {
      return;
    }
    setState(() => _showPlaybackStats = value);
    _playbackStatsTimer?.cancel();
    _playbackStatsTimer = null;
    _lastCachedBytes = null;
    _lastStatsSampleAt = null;
    if (!value) {
      _playbackStats.value = null;
      return;
    }
    _refreshPlaybackStats();
    _playbackStatsTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _refreshPlaybackStats(),
    );
  }

  Future<void> _refreshPlaybackStats() async {
    if (!_showPlaybackStats || _currentMedia?.isNetwork != true || !mounted) {
      return;
    }
    double? parse(String? value) {
      final result = double.tryParse(value?.trim() ?? '');
      return result != null && result.isFinite ? result : null;
    }

    final speed = parse(await _getMpvProperty('cache-speed'));
    final cacheTime = parse(await _getMpvProperty('demuxer-cache-time'));
    final buffering = parse(await _getMpvProperty('cache-buffering-state'));
    final fps = parse(await _getMpvProperty('estimated-vf-fps'));
    var cachedBytes =
        parse(await _getMpvProperty('file-cache-bytes')) ??
        parse(await _getMpvProperty('demuxer-cache-bytes'));
    final now = DateTime.now();
    var effectiveSpeed = speed;
    if (effectiveSpeed == null &&
        cachedBytes != null &&
        _lastCachedBytes != null &&
        _lastStatsSampleAt != null) {
      final elapsed = now.difference(_lastStatsSampleAt!).inMilliseconds;
      if (elapsed > 0) {
        effectiveSpeed = ((cachedBytes - _lastCachedBytes!) * 1000 / elapsed)
            .clamp(0, 1e12)
            .toDouble();
      }
    }
    final width = _player.state.width;
    final height = _player.state.height;
    if (!mounted || !_showPlaybackStats) {
      return;
    }
    _playbackStats.value = _PlaybackStats(
      networkBytesPerSecond: effectiveSpeed,
      cachedBytes: cachedBytes?.round(),
      cachedDuration: cacheTime == null
          ? null
          : Duration(milliseconds: (cacheTime * 1000).round()),
      bufferingPercentage: buffering,
      fps: fps,
      resolution: width != null && height != null ? '$width x $height' : null,
    );
    _lastCachedBytes = cachedBytes?.round();
    _lastStatsSampleAt = now;
  }

  void _toggleTheme() {
    _handlePointerActivity();
    widget.onToggleTheme?.call();
  }

  Future<void> _toggleInterpolation() async {
    if (_switchingInterpolation) {
      return;
    }
    _holdControlsVisible();
    final next = !_interpolationEnabled;
    setState(() => _switchingInterpolation = true);

    try {
      if (next && _experimentalInterpolationEnabled) {
        await _disableExperimentalInterpolation();
      }
      final applied = await _applyMpvSettings(
        next
            ? _interpolationSettingsFor(_interpolationTargetFps)
            : _interpolationDisabledSettings,
      );
      if (!applied) {
        throw StateError('libmpv 插帧接口不可用');
      }
      if (next) {
        final interpolation = await _getMpvProperty('interpolation');
        if (interpolation != 'yes') {
          throw StateError('当前视频输出不支持 MEMC 插帧');
        }
      }
      if (!mounted) {
        return;
      }
      setState(() => _interpolationEnabled = next);
      if (_showFps) {
        await _refreshFps();
      }
    } catch (error) {
      await _applyMpvSettings(_interpolationDisabledSettings);
      _showMessage('MEMC 插帧启用失败：$error');
    } finally {
      if (mounted) {
        setState(() => _switchingInterpolation = false);
      }
    }
  }

  Future<void> _toggleExperimentalInterpolation() async {
    if (_switchingExperimentalInterpolation) {
      return;
    }
    if (_experimentalInterpolationEnabled) {
      await _disableExperimentalInterpolation();
      return;
    }
    final media = _currentMedia;
    final duration = _duration.value;
    if (media == null) {
      _showMessage('请先打开视频');
      return;
    }
    if (duration <= Duration.zero) {
      _showMessage('直播流或未知时长媒体暂不支持实验性插帧预处理');
      return;
    }
    if (_aiSuperResolutionEnabled) {
      await _disableAiSuperResolution();
    }
    _holdControlsVisible();
    setState(() {
      _switchingExperimentalInterpolation = true;
      _experimentalInterpolationProgress = 0;
      _experimentalInterpolationStatus = '正在准备 FFmpeg 插帧任务...';
    });
    try {
      if (_interpolationEnabled) {
        final interpolationDisabled = await _applyMpvSettings(
          _interpolationDisabledSettings,
        );
        if (!interpolationDisabled) {
          throw StateError('无法关闭 MEMC 插帧');
        }
        setState(() => _interpolationEnabled = false);
      }
      final position = _position.value;
      final result = await _experimentalInterpolationService.interpolate(
        source: media.source,
        title: media.title,
        duration: duration,
        targetFps: _interpolationTargetFps ?? 60,
        onProgress: (fraction, status) {
          if (!mounted) {
            return;
          }
          setState(() {
            _experimentalInterpolationProgress = fraction;
            _experimentalInterpolationStatus = status;
          });
        },
      );
      if (!mounted) {
        await _experimentalInterpolationService.deleteOutput(result.path);
        return;
      }
      setState(() {
        _experimentalOriginalMedia = media;
        _experimentalOriginalPosition = position;
        _experimentalOutputPath = result.path;
        _experimentalInterpolationEnabled = true;
        _switchingExperimentalInterpolation = false;
        _experimentalInterpolationProgress = 1;
        _experimentalInterpolationStatus = '插帧处理完成';
      });
      await _openMedia(
        MediaEntry(
          title: '${media.title} · 实验插帧',
          source: result.path,
          kind: MediaKind.local,
        ),
        remember: false,
      );
      if (position > Duration.zero) {
        await _player.seek(position);
      }
      if (_showFps) {
        await _refreshFps();
      }
    } on InterpolationCancelledException {
      if (mounted) {
        _showMessage('实验性插帧处理已取消');
      }
    } catch (error) {
      if (mounted) {
        _showMessage('实验性插帧处理失败：$error');
      }
    } finally {
      if (mounted) {
        setState(() {
          _switchingExperimentalInterpolation = false;
          _experimentalInterpolationProgress = null;
          _experimentalInterpolationStatus = '';
        });
      }
    }
  }

  Future<void> _disableExperimentalInterpolation() async {
    final original = _experimentalOriginalMedia;
    final outputPath = _experimentalOutputPath;
    final position = _position.value > Duration.zero
        ? _position.value
        : _experimentalOriginalPosition;
    if (mounted) {
      setState(() {
        _experimentalInterpolationEnabled = false;
        _experimentalOutputPath = null;
        _experimentalOriginalMedia = null;
        _experimentalOriginalPosition = Duration.zero;
      });
    }
    if (original != null) {
      await _openMedia(original, remember: false);
      if (position > Duration.zero) {
        await _player.seek(position);
      }
    }
    await _experimentalInterpolationService.deleteOutput(outputPath);
    if (_showFps) {
      await _refreshFps();
    }
  }

  Future<void> _toggleAiSuperResolution() async {
    if (_switchingAiSuperResolution) {
      return;
    }
    if (_aiSuperResolutionEnabled) {
      await _disableAiSuperResolution();
      return;
    }
    final media = _currentMedia;
    final duration = _duration.value;
    if (media == null) {
      _showMessage('请先打开视频');
      return;
    }
    if (duration <= Duration.zero) {
      _showMessage('直播流或未知时长媒体暂不支持 AI 超分预处理');
      return;
    }
    if (_experimentalInterpolationEnabled) {
      await _disableExperimentalInterpolation();
    }
    if (_aiSubtitlesEnabled) {
      _setAiSubtitlesEnabled(false);
    }
    final fpsRaw =
        await _getMpvProperty('estimated-vf-fps') ??
        await _getMpvProperty('container-fps');
    if (!mounted) {
      return;
    }
    final fps = double.tryParse(fpsRaw?.trim() ?? '') ?? 30;
    final position = _position.value;
    if (duration >= const Duration(minutes: 10)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final colors = dialogContext.luma;
          return AlertDialog(
            backgroundColor: colors.panel,
            title: const Text('AI 超分需要较长时间'),
            content: Text(
              '这个视频时长 ${formatDuration(duration)}。AI 超分需要逐帧提取和处理，'
              '可能持续数十分钟到数小时。处理期间可以随时取消，'
              '超过 1080p 的视频会自动限制为最高 4K 输出。',
              style: TextStyle(color: colors.textSecondary, height: 1.55),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('继续处理'),
              ),
            ],
          );
        },
      );
      if (confirmed != true || !mounted) {
        return;
      }
    }
    final estimatedBytes = _estimateSuperResolutionBytes(
      duration: duration,
      fps: fps,
      width: _player.state.width ?? 1920,
      height: _player.state.height ?? 1080,
    );
    final freeBytes = _tempFreeBytes;
    if (freeBytes != null && estimatedBytes > freeBytes * 0.7) {
      _showMessage(
        '临时磁盘空间不足：预计需要 ${_formatByteValue(estimatedBytes)}，'
        '当前可用 ${_formatByteValue(freeBytes)}。请先清理磁盘空间。',
      );
      return;
    }
    _restoreAnime4kAfterSuperResolution = _anime4kEnabled;
    if (_anime4kEnabled) {
      final disabled = await _applyAnime4k(false);
      if (!disabled) {
        _showMessage('无法暂停 Anime4K，已取消深度修复');
        return;
      }
      if (mounted) {
        setState(() => _anime4kEnabled = false);
      }
    }
    setState(() {
      _switchingAiSuperResolution = true;
      _aiSuperResolutionProgress = 0;
      _aiSuperResolutionStatus = '正在准备 Real-ESRGAN...';
    });
    try {
      final result = await _aiSuperResolutionService.enhance(
        source: media.source,
        title: media.title,
        duration: duration,
        sourceFps: fps,
        sourceWidth: _player.state.width,
        sourceHeight: _player.state.height,
        onProgress: (fraction, status) {
          if (!mounted) {
            return;
          }
          setState(() {
            _aiSuperResolutionProgress = fraction;
            _aiSuperResolutionStatus = status;
          });
        },
      );
      if (!mounted) {
        await _aiSuperResolutionService.deleteOutput(result.path);
        return;
      }
      setState(() {
        _aiSuperResolutionEnabled = true;
        _aiSuperResolutionOutputPath = result.path;
        _aiSuperResolutionOriginalMedia = media;
        _aiSuperResolutionOriginalPosition = position;
        _switchingAiSuperResolution = false;
        _aiSuperResolutionProgress = 1;
        _aiSuperResolutionStatus = 'AI 超分处理完成';
      });
      await _openMedia(
        MediaEntry(
          title: '${media.title} · AI 修复',
          source: result.path,
          kind: MediaKind.local,
        ),
        remember: false,
      );
      if (position > Duration.zero) {
        await _player.seek(position);
      }
    } on AiSuperResolutionCancelledException {
      if (mounted) {
        _showMessage('AI 超分处理已取消');
      }
    } catch (error) {
      if (mounted) {
        _showMessage('AI 超分处理失败：$error');
      }
    } finally {
      if (mounted) {
        setState(() {
          _switchingAiSuperResolution = false;
          _aiSuperResolutionProgress = null;
          _aiSuperResolutionStatus = '';
        });
      }
    }
  }

  Future<void> _disableAiSuperResolution() async {
    final original = _aiSuperResolutionOriginalMedia;
    final outputPath = _aiSuperResolutionOutputPath;
    final position = _position.value > Duration.zero
        ? _position.value
        : _aiSuperResolutionOriginalPosition;
    if (mounted) {
      setState(() {
        _aiSuperResolutionEnabled = false;
        _aiSuperResolutionOutputPath = null;
        _aiSuperResolutionOriginalMedia = null;
        _aiSuperResolutionOriginalPosition = Duration.zero;
      });
    }
    if (original != null) {
      await _openMedia(original, remember: false);
      if (position > Duration.zero) {
        await _player.seek(position);
      }
    }
    await _aiSuperResolutionService.deleteOutput(outputPath);
    if (_restoreAnime4kAfterSuperResolution) {
      final restored = await _applyAnime4k(true);
      if (restored && mounted) {
        setState(() => _anime4kEnabled = true);
      }
    }
    _restoreAnime4kAfterSuperResolution = true;
  }

  Future<void> _discardAiSuperResolutionOutput() async {
    final outputPath = _aiSuperResolutionOutputPath;
    if (outputPath == null) {
      return;
    }
    if (mounted) {
      setState(() {
        _anime4kEnabled = _restoreAnime4kAfterSuperResolution;
        _aiSuperResolutionEnabled = false;
        _aiSuperResolutionOutputPath = null;
        _aiSuperResolutionOriginalMedia = null;
        _aiSuperResolutionOriginalPosition = Duration.zero;
      });
    }
    _restoreAnime4kAfterSuperResolution = true;
    await _aiSuperResolutionService.deleteOutput(outputPath);
  }

  Future<void> _discardExperimentalOutput() async {
    final outputPath = _experimentalOutputPath;
    if (outputPath == null) {
      return;
    }
    if (mounted) {
      setState(() {
        _experimentalInterpolationEnabled = false;
        _experimentalOutputPath = null;
        _experimentalOriginalMedia = null;
        _experimentalOriginalPosition = Duration.zero;
      });
    }
    await _experimentalInterpolationService.deleteOutput(outputPath);
  }

  Future<void> _setInterpolationTarget(double? fps) async {
    if (_experimentalInterpolationEnabled) {
      _showMessage('请先关闭实验性插帧，再修改目标帧率');
      return;
    }
    if (_switchingInterpolation || _interpolationTargetFps == fps) {
      return;
    }
    _holdControlsVisible();
    final previous = _interpolationTargetFps;
    setState(() => _interpolationTargetFps = fps);
    if (!_interpolationEnabled) {
      return;
    }
    setState(() => _switchingInterpolation = true);
    try {
      final applied = await _applyMpvSettings(_interpolationSettingsFor(fps));
      if (!applied) {
        throw StateError('libmpv 插帧目标帧率接口不可用');
      }
      if (_showFps) {
        await _refreshFps();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _interpolationTargetFps = previous);
      }
      await _applyMpvSettings(_interpolationSettingsFor(previous));
      _showMessage('MEMC 目标帧率设置失败：$error');
    } finally {
      if (mounted) {
        setState(() => _switchingInterpolation = false);
      }
    }
  }

  Future<void> _toggleFullscreen() async {
    final next = !_isFullscreen;
    _window?.isFullScreen = next;
    unawaited(
      _applyWindowChrome(fullscreen: next, glassPlayback: _isGlassPlayback),
    );
    if (mounted) {
      if (next) {
        _controlsHoldUntil = null;
      }
      setState(() {
        _isFullscreen = next;
        _controlsVisible = true;
      });
      _scheduleControlsHide();
    }
  }

  Future<void> _toggleGlassPlayback() async {
    await _setGlassPlayback(!_isGlassPlayback);
  }

  Future<void> _setGlassPlayback(bool enabled) async {
    if (_switchingGlassPlayback || _isGlassPlayback == enabled) {
      return;
    }
    _switchingGlassPlayback = true;
    try {
      if (enabled) {
        await _enterGlassWindow();
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _isGlassPlayback = enabled;
        _controlsVisible = true;
      });
      _preferredGlassPlayback = enabled;
      PlayerPreferences.saveGlassPlayback(enabled);
      _controlsHoldUntil = null;
      _cancelControlsTimer();
      if (_playing) {
        _scheduleControlsHide();
      }
      await _applyWindowChrome(
        fullscreen: _isFullscreen,
        glassPlayback: enabled,
      );
      if (!enabled) {
        await _restoreWindowAfterGlass();
      }
    } finally {
      _switchingGlassPlayback = false;
    }
  }

  Future<void> _enterGlassWindow() async {
    final window = _window;
    if (window == null) {
      return;
    }
    _glassWindowAnchorBounds = window.bounds.toRect();
    _windowAspectRatioBeforeGlass = window.aspectRatio;
    _windowMaximizedBeforeGlass = window.isMaximized;
    _windowResizableBeforeGlass = window.isResizable;
    if (window.isMaximized) {
      window.unmaximize();
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    window.minimumSize = const Size(320, 180).toNative();
    window.aspectRatio = _videoAspectRatio ?? 16 / 9;
    window.isResizable = true;
    await _fitGlassWindowToAspectRatio();
  }

  Future<void> _fitGlassWindowToAspectRatio() async {
    final window = _window;
    final anchor = _glassWindowAnchorBounds;
    final aspectRatio = _videoAspectRatio;
    if (window == null || anchor == null || aspectRatio == null) {
      return;
    }
    var width = anchor.width;
    var height = width / aspectRatio;
    if (height > anchor.height) {
      height = anchor.height;
      width = height * aspectRatio;
    }
    final fitted = Rect.fromCenter(
      center: anchor.center,
      width: width,
      height: height,
    );
    window.bounds = fitted.toNative();
  }

  Future<void> _restoreWindowAfterGlass() async {
    final window = _window;
    if (window == null) {
      return;
    }
    window.aspectRatio = _windowAspectRatioBeforeGlass;
    window.minimumSize = const Size(900, 580).toNative();
    window.isResizable = _windowResizableBeforeGlass;
    final anchor = _glassWindowAnchorBounds;
    if (anchor != null) {
      window.bounds = anchor.toNative();
    }
    if (_windowMaximizedBeforeGlass) {
      window.maximize();
    }
    _glassWindowAnchorBounds = null;
  }

  Future<void> _applyWindowChrome({
    required bool fullscreen,
    bool glassPlayback = false,
  }) async {
    final borderless = fullscreen || glassPlayback;
    try {
      await _windowChannel.invokeMethod<void>('setWindowChrome', {
        'rounded': !borderless,
        'showBorder': !borderless,
        'glass': glassPlayback,
      });
    } on PlatformException {
      // Window styling is optional when the platform channel is unavailable.
    }
  }

  void _minimizeWindow() {
    _window?.minimize();
  }

  void _toggleMaximizeWindow() {
    final window = _window;
    if (window == null) {
      return;
    }
    final next = !window.isMaximized;
    if (next) {
      window.maximize();
    } else {
      window.unmaximize();
    }
    if (mounted) {
      setState(() => _isMaximized = next);
    }
  }

  void _closeWindow() {
    PlayerPreferences.saveGlassPlayback(_isGlassPlayback);
    final window = _window;
    if (window == null || !window.close()) {
      exit(0);
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    final colors = context.luma;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: colors.panelRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colors.border),
          ),
        ),
      );
  }

  void _scheduleControlsHide() {
    _controlsTimer?.cancel();
    if (!_playing) {
      return;
    }
    final now = DateTime.now();
    final holdUntil = _controlsHoldUntil;
    if (holdUntil != null && holdUntil.isAfter(now)) {
      _controlsTimer = Timer(holdUntil.difference(now), () {
        _controlsHoldUntil = null;
        _scheduleControlsHide();
      });
      return;
    }
    _controlsHoldUntil = null;
    if (_controlsHovered) {
      return;
    }
    _controlsTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted && _playing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _cancelControlsTimer() {
    _controlsTimer?.cancel();
    _controlsTimer = null;
  }

  void _handlePointerActivity({bool revealControls = true}) {
    if (!mounted) {
      return;
    }
    if (revealControls && !_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _scheduleControlsHide();
  }

  void _holdControlsVisible([Duration duration = const Duration(seconds: 4)]) {
    if (!mounted) {
      return;
    }
    final until = DateTime.now().add(duration);
    final current = _controlsHoldUntil;
    if (current == null || until.isAfter(current)) {
      _controlsHoldUntil = until;
    }
    _cancelControlsTimer();
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _scheduleControlsHide();
  }

  void _handleSidePanelHover(bool hovering) {
    if (!mounted) {
      return;
    }
    _scheduleControlsHide();
  }

  void _handleControlsHover(bool hovering) {
    if (!mounted || _controlsHovered == hovering) {
      return;
    }
    _controlsHovered = hovering;
    if (hovering) {
      _cancelControlsTimer();
      if (!_controlsVisible) {
        setState(() => _controlsVisible = true);
      }
    } else {
      _scheduleControlsHide();
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    final firstPress = event is KeyDownEvent;
    if (key == LogicalKeyboardKey.space && firstPress) {
      _togglePlayback();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekBy(const Duration(seconds: -10));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekBy(const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _setVolume(_volume.value + 5);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _setVolume(_volume.value - 5);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM && firstPress) {
      _toggleMute();
      return KeyEventResult.handled;
    }
    if (firstPress &&
        (key == LogicalKeyboardKey.keyF ||
            key == LogicalKeyboardKey.f11 ||
            key == LogicalKeyboardKey.escape) &&
        (key != LogicalKeyboardKey.escape ||
            _isFullscreen ||
            _isGlassPlayback)) {
      if (key == LogicalKeyboardKey.escape && _isGlassPlayback) {
        unawaited(_toggleGlassPlayback());
        return KeyEventResult.handled;
      }
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleWindowEvent(WindowEvent event) {
    if (!mounted) {
      return;
    }
    if (event is WindowCloseRequestedEvent) {
      PlayerPreferences.saveGlassPlayback(_isGlassPlayback);
    } else if (event is WindowMaximizedEvent) {
      setState(() => _isMaximized = true);
    } else if (event is WindowRestoredEvent) {
      setState(() => _isMaximized = _window?.isMaximized ?? false);
    } else if (event is WindowEnteredFullScreenEvent && !_isFullscreen) {
      setState(() => _isFullscreen = true);
      _controlsHoldUntil = null;
      _scheduleControlsHide();
    } else if (event is WindowExitedFullScreenEvent && _isFullscreen) {
      setState(() => _isFullscreen = false);
    }
  }

  @override
  void dispose() {
    _cancelControlsTimer();
    _fpsTimer?.cancel();
    _playbackStatsTimer?.cancel();
    _thumbnailDebounce?.cancel();
    _aiSubtitleTimer?.cancel();
    _anime4kApplyTimer?.cancel();
    _dynamicRangeTimer?.cancel();
    _nativeInputTimer?.cancel();
    _dynamicRangeProbeService.cancel();
    _aiSubtitleService.dispose();
    _downloadService.cancel();
    _aiSuperResolutionService.cancel();
    unawaited(
      _aiSuperResolutionService.deleteOutput(_aiSuperResolutionOutputPath),
    );
    _experimentalInterpolationService.cancel();
    unawaited(
      _experimentalInterpolationService.deleteOutput(_experimentalOutputPath),
    );
    _thumbnailService.dispose();
    final listenerId = _windowListenerId;
    if (listenerId != null) {
      _window?.removeListener(listenerId);
    }
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _player.dispose();
    _position.dispose();
    _duration.dispose();
    _volume.dispose();
    _buffering.dispose();
    _fps.dispose();
    _seekPreview.dispose();
    _playbackStats.dispose();
    _dynamicRange.dispose();
    _compactInspectorRevision.dispose();
    super.dispose();
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _compactInspectorRevision.value++;
  }

  @override
  Widget build(BuildContext context) {
    _scheduleNativeVideoBoundsSync();
    final colors = context.luma;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final usePlayerStage = _isFullscreen || _isGlassPlayback;
    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: usePlayerStage
            ? Colors.black
            : colors.background.withValues(alpha: 1),
        body: usePlayerStage
            ? _buildPlayerStage(
                fullscreen: _isFullscreen,
                glassPlayback: _isGlassPlayback,
              )
            : Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(_windowRadius),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF252D29)
                        : const Color(0xFFD9E0DC),
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? const [
                            Color(0xFF111714),
                            Color(0xFF0A0D0C),
                            Color(0xFF080B0A),
                          ]
                        : const [
                            Color(0xFFF8FAF8),
                            Color(0xFFEEF2EF),
                            Color(0xFFE9EEEA),
                          ],
                  ),
                ),
                child: SafeArea(
                  child: Column(
                    children: [
                      _buildHeader(),
                      Expanded(child: _buildWorkspace()),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildHeader() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final colors = context.luma;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final compactHeader = constraints.maxWidth < 1040;
        final showNowPlaying = constraints.maxWidth >= 1040;
        final showActionLabels = constraints.maxWidth >= 1230;
        final showInspectorButton = constraints.maxWidth < _inspectorBreakpoint;
        final current = _currentMedia;
        final statusLabel = current == null
            ? 'READY'
            : _playing
            ? 'PLAYING'
            : 'PAUSED';
        final statusColor = current == null || _playing
            ? colors.mint
            : colors.textMuted;
        return Container(
          height: compactHeader ? 68 : 76,
          padding: EdgeInsets.symmetric(horizontal: compactHeader ? 14 : 22),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? const [Color(0xFA131916), Color(0xF20D1210)]
                  : const [Color(0xFFFFFFFF), Color(0xFFF7F9F7)],
            ),
            border: Border(
              bottom: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.055)
                    : colors.borderSoft,
              ),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.055),
                blurRadius: 24,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: DragToMoveArea(
                  window: _window,
                  child: Row(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(9),
                          boxShadow: [
                            BoxShadow(
                              color: colors.mint.withValues(alpha: 0.2),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: const LumaMark(size: 38),
                      ),
                      const SizedBox(width: 13),
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Luna Player',
                            style: TextStyle(
                              fontFamily: 'Manrope',
                              fontSize: 17,
                              height: 1.05,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0,
                            ),
                          ),
                          if (!compactHeader) ...[
                            const SizedBox(height: 4),
                            const Text(
                              'PLAYER / DESKTOP',
                              style: TextStyle(
                                fontFamily: 'Manrope',
                                fontSize: 8,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (showNowPlaying) ...[
                        const SizedBox(width: 20),
                        Container(
                          width: 1,
                          height: 34,
                          color: colors.borderSoft,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: current == null
                                        ? [colors.panelSoft, colors.panelRaised]
                                        : [
                                            colors.mint.withValues(alpha: 0.24),
                                            colors.mintSoft,
                                          ],
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: current == null
                                        ? colors.borderSoft
                                        : colors.mint.withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Icon(
                                  current == null
                                      ? Icons.motion_photos_on_outlined
                                      : _playing
                                      ? Icons.graphic_eq_rounded
                                      : Icons.movie_outlined,
                                  size: 18,
                                  color: current == null
                                      ? colors.textMuted
                                      : colors.mint,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      current?.title ?? '银幕待命',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      current == null
                                          ? '本地文件 / 网络串流'
                                          : current.isNetwork
                                          ? sourceHost(current.source)
                                          : '本地媒体',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 9,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (_interpolationEnabled) ...[
                                _StatusPill(
                                  icon: Icons.movie_filter_outlined,
                                  label: 'MEMC',
                                  color: colors.amber,
                                ),
                                const SizedBox(width: 6),
                              ],
                              _StatusPill(
                                icon: current == null || _playing
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.pause_rounded,
                                label: statusLabel,
                                color: statusColor,
                              ),
                            ],
                          ),
                        ),
                      ] else
                        const Spacer(),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              if (showActionLabels) ...[
                OutlinedButton.icon(
                  onPressed: _pickLocalMedia,
                  icon: const Icon(Icons.folder_open_rounded, size: 17),
                  label: const Text('本地视频'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(108, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    foregroundColor: colors.textPrimary,
                    backgroundColor: isDark
                        ? Colors.white.withValues(alpha: 0.035)
                        : colors.panelSoft,
                    side: BorderSide(color: colors.borderSoft),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _showNetworkDialog,
                  icon: const Icon(Icons.language_rounded, size: 17),
                  label: const Text('网络地址'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(108, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    backgroundColor: colors.mint,
                    foregroundColor: colors.ink,
                  ),
                ),
              ] else ...[
                IconButton(
                  onPressed: _pickLocalMedia,
                  tooltip: '打开本地视频',
                  icon: const Icon(Icons.folder_open_rounded, size: 19),
                  color: colors.textSecondary,
                  style: IconButton.styleFrom(
                    backgroundColor: isDark
                        ? Colors.white.withValues(alpha: 0.035)
                        : colors.panelSoft,
                    side: BorderSide(color: colors.borderSoft),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  onPressed: _showNetworkDialog,
                  tooltip: '播放网络地址',
                  icon: const Icon(Icons.language_rounded, size: 19),
                  style: IconButton.styleFrom(
                    backgroundColor: colors.mint,
                    foregroundColor: colors.ink,
                  ),
                ),
              ],
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.03)
                      : colors.panelSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.borderSoft),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_currentMedia?.isNetwork == true)
                      _DownloadActionButton(
                        downloading: _downloading,
                        progress: _downloadProgress,
                        status: _downloadStatus,
                        grouped: true,
                        onPressed: _downloadCurrentMedia,
                      ),
                    _GlassModeActionButton(
                      active: false,
                      enabled: true,
                      grouped: true,
                      onPressed: _toggleGlassPlayback,
                    ),
                    _UpdateActionButton(
                      busy: _checkingUpdate || _installingUpdate,
                      progress: _installingUpdate ? _updateProgress : null,
                      grouped: true,
                      onPressed: _checkForUpdates,
                    ),
                    Container(
                      width: 1,
                      height: 20,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      color: colors.borderSoft,
                    ),
                    _ThemeToggleButton(
                      lightTheme: widget.lightTheme,
                      grouped: true,
                      onPressed: _toggleTheme,
                    ),
                    if (showInspectorButton)
                      IconButton(
                        onPressed: _showCompactInspector,
                        tooltip: '播放与增强',
                        icon: const Icon(Icons.tune_rounded, size: 19),
                        color: colors.textSecondary,
                        style: IconButton.styleFrom(
                          minimumSize: const Size(38, 38),
                          maximumSize: const Size(38, 38),
                          padding: EdgeInsets.zero,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 9),
              _WindowControls(
                maximized: _isMaximized,
                onMinimize: _minimizeWindow,
                onToggleMaximize: _toggleMaximizeWindow,
                onClose: _closeWindow,
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showCompactInspector() async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      barrierDismissible: false,
      builder: (dialogContext) {
        final mediaSize = MediaQuery.sizeOf(dialogContext);
        return Dialog(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_panelRadius),
            side: BorderSide.none,
          ),
          insetPadding: const EdgeInsets.all(16),
          child: SizedBox(
            width: 372,
            height: (mediaSize.height - 120).clamp(420, 720).toDouble(),
            child: ValueListenableBuilder<int>(
              valueListenable: _compactInspectorRevision,
              builder: (context, revision, child) {
                return _buildSidePanel(glassMode: true);
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildWorkspace() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compactWorkspace = constraints.maxWidth < 1000;
        final showSidePanel = constraints.maxWidth >= _inspectorBreakpoint;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final sidePanelWidth = constraints.maxWidth >= 1480 ? 368.0 : 346.0;
        final edgePadding = compactWorkspace ? 12.0 : 20.0;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [
                      Color(0xFF0E1411),
                      Color(0xFF0A0E0C),
                      Color(0xFF080B0A),
                    ]
                  : const [
                      Color(0xFFF4F7F4),
                      Color(0xFFEDF1EE),
                      Color(0xFFE8EDE9),
                    ],
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              edgePadding,
              compactWorkspace ? 12 : 18,
              edgePadding,
              compactWorkspace ? 12 : 20,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildPlayerStage()),
                if (showSidePanel) ...[
                  const SizedBox(width: 16),
                  SizedBox(width: sidePanelWidth, child: _buildSidePanel()),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPlayerStage({
    bool fullscreen = false,
    bool glassPlayback = false,
  }) {
    return _buildPlayerStageShell(
      fullscreen: fullscreen,
      glassPlayback: glassPlayback,
    );
  }

  Widget _buildPlayerStageShell({
    required bool fullscreen,
    required bool glassPlayback,
  }) {
    final colors = context.luma;
    final cinematic = fullscreen || glassPlayback;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final stageBase = cinematic
        ? Colors.black
        : colors.stageBackground.withValues(alpha: 1);
    final playerControls = _PlayerControls(
      position: _position,
      duration: _duration,
      playing: _playing,
      volume: _volume,
      rate: _rate,
      dynamicRange: _dynamicRange,
      seekPreview: _seekPreview,
      interpolationEnabled: _interpolationEnabled,
      switchingInterpolation: _switchingInterpolation,
      subtitlesEnabled: _subtitlesEnabled,
      fullscreen: _isFullscreen,
      glassPlayback: glassPlayback,
      lowPerformanceMode: _lowPerformanceMode,
      onTogglePlayback: _togglePlayback,
      onSeekStart: _beginTimelineScrub,
      onSeekEnd: _endTimelineScrub,
      onSeekBy: _seekBy,
      onVolumeChanged: _setVolume,
      onToggleMute: _toggleMute,
      onRateChanged: _setRate,
      onSeekPreview: _requestSeekPreview,
      onSeekPreviewExit: _clearSeekPreview,
      onToggleInterpolation: _toggleInterpolation,
      onToggleSubtitles: _toggleSubtitles,
      onToggleFullscreen: _toggleFullscreen,
    );
    final themedPlayerControls = glassPlayback
        ? Theme(
            data: Theme.of(context).copyWith(
              extensions: [
                colors.copyWith(
                  panel: const Color(0xFF12171C),
                  panelRaised: const Color(0xFF1A2027),
                  panelSoft: const Color(0xFF14191E),
                  border: const Color(0x24FFFFFF),
                  borderSoft: const Color(0x14FFFFFF),
                  textPrimary: const Color(0xFFF7FAFC),
                  textSecondary: const Color(0xFFC8D0D8),
                  textMuted: const Color(0xFF8D98A4),
                  controlBackground: const Color(0xE612171C),
                  controlTextPrimary: const Color(0xFFF7FAFC),
                  controlTextSecondary: const Color(0xFFC8D0D8),
                  controlBorder: const Color(0x24FFFFFF),
                  overlayBackground: const Color(0xF20B0F13),
                ),
              ],
            ),
            child: playerControls,
          )
        : playerControls;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: cinematic
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? const [Color(0xFF0D1210), Color(0xFF080B0A)]
                    : const [Color(0xFFFFFFFF), Color(0xFFE8EDE9)],
              ),
        color: stageBase,
        borderRadius: cinematic
            ? BorderRadius.zero
            : BorderRadius.circular(_windowRadius - 4),
        border: cinematic
            ? null
            : Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.075)
                    : colors.border.withValues(alpha: 0.82),
              ),
        boxShadow: cinematic
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.09),
                  blurRadius: 34,
                  offset: const Offset(0, 14),
                ),
              ],
      ),
      child: Column(
        children: [
          _buildGlassHeaderDock(glassPlayback),
          if (!cinematic && _currentMedia == null) const _NativeStageHeader(),
          Expanded(
            child: MouseRegion(
              onEnter: (_) => _handlePointerActivity(),
              onHover: (_) => _handlePointerActivity(),
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerMove: (_) => _handlePointerActivity(),
                onPointerSignal: (_) => _handlePointerActivity(),
                onPointerDown: (_) => _handlePointerActivity(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _currentMedia == null ? null : _handleStageTap,
                  onSecondaryTapDown: _showStageContextMenu,
                  onDoubleTap: _toggleFullscreen,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _EmptyStage(
                          colors: colors,
                          cinematic: cinematic,
                        ),
                      ),
                      if (_currentMedia != null)
                        Positioned.fill(
                          child: KeyedSubtree(
                            key: _nativeVideoKey,
                            child: ColoredBox(
                              color: cinematic
                                  ? Colors.black
                                  : colors.stageBackground,
                            ),
                          ),
                        ),
                      if (_currentMedia == null)
                        Positioned.fill(
                          child: _EmptyStageActions(
                            onOpenLocal: _pickLocalMedia,
                            onOpenNetwork: _showNetworkDialog,
                            cinematic: cinematic,
                          ),
                        ),
                      if (_currentMedia != null)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: _controlsVisible ? 1 : 0,
                              duration: const Duration(milliseconds: 180),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.58),
                                    ],
                                    stops: const [0.58, 1],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (_error != null)
                        Positioned.fill(
                          child: _ErrorOverlay(
                            message: _error!,
                            onRetry: _currentMedia == null
                                ? null
                                : () => _openMedia(_currentMedia!),
                            onDismiss: () => setState(() => _error = null),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_currentMedia != null)
            ValueListenableBuilder<bool>(
              valueListenable: _buffering,
              builder: (context, buffering, child) {
                return _buildDockedFooter(
                  themedPlayerControls,
                  glassPlayback: glassPlayback,
                  fullscreen: fullscreen,
                  buffering: buffering,
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildGlassHeaderDock(bool glassPlayback) {
    if (!glassPlayback || !_controlsVisible) {
      return const SizedBox.shrink();
    }
    return _GlassPlaybackHeader(
      window: _window,
      title: _currentMedia?.title ?? 'Luna Player',
      playing: _playing,
      onExitGlassPlayback: _toggleGlassPlayback,
      onMinimize: _minimizeWindow,
      onToggleMaximize: _toggleMaximizeWindow,
      onClose: _closeWindow,
      onOpenControls: _showCompactInspector,
    );
  }

  Widget _buildDockedFooter(
    Widget controls, {
    required bool glassPlayback,
    required bool fullscreen,
    required bool buffering,
  }) {
    final showSubtitle =
        _subtitlesEnabled && _aiSubtitleText?.isNotEmpty == true;
    final showStatus =
        _showFps ||
        (_showPlaybackStats && _currentMedia?.isNetwork == true) ||
        _downloading ||
        _switchingExperimentalInterpolation ||
        _switchingAiSuperResolution ||
        _loadingMedia ||
        buffering;
    if (!_controlsVisible && !showSubtitle && !showStatus) {
      return const SizedBox.shrink();
    }
    final horizontal = glassPlayback
        ? 20.0
        : fullscreen
        ? 16.0
        : 12.0;
    final bottom = glassPlayback
        ? 18.0
        : fullscreen
        ? 16.0
        : 12.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_controlsVisible)
            ValueListenableBuilder<_SeekPreviewState?>(
              valueListenable: _seekPreview,
              builder: (context, preview, child) {
                if (preview == null) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: 180,
                      child: _SeekPreviewCard(preview: _seekPreview),
                    ),
                  ),
                );
              },
            ),
          if (showSubtitle) _buildAiSubtitleDock(),
          if (showStatus) ...[
            const SizedBox(height: 8),
            _buildDockedStatusRail(buffering),
          ],
          if (_controlsVisible) ...[
            const SizedBox(height: 8),
            MouseRegion(
              onEnter: (_) => _handleControlsHover(true),
              onExit: (_) => _handleControlsHover(false),
              child: glassPlayback
                  ? Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 780),
                        child: controls,
                      ),
                    )
                  : controls,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAiSubtitleDock() {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 760),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.76),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Text(
          _aiSubtitleText!,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            height: 1.35,
            fontWeight: FontWeight.w600,
            shadows: [
              Shadow(color: Colors.black, blurRadius: 3, offset: Offset(0, 1)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDockedStatusRail(bool buffering) {
    final colors = context.luma;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.start,
      children: [
        if (buffering || _loadingMedia)
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: colors.controlBackground.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: colors.controlBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: colors.mint,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '缓冲中',
                  style: TextStyle(
                    color: colors.controlTextSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        if (_showFps) _FpsBadge(fps: _fps),
        if (_showPlaybackStats && _currentMedia?.isNetwork == true)
          SizedBox(
            width: 252,
            child: _PlaybackStatsPanel(
              stats: _playbackStats,
              onClose: () => _setPlaybackStatsVisible(false),
            ),
          ),
        if (_downloading)
          SizedBox(
            width: 276,
            child: _DownloadTaskCard(
              title: _downloadTitle,
              status: _downloadStatus,
              progress: _downloadProgress,
              onCancel: _downloadService.cancel,
            ),
          ),
        if (_switchingExperimentalInterpolation)
          SizedBox(
            width: 276,
            child: _DownloadTaskCard(
              title: '实验性插帧处理',
              status: _experimentalInterpolationStatus,
              progress: _experimentalInterpolationProgress,
              onCancel: _experimentalInterpolationService.cancel,
            ),
          ),
        if (_switchingAiSuperResolution)
          SizedBox(
            width: 276,
            child: _DownloadTaskCard(
              title: 'Real-ESRGAN 高质量超分',
              status: _aiSuperResolutionStatus,
              progress: _aiSuperResolutionProgress,
              onCancel: _aiSuperResolutionService.cancel,
            ),
          ),
      ],
    );
  }

  Widget _buildSidePanel({bool glassMode = false}) {
    final baseColors = context.luma;
    final colors = glassMode ? _glassPanelColors(baseColors) : baseColors;
    final isDark = glassMode || Theme.of(context).brightness == Brightness.dark;
    final panelStart = Color.alphaBlend(
      Colors.white.withValues(alpha: isDark ? 0.045 : 0.1),
      colors.panel.withValues(alpha: 0.82),
    );
    final panel = MouseRegion(
      onEnter: (_) => _handleSidePanelHover(true),
      onExit: (_) => _handleSidePanelHover(false),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: isDark ? null : colors.panel,
          gradient: isDark
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    panelStart,
                    colors.panelSoft.withValues(alpha: 0.92),
                  ],
                )
              : null,
          borderRadius: BorderRadius.circular(glassMode ? _panelRadius : 12),
          border: glassMode
              ? null
              : Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : colors.border.withValues(alpha: 0.76),
                ),
          boxShadow: glassMode
              ? const []
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.08),
                    blurRadius: 30,
                    offset: const Offset(0, 14),
                  ),
                ],
        ),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Column(
            children: [
              if (!glassMode)
                Container(
                  height: 2,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        colors.mint.withValues(alpha: 0),
                        colors.mint.withValues(alpha: 0.7),
                        colors.amber.withValues(alpha: 0.45),
                        colors.amber.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 17, 16, 15),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            colors.mint.withValues(alpha: 0.18),
                            colors.mintSoft,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: colors.mint.withValues(alpha: 0.22),
                        ),
                      ),
                      child: Icon(
                        Icons.tune_rounded,
                        size: 19,
                        color: colors.mint,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '控制台',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'PLAYBACK SYSTEM',
                          style: TextStyle(
                            fontFamily: 'Manrope',
                            color: colors.textMuted,
                            fontSize: 8,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    _StatusPill(
                      icon: _currentMedia == null
                          ? Icons.radio_button_checked_rounded
                          : _playing
                          ? Icons.graphic_eq_rounded
                          : Icons.pause_rounded,
                      label: _currentMedia == null
                          ? 'READY'
                          : _playing
                          ? 'PLAYING'
                          : 'PAUSED',
                      color: _currentMedia == null
                          ? colors.mint
                          : _playing
                          ? colors.mint
                          : colors.textMuted,
                    ),
                    if (glassMode) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        tooltip: '关闭控制栏',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 17),
                        color: colors.textMuted,
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 15),
                child: _InspectorTabs(
                  selected: _inspectorTab,
                  onChanged: (tab) => setState(() => _inspectorTab = tab),
                ),
              ),
              Divider(color: colors.borderSoft, height: 1),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.025, 0),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    );
                  },
                  child: _inspectorTab == _InspectorTab.playback
                      ? _buildPlaybackInspector(colors)
                      : _buildEnhancementInspector(colors),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!glassMode) {
      return panel;
    }
    final borderedPanel = Container(
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_panelRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.05),
            Colors.white.withValues(alpha: 0.008),
            Colors.white.withValues(alpha: 0.035),
          ],
          stops: const [0, 0.52, 1],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.34),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_panelRadius - 1),
        child: panel,
      ),
    );
    final glassTheme = LumaTheme.dark.copyWith(extensions: [colors]);
    return Theme(
      data: glassTheme,
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: glassTheme.textTheme.bodyMedium!.copyWith(
            color: colors.textPrimary,
          ),
          child: IconTheme(
            data: glassTheme.iconTheme.copyWith(color: colors.textSecondary),
            child: borderedPanel,
          ),
        ),
      ),
    );
  }

  Widget _buildPlaybackInspector(LumaColors colors) {
    return ListView(
      key: const ValueKey('playback-inspector'),
      padding: const EdgeInsets.fromLTRB(16, 17, 16, 22),
      children: [
        _NowPlayingSummary(media: _currentMedia, duration: _duration),
        const SizedBox(height: 22),
        const _InspectorSectionLabel(title: '播放增强', trailing: 'MOTION'),
        const SizedBox(height: 9),
        _EnhancementSetting(
          icon: Icons.movie_filter_outlined,
          title: 'MEMC 插帧',
          enabledSubtitle: '显示同步 · 帧间平滑',
          disabledSubtitle: '关闭 · 保持原帧率',
          activeColor: colors.mint,
          enabled: _interpolationEnabled,
          busy: _switchingInterpolation,
          onChanged: (_) => _toggleInterpolation(),
        ),
        if (_interpolationEnabled) ...[
          const SizedBox(height: 8),
          _InterpolationTargetSelector(
            value: _interpolationTargetFps,
            busy: _switchingInterpolation,
            onOpened: _holdControlsVisible,
            onChanged: _setInterpolationTarget,
          ),
        ],
        const SizedBox(height: 22),
        const _InspectorSectionLabel(title: 'AI 字幕', trailing: 'WHISPER'),
        const SizedBox(height: 9),
        _AiSubtitleSetting(
          enabled: _aiSubtitlesEnabled,
          busy: _aiSubtitleBusy,
          language: _aiSubtitleLanguage,
          onChanged: _setAiSubtitlesEnabled,
          onLanguageChanged: _setAiSubtitleLanguage,
        ),
        const SizedBox(height: 22),
        _InspectorSectionLabel(title: '最近播放', trailing: '${_recent.length}'),
        const SizedBox(height: 8),
        if (_recent.isEmpty)
          const SizedBox(height: 100, child: _RecentEmptyState())
        else
          for (final media in _recent)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: _RecentMediaTile(
                media: media,
                active: media.source == _currentMedia?.source,
                onTap: () => _openMedia(media),
              ),
            ),
      ],
    );
  }

  Widget _buildEnhancementInspector(LumaColors colors) {
    return ListView(
      key: const ValueKey('enhancement-inspector'),
      padding: const EdgeInsets.fromLTRB(16, 17, 16, 22),
      children: [
        const _InspectorSectionLabel(title: '实时轻超分', trailing: 'GPU'),
        const SizedBox(height: 9),
        _EnhancementSetting(
          icon: Icons.auto_awesome_rounded,
          title: 'Anime4K 实时轻超分',
          enabledSubtitle: 'GPU 着色 · 低延迟',
          disabledSubtitle: _lowPerformanceMode
              ? '低性能模式 · 手动开启实时着色'
              : '关闭 · 手动开启 GPU 着色',
          activeColor: colors.mint,
          enabled: _anime4kEnabled,
          busy: _switchingAnime4k,
          onChanged: (_) => _toggleAnime4k(),
        ),
        const SizedBox(height: 22),
        const _InspectorSectionLabel(title: '预处理高质量超分', trailing: 'AI'),
        const SizedBox(height: 9),
        _EnhancementSetting(
          icon: Icons.auto_fix_high_rounded,
          title: 'Real-ESRGAN 高质量修复',
          enabledSubtitle: '2x 预处理 · 画质高 · 速度慢',
          disabledSubtitle: '适合老片、低码率视频',
          activeColor: colors.amber,
          enabled: _aiSuperResolutionEnabled,
          busy: _switchingAiSuperResolution,
          onChanged: (_) => _toggleAiSuperResolution(),
        ),
        const SizedBox(height: 22),
        const _InspectorSectionLabel(title: '实验功能', trailing: 'LAB'),
        const SizedBox(height: 9),
        _EnhancementSetting(
          icon: Icons.science_outlined,
          title: '实验性插帧',
          enabledSubtitle: '临时文件 · AMF 优先 · 非 AI',
          disabledSubtitle: '关闭 · 不修改原视频',
          activeColor: colors.amber,
          enabled: _experimentalInterpolationEnabled,
          busy: _switchingExperimentalInterpolation,
          onChanged: (_) => _toggleExperimentalInterpolation(),
        ),
        if (_experimentalInterpolationEnabled) ...[
          const SizedBox(height: 8),
          _InterpolationTargetSelector(
            value: _interpolationTargetFps,
            busy: _switchingExperimentalInterpolation,
            onOpened: _holdControlsVisible,
            onChanged: _setInterpolationTarget,
          ),
        ],
      ],
    );
  }
}

class _EmptyStage extends StatelessWidget {
  const _EmptyStage({required this.colors, required this.cinematic});

  final LumaColors colors;
  final bool cinematic;

  @override
  Widget build(BuildContext context) {
    if (cinematic) {
      return const ColoredBox(color: Colors.black);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF0E1411), Color(0xFF080B0A)]
              : const [Color(0xFFFBFCFB), Color(0xFFE6ECE8)],
        ),
      ),
    );
  }
}

class _NativeStageHeader extends StatelessWidget {
  const _NativeStageHeader();

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? const [Color(0xCC141A17), Color(0xB30E1310)]
              : const [Color(0xFFFFFFFF), Color(0xFFF7F9F7)],
        ),
        border: Border(
          bottom: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.055)
                : colors.borderSoft,
          ),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: colors.mint,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: colors.mint.withValues(alpha: 0.5),
                  blurRadius: 8,
                ),
              ],
            ),
          ),
          const SizedBox(width: 9),
          Text(
            '播放舞台',
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'CANVAS',
            style: TextStyle(
              color: colors.textMuted,
              fontFamily: 'Manrope',
              fontSize: 7,
              fontWeight: FontWeight.w700,
              letterSpacing: 0,
            ),
          ),
          const Spacer(),
          _StatusPill(
            icon: Icons.radio_button_checked_rounded,
            label: 'READY',
            color: colors.mint,
          ),
          const SizedBox(width: 10),
          Text(
            'AUTO / 16:9',
            style: TextStyle(
              color: colors.textMuted,
              fontFamily: 'Manrope',
              fontSize: 8,
              fontWeight: FontWeight.w700,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyStageActions extends StatelessWidget {
  const _EmptyStageActions({
    required this.onOpenLocal,
    required this.onOpenNetwork,
    required this.cinematic,
  });

  final VoidCallback onOpenLocal;
  final VoidCallback onOpenNetwork;
  final bool cinematic;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final titleColor = cinematic ? Colors.white : colors.textPrimary;
    final subtitleColor = cinematic
        ? const Color(0xFFC8D0D8)
        : colors.textSecondary;
    final surface = cinematic ? const Color(0xFF121817) : colors.panelRaised;
    final frameBorder = cinematic
        ? Colors.white.withValues(alpha: 0.13)
        : colors.border;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, cinematic ? 76 : 24, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 156,
              height: 142,
              child: Stack(
                children: [
                  Positioned(
                    left: 24,
                    right: 0,
                    top: 8,
                    bottom: 22,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: colors.mint.withValues(alpha: 0.28),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 2,
                    top: 24,
                    child: Container(
                      width: 116,
                      height: 116,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: cinematic
                              ? const [Color(0xFF17241F), Color(0xFF090D0B)]
                              : [colors.mint.withValues(alpha: 0.16), surface],
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: colors.mint.withValues(alpha: 0.3),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: cinematic ? 0.36 : 0.09,
                            ),
                            blurRadius: 28,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      child: Stack(
                        children: [
                          Center(child: const LumaMark(size: 58)),
                          Positioned(
                            left: 14,
                            bottom: 12,
                            child: Text(
                              'LUNA / 01',
                              style: TextStyle(
                                fontFamily: 'Manrope',
                                color: colors.textMuted,
                                fontSize: 7,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: cinematic ? Colors.black : colors.panel,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: frameBorder),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: cinematic ? 0.3 : 0.07,
                            ),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: colors.amber,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'READY',
                            style: TextStyle(
                              color: titleColor,
                              fontFamily: 'Manrope',
                              fontSize: 8,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 19),
            Text(
              '打开媒体',
              style: TextStyle(
                color: titleColor,
                fontSize: 30,
                height: 1.06,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '选择一部本地影片，或接入一条网络流',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: subtitleColor,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onOpenLocal,
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('选择本地视频'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(168, 46),
                    backgroundColor: colors.mint,
                    foregroundColor: colors.ink,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onOpenNetwork,
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('播放网络视频 / URL'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(180, 46),
                    foregroundColor: titleColor,
                    backgroundColor: cinematic
                        ? Colors.white.withValues(alpha: 0.045)
                        : colors.panel,
                    side: BorderSide(
                      color: cinematic
                          ? Colors.white.withValues(alpha: 0.22)
                          : colors.border,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FpsBadge extends StatelessWidget {
  const _FpsBadge({required this.fps});

  final ValueNotifier<double?> fps;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return ValueListenableBuilder<double?>(
      valueListenable: fps,
      builder: (context, value, child) {
        final label = value == null
            ? 'FPS --'
            : 'FPS ${value.toStringAsFixed(1)}';
        return Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: colors.controlBackground.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: colors.controlBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: colors.mint,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: colors.controlTextPrimary,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PlaybackStatsPanel extends StatelessWidget {
  const _PlaybackStatsPanel({required this.stats, required this.onClose});

  final ValueNotifier<_PlaybackStats?> stats;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return GestureDetector(
      onTap: () {},
      child: Container(
        decoration: BoxDecoration(
          color: colors.controlBackground.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(_cardRadius),
          border: Border.all(color: colors.controlBorder),
          boxShadow: const [
            BoxShadow(color: Color(0x44000000), blurRadius: 16),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
        child: ValueListenableBuilder<_PlaybackStats?>(
          valueListenable: stats,
          builder: (context, value, child) {
            final cacheText = value?.cachedBytes == null
                ? '--'
                : _formatByteValue(value!.cachedBytes!);
            final cacheDuration = value?.cachedDuration == null
                ? '--'
                : formatDuration(value!.cachedDuration!);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.analytics_outlined,
                      size: 16,
                      color: colors.mint,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      '网络播放统计',
                      style: TextStyle(
                        color: colors.controlTextPrimary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: onClose,
                      tooltip: '关闭统计',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 16),
                      color: colors.controlTextSecondary,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _StatsRow(
                  label: '网络速度',
                  value: value?.networkBytesPerSecond == null
                      ? '--'
                      : '${_formatByteValue(value!.networkBytesPerSecond!)}/s',
                ),
                _StatsRow(label: '已缓存', value: '$cacheText · $cacheDuration'),
                _StatsRow(
                  label: '缓冲状态',
                  value: value?.bufferingPercentage == null
                      ? '--'
                      : '${value!.bufferingPercentage!.toStringAsFixed(0)}%',
                ),
                _StatsRow(label: '画面', value: value?.resolution ?? '--'),
                _StatsRow(
                  label: '帧率',
                  value: value?.fps == null
                      ? '--'
                      : '${value!.fps!.toStringAsFixed(1)} FPS',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 62,
            child: Text(
              label,
              style: TextStyle(color: colors.controlTextSecondary, fontSize: 9),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.controlTextPrimary,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DownloadTaskCard extends StatelessWidget {
  const _DownloadTaskCard({
    required this.title,
    required this.status,
    required this.progress,
    required this.onCancel,
  });

  final String title;
  final String status;
  final double? progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return GestureDetector(
      onTap: () {},
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 11),
        decoration: BoxDecoration(
          color: colors.controlBackground.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(_cardRadius),
          border: Border.all(color: colors.controlBorder),
          boxShadow: const [
            BoxShadow(color: Color(0x44000000), blurRadius: 16),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.downloading_rounded, size: 16, color: colors.mint),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.controlTextPrimary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: onCancel,
                  tooltip: '取消下载',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 16),
                  color: colors.controlTextSecondary,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              status.isEmpty ? '下载中...' : status,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.controlTextSecondary, fontSize: 9),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              borderRadius: BorderRadius.circular(2),
              backgroundColor: colors.controlBorder,
              color: colors.mint,
            ),
          ],
        ),
      ),
    );
  }
}

class _GlassPlaybackHeader extends StatelessWidget {
  const _GlassPlaybackHeader({
    required this.window,
    required this.title,
    required this.playing,
    required this.onOpenControls,
    required this.onExitGlassPlayback,
    required this.onMinimize,
    required this.onToggleMaximize,
    required this.onClose,
  });

  final Window? window;
  final String title;
  final bool playing;
  final VoidCallback onOpenControls;
  final VoidCallback onExitGlassPlayback;
  final VoidCallback onMinimize;
  final VoidCallback onToggleMaximize;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final glassColors = colors.copyWith(
      panelRaised: const Color(0x66151B20),
      border: const Color(0x24FFFFFF),
      borderSoft: const Color(0x14FFFFFF),
      textPrimary: const Color(0xFFF7FAFC),
      textSecondary: const Color(0xFFD3D9DF),
      textMuted: const Color(0xFF9AA4AE),
    );
    return Theme(
      data: Theme.of(context).copyWith(extensions: [glassColors]),
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xB30D1115), Color(0x8A080B0E)],
              ),
              border: Border(
                bottom: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 54,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 10, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: DragToMoveArea(
                            window: window,
                            child: Row(
                              children: [
                                const LumaMark(size: 24),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFF7FAFC),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: playing
                                        ? const Color(0xFF64E0BE)
                                        : const Color(0xFF9AA4AE),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Tooltip(
                          message: '播放与增强',
                          child: SizedBox(
                            width: 34,
                            height: 34,
                            child: IconButton(
                              onPressed: onOpenControls,
                              padding: EdgeInsets.zero,
                              style: IconButton.styleFrom(
                                backgroundColor: glassColors.panelRaised
                                    .withValues(alpha: 0.72),
                                foregroundColor: glassColors.textSecondary,
                                side: BorderSide(color: glassColors.borderSoft),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              icon: const Icon(Icons.tune_rounded, size: 18),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        _GlassModeActionButton(
                          active: true,
                          enabled: true,
                          onPressed: onExitGlassPlayback,
                        ),
                        const SizedBox(width: 4),
                        _WindowControls(
                          maximized: window?.isMaximized ?? false,
                          onMinimize: onMinimize,
                          onToggleMaximize: onToggleMaximize,
                          onClose: onClose,
                        ),
                      ],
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

class _WindowControls extends StatelessWidget {
  const _WindowControls({
    required this.maximized,
    required this.onMinimize,
    required this.onToggleMaximize,
    required this.onClose,
  });

  final bool maximized;
  final VoidCallback onMinimize;
  final VoidCallback onToggleMaximize;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: colors.panelRaised.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(_controlRadius),
        border: Border.all(color: colors.borderSoft),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _WindowControlButton(
            icon: Icons.remove_rounded,
            tooltip: '最小化',
            onPressed: onMinimize,
          ),
          MaximizeButtonArea(
            child: _WindowControlButton(
              icon: maximized
                  ? Icons.filter_none_rounded
                  : Icons.crop_square_rounded,
              tooltip: maximized ? '还原' : '最大化',
              iconSize: 13,
              onPressed: onToggleMaximize,
            ),
          ),
          _WindowControlButton(
            icon: Icons.close_rounded,
            tooltip: '关闭',
            closeButton: true,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _WindowControlButton extends StatelessWidget {
  const _WindowControlButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconSize = 15,
    this.closeButton = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double iconSize;
  final bool closeButton;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: 31,
        height: 26,
        child: IconButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 31, height: 26),
          style: IconButton.styleFrom(
            foregroundColor: colors.textSecondary,
            hoverColor: closeButton
                ? colors.danger.withValues(alpha: 0.18)
                : colors.mint.withValues(alpha: 0.12),
            highlightColor: closeButton
                ? colors.danger.withValues(alpha: 0.24)
                : colors.mint.withValues(alpha: 0.16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          icon: Icon(icon, size: iconSize),
        ),
      ),
    );
  }
}

class _ThemeToggleButton extends StatelessWidget {
  const _ThemeToggleButton({
    required this.lightTheme,
    required this.onPressed,
    this.grouped = false,
  });

  final bool lightTheme;
  final VoidCallback onPressed;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Tooltip(
      message: lightTheme ? '切换到深色皮肤' : '切换到浅色皮肤',
      child: SizedBox(
        width: grouped ? 38 : 42,
        height: grouped ? 38 : 42,
        child: IconButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: grouped ? Colors.transparent : colors.panelRaised,
            foregroundColor: colors.textPrimary,
            hoverColor: colors.mint.withValues(alpha: 0.08),
            side: grouped ? BorderSide.none : BorderSide(color: colors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(grouped ? 7 : 8),
            ),
          ),
          icon: Icon(
            lightTheme ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
            size: 19,
          ),
        ),
      ),
    );
  }
}

class _GlassModeActionButton extends StatelessWidget {
  const _GlassModeActionButton({
    required this.active,
    required this.enabled,
    required this.onPressed,
    this.grouped = false,
  });

  final bool active;
  final bool enabled;
  final VoidCallback onPressed;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Tooltip(
      message: active ? '退出玻璃播放' : '无边框玻璃播放',
      child: SizedBox(
        width: grouped ? 38 : 42,
        height: grouped ? 38 : 42,
        child: IconButton(
          onPressed: enabled ? onPressed : null,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: active
                ? colors.mint.withValues(alpha: 0.18)
                : grouped
                ? Colors.transparent
                : colors.panelRaised,
            foregroundColor: active ? colors.mint : colors.textPrimary,
            disabledBackgroundColor: grouped
                ? Colors.transparent
                : colors.panelRaised,
            disabledForegroundColor: colors.textMuted,
            hoverColor: colors.mint.withValues(alpha: 0.08),
            side: grouped
                ? active
                      ? BorderSide(color: colors.mint.withValues(alpha: 0.34))
                      : BorderSide.none
                : BorderSide(
                    color: active
                        ? colors.mint.withValues(alpha: 0.5)
                        : colors.border,
                  ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(grouped ? 7 : 8),
            ),
          ),
          icon: Icon(
            active ? Icons.blur_off_rounded : Icons.blur_on_rounded,
            size: 19,
          ),
        ),
      ),
    );
  }
}

class _UpdateActionButton extends StatelessWidget {
  const _UpdateActionButton({
    required this.busy,
    required this.progress,
    required this.onPressed,
    this.grouped = false,
  });

  final bool busy;
  final double? progress;
  final VoidCallback onPressed;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Tooltip(
      message: busy ? '正在检查或安装更新' : '检查更新',
      child: SizedBox(
        width: grouped ? 38 : 42,
        height: grouped ? 38 : 42,
        child: IconButton(
          onPressed: busy ? null : onPressed,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: grouped ? Colors.transparent : colors.panelRaised,
            foregroundColor: colors.textPrimary,
            disabledBackgroundColor: grouped
                ? Colors.transparent
                : colors.panelRaised,
            disabledForegroundColor: colors.textMuted,
            hoverColor: colors.mint.withValues(alpha: 0.08),
            side: grouped ? BorderSide.none : BorderSide(color: colors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(grouped ? 7 : 8),
            ),
          ),
          icon: busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 2,
                    color: colors.mint,
                  ),
                )
              : const Icon(Icons.system_update_rounded, size: 19),
        ),
      ),
    );
  }
}

class _DownloadActionButton extends StatelessWidget {
  const _DownloadActionButton({
    required this.downloading,
    required this.progress,
    required this.status,
    required this.onPressed,
    this.grouped = false,
  });

  final bool downloading;
  final double? progress;
  final String status;
  final VoidCallback onPressed;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final progressText = progress == null
        ? status
        : '${(progress! * 100).clamp(0, 100).toStringAsFixed(0)}% $status';
    return Tooltip(
      message: downloading ? progressText : '下载网络视频',
      child: SizedBox(
        width: grouped ? 38 : 42,
        height: grouped ? 38 : 42,
        child: IconButton(
          onPressed: downloading ? null : onPressed,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: grouped ? Colors.transparent : colors.panelRaised,
            foregroundColor: colors.textPrimary,
            disabledBackgroundColor: grouped
                ? Colors.transparent
                : colors.panelRaised,
            disabledForegroundColor: colors.textMuted,
            hoverColor: colors.mint.withValues(alpha: 0.08),
            side: grouped ? BorderSide.none : BorderSide(color: colors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(grouped ? 7 : 8),
            ),
          ),
          icon: downloading
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 2,
                    color: colors.mint,
                  ),
                )
              : const Icon(Icons.download_rounded, size: 19),
        ),
      ),
    );
  }
}

class _ContextMenuItem extends StatelessWidget {
  const _ContextMenuItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Icon(icon, size: 17, color: colors.textSecondary),
          const SizedBox(width: 10),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerControls extends StatefulWidget {
  const _PlayerControls({
    required this.position,
    required this.duration,
    required this.playing,
    required this.volume,
    required this.rate,
    required this.dynamicRange,
    required this.seekPreview,
    required this.interpolationEnabled,
    required this.switchingInterpolation,
    required this.subtitlesEnabled,
    required this.fullscreen,
    required this.glassPlayback,
    required this.lowPerformanceMode,
    required this.onTogglePlayback,
    required this.onSeekStart,
    required this.onSeekEnd,
    required this.onSeekBy,
    required this.onVolumeChanged,
    required this.onToggleMute,
    required this.onRateChanged,
    required this.onSeekPreview,
    required this.onSeekPreviewExit,
    required this.onToggleInterpolation,
    required this.onToggleSubtitles,
    required this.onToggleFullscreen,
  });

  final ValueNotifier<Duration> position;
  final ValueNotifier<Duration> duration;
  final bool playing;
  final ValueNotifier<double> volume;
  final double rate;
  final ValueNotifier<DynamicRangeInfo?> dynamicRange;
  final ValueNotifier<_SeekPreviewState?> seekPreview;
  final bool interpolationEnabled;
  final bool switchingInterpolation;
  final bool subtitlesEnabled;
  final bool fullscreen;
  final bool glassPlayback;
  final bool lowPerformanceMode;
  final VoidCallback onTogglePlayback;
  final VoidCallback onSeekStart;
  final ValueChanged<Duration> onSeekEnd;
  final ValueChanged<Duration> onSeekBy;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onRateChanged;
  final ValueChanged<Duration> onSeekPreview;
  final VoidCallback onSeekPreviewExit;
  final VoidCallback onToggleInterpolation;
  final VoidCallback onToggleSubtitles;
  final VoidCallback onToggleFullscreen;

  @override
  State<_PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<_PlayerControls> {
  final _dragValue = ValueNotifier<double?>(null);
  bool _timelineDragging = false;
  final GlobalKey _timelineKey = GlobalKey();

  void _showSeekPreviewOverlay(BuildContext context) {
    // Native video output is always above Flutter, so seek previews are
    // rendered in the docked footer instead of a root overlay.
  }

  void _dismissSeekPreview() {
    widget.onSeekPreviewExit();
  }

  @override
  void dispose() {
    _dragValue.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 680;
        final veryCompact = constraints.maxWidth < 420;
        final isDark =
            widget.glassPlayback ||
            Theme.of(context).brightness == Brightness.dark;
        final controlGradient = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: widget.glassPlayback
              ? const [Color(0xD9202832), Color(0xF20A0E12)]
              : isDark
              ? const [Color(0xF2141A17), Color(0xF50A0E0C)]
              : const [Color(0xFCFFFFFF), Color(0xF8F5F7F5)],
          stops: const [0, 1],
        );
        final glassRadius = widget.glassPlayback ? 16.0 : 12.0;
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(glassRadius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: widget.glassPlayback
                      ? 0.33
                      : isDark
                      ? 0.32
                      : 0.09,
                ),
                blurRadius: widget.glassPlayback ? 18 : 22,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(glassRadius),
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: widget.lowPerformanceMode ? 0 : 18,
                sigmaY: widget.lowPerformanceMode ? 0 : 18,
              ),
              child: Container(
                padding: EdgeInsets.fromLTRB(
                  compact ? 10 : 15,
                  8,
                  compact ? 10 : 15,
                  10,
                ),
                decoration: BoxDecoration(
                  gradient: controlGradient,
                  border: widget.glassPlayback
                      ? Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: 0.2),
                          ),
                          left: BorderSide(
                            color: Colors.white.withValues(alpha: 0.08),
                          ),
                          right: BorderSide(
                            color: Colors.white.withValues(alpha: 0.06),
                          ),
                          bottom: BorderSide(
                            color: Colors.black.withValues(alpha: 0.5),
                          ),
                        )
                      : Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.075)
                              : colors.controlBorder,
                        ),
                  borderRadius: BorderRadius.circular(glassRadius),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildTimeline(),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        _RoundControl(
                          icon: widget.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          tooltip: widget.playing ? '暂停' : '播放',
                          size: 38,
                          prominent: true,
                          onPressed: widget.onTogglePlayback,
                        ),
                        if (!veryCompact) ...[
                          const SizedBox(width: 4),
                          _RoundControl(
                            icon: Icons.replay_10_rounded,
                            tooltip: '后退 10 秒',
                            onPressed: () =>
                                widget.onSeekBy(const Duration(seconds: -10)),
                          ),
                          _RoundControl(
                            icon: Icons.forward_10_rounded,
                            tooltip: '前进 10 秒',
                            onPressed: () =>
                                widget.onSeekBy(const Duration(seconds: 10)),
                          ),
                        ],
                        const Spacer(),
                        if (!veryCompact) ...[
                          _EnhancementButton(
                            label: 'MEMC',
                            icon: Icons.movie_filter_outlined,
                            enabled: widget.interpolationEnabled,
                            busy: widget.switchingInterpolation,
                            compact: compact,
                            activeColor: colors.mint,
                            onPressed: widget.onToggleInterpolation,
                          ),
                          const SizedBox(width: 5),
                          PopupMenuButton<double>(
                            tooltip: '播放速度',
                            initialValue: widget.rate,
                            onSelected: widget.onRateChanged,
                            color: colors.panelRaised,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: BorderSide(color: colors.border),
                            ),
                            itemBuilder: (context) => const [
                              PopupMenuItem(value: 0.5, child: Text('0.5×')),
                              PopupMenuItem(value: 0.75, child: Text('0.75×')),
                              PopupMenuItem(value: 1, child: Text('1.0×')),
                              PopupMenuItem(value: 1.25, child: Text('1.25×')),
                              PopupMenuItem(value: 1.5, child: Text('1.5×')),
                              PopupMenuItem(value: 2, child: Text('2.0×')),
                            ],
                            child: Container(
                              height: 30,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: colors.border),
                              ),
                              child: Text(
                                _rateLabel(widget.rate),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: colors.controlTextSecondary,
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (!compact) ...[
                          const SizedBox(width: 7),
                          ValueListenableBuilder<double>(
                            valueListenable: widget.volume,
                            builder: (context, volume, child) {
                              return Row(
                                children: [
                                  _RoundControl(
                                    icon: volume <= 0
                                        ? Icons.volume_off_rounded
                                        : volume < 50
                                        ? Icons.volume_down_rounded
                                        : Icons.volume_up_rounded,
                                    tooltip: volume <= 0 ? '取消静音' : '静音',
                                    onPressed: widget.onToggleMute,
                                  ),
                                  SizedBox(
                                    width: 82,
                                    child: Slider(
                                      value: volume.clamp(0, 100).toDouble(),
                                      max: 100,
                                      onChanged: widget.onVolumeChanged,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ] else
                          _RoundControl(
                            icon: Icons.volume_up_rounded,
                            tooltip: '静音',
                            onPressed: widget.onToggleMute,
                          ),
                        const SizedBox(width: 5),
                        _RoundControl(
                          icon: widget.subtitlesEnabled
                              ? Icons.subtitles_rounded
                              : Icons.closed_caption_off_rounded,
                          tooltip: widget.subtitlesEnabled ? '关闭字幕' : '开启字幕',
                          active: widget.subtitlesEnabled,
                          activeColor: colors.mint,
                          onPressed: widget.onToggleSubtitles,
                        ),
                        const SizedBox(width: 5),
                        _RoundControl(
                          icon: widget.fullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          tooltip: widget.fullscreen ? '退出全屏' : '全屏',
                          onPressed: widget.onToggleFullscreen,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTimeline() {
    return ValueListenableBuilder<Duration>(
      valueListenable: widget.duration,
      builder: (context, duration, child) {
        return ValueListenableBuilder<Duration>(
          valueListenable: widget.position,
          builder: (context, position, child) {
            return ValueListenableBuilder<double?>(
              valueListenable: _dragValue,
              builder: (context, dragValue, child) {
                final colors = context.luma;
                final totalMillis = duration.inMilliseconds.toDouble();
                final currentMillis = position.inMilliseconds
                    .clamp(0, duration.inMilliseconds)
                    .toDouble();
                final timelineMillis = (dragValue ?? currentMillis)
                    .clamp(0, totalMillis <= 0 ? 1 : totalMillis)
                    .toDouble();
                final timelinePosition = Duration(
                  milliseconds: timelineMillis.round(),
                );
                final sliderValue = dragValue ?? currentMillis;
                final live = duration <= Duration.zero;
                return Row(
                  children: [
                    SizedBox(
                      width: 48,
                      child: Text(
                        formatDuration(timelinePosition),
                        style: TextStyle(
                          color: colors.controlTextSecondary,
                          fontSize: 10,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          return MouseRegion(
                            key: _timelineKey,
                            onHover: live
                                ? null
                                : (event) {
                                    if (_timelineDragging) {
                                      return;
                                    }
                                    final next =
                                        (event.localPosition.dx /
                                                constraints.maxWidth)
                                            .clamp(0.0, 1.0)
                                            .toDouble();
                                    _showSeekPreviewOverlay(context);
                                    widget.onSeekPreview(
                                      Duration(
                                        milliseconds:
                                            (duration.inMilliseconds * next)
                                                .round(),
                                      ),
                                    );
                                  },
                            onExit: (_) {
                              _dismissSeekPreview();
                            },
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.center,
                              children: [
                                Slider(
                                  value: totalMillis <= 0 ? 0 : sliderValue,
                                  max: totalMillis <= 0 ? 1 : totalMillis,
                                  onChangeStart: live
                                      ? null
                                      : (value) {
                                          _dragValue.value = value;
                                          _timelineDragging = true;
                                          _dismissSeekPreview();
                                          widget.onSeekStart();
                                        },
                                  onChanged: live
                                      ? null
                                      : (value) {
                                          _dragValue.value = value;
                                        },
                                  onChangeEnd: live
                                      ? null
                                      : (value) {
                                          _dragValue.value = null;
                                          _timelineDragging = false;
                                          _dismissSeekPreview();
                                          widget.onSeekEnd(
                                            Duration(
                                              milliseconds: value.round(),
                                            ),
                                          );
                                        },
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    SizedBox(
                      width: 56,
                      child: Text(
                        live ? '--:--' : formatDuration(duration),
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: colors.controlTextSecondary,
                          fontSize: 10,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    _DynamicRangeBadge(dynamicRange: widget.dynamicRange),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  String _rateLabel(double rate) {
    if (rate == rate.roundToDouble()) {
      return '${rate.toStringAsFixed(1)}×';
    }
    return '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')}×';
  }
}

class _DynamicRangeBadge extends StatelessWidget {
  const _DynamicRangeBadge({required this.dynamicRange});

  final ValueNotifier<DynamicRangeInfo?> dynamicRange;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DynamicRangeInfo?>(
      valueListenable: dynamicRange,
      builder: (context, info, child) {
        if (info == null) {
          return const SizedBox.shrink();
        }
        final colors = context.luma;
        final color = info.isDolbyVision ? colors.mint : colors.amber;
        final label = info.isDolbyVision
            ? info.dolbyVisionProfile == null
                  ? '杜比视界'
                  : '杜比视界 P${info.dolbyVisionProfile}'
            : info.badgeLabel;
        return Tooltip(
          message: info.detailLabel,
          child: Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Container(
              height: 20,
              constraints: const BoxConstraints(maxWidth: 108),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: color.withValues(alpha: 0.42)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    info.isDolbyVision
                        ? Icons.high_quality_rounded
                        : Icons.hdr_on_rounded,
                    size: 12,
                    color: color,
                  ),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: color,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SeekPreviewCard extends StatelessWidget {
  const _SeekPreviewCard({required this.preview});

  final ValueNotifier<_SeekPreviewState?> preview;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return ValueListenableBuilder<_SeekPreviewState?>(
      valueListenable: preview,
      builder: (context, state, child) {
        if (state == null) {
          return const SizedBox.shrink();
        }
        return IgnorePointer(
          child: Container(
            decoration: BoxDecoration(
              color: colors.panelRaised,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: colors.border),
              boxShadow: const [
                BoxShadow(color: Color(0x55000000), blurRadius: 14),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: state.image == null
                      ? ColoredBox(
                          color: colors.panelSoft,
                          child: Center(
                            child: state.loading
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: colors.mint,
                                    ),
                                  )
                                : Icon(
                                    Icons.image_not_supported_outlined,
                                    size: 20,
                                    color: colors.textMuted,
                                  ),
                          ),
                        )
                      : Image.memory(
                          state.image!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  child: Text(
                    formatDuration(state.position),
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RoundControl extends StatelessWidget {
  const _RoundControl({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 34,
    this.prominent = false,
    this.active = false,
    this.activeColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double size;
  final bool prominent;
  final bool active;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final highlight = activeColor ?? colors.mint;
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: size,
        height: size,
        child: IconButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: prominent
                ? colors.mint
                : active
                ? highlight.withValues(alpha: 0.16)
                : Colors.transparent,
            foregroundColor: prominent
                ? colors.ink
                : active
                ? highlight
                : colors.controlTextPrimary,
            hoverColor: prominent
                ? colors.mint.withValues(alpha: 0.9)
                : colors.controlTextPrimary.withValues(alpha: 0.06),
            highlightColor: prominent
                ? colors.mint
                : colors.controlTextPrimary.withValues(alpha: 0.1),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(prominent ? 999 : 8),
            ),
          ),
          icon: Icon(icon, size: prominent ? 25 : 20),
        ),
      ),
    );
  }
}

class _EnhancementButton extends StatelessWidget {
  const _EnhancementButton({
    required this.label,
    required this.icon,
    required this.enabled,
    required this.busy,
    required this.compact,
    required this.activeColor,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool enabled;
  final bool busy;
  final bool compact;
  final Color activeColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Tooltip(
      message: enabled ? '关闭$label' : '开启$label',
      child: InkWell(
        onTap: busy ? null : onPressed,
        borderRadius: BorderRadius.circular(6),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 30,
          padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 9),
          decoration: BoxDecoration(
            color: enabled
                ? activeColor.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: enabled ? activeColor : colors.controlBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    color: activeColor,
                  ),
                )
              else
                Icon(
                  icon,
                  size: 14,
                  color: enabled ? activeColor : colors.controlTextSecondary,
                ),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: enabled ? activeColor : colors.controlTextSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NowPlayingSummary extends StatelessWidget {
  const _NowPlayingSummary({required this.media, required this.duration});

  final MediaEntry? media;
  final ValueNotifier<Duration> duration;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final current = media;
    final extension = current?.source.split('.').last.toUpperCase() ?? '';
    final localSourceLabel =
        current != null && current.source.contains('.') && extension.length <= 5
        ? '$extension 本地文件'
        : '本地文件';
    final sourceLabel = current == null
        ? '本地文件或网络地址'
        : current.isNetwork
        ? sourceHost(current.source)
        : localSourceLabel;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.panelRaised,
            colors.panelSoft.withValues(alpha: 0.82),
          ],
        ),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: current == null
              ? colors.borderSoft
              : colors.mint.withValues(alpha: 0.18),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 72,
            height: 92,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: current == null
                    ? [
                        colors.panelSoft,
                        colors.background.withValues(alpha: 0.9),
                      ]
                    : [
                        colors.mint.withValues(alpha: 0.26),
                        const Color(0xFF0A1C17),
                      ],
              ),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: current == null
                    ? colors.borderSoft
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Stack(
              children: [
                Center(
                  child: current == null
                      ? const LumaMark(size: 32)
                      : Icon(
                          current.isNetwork
                              ? Icons.language_rounded
                              : Icons.movie_outlined,
                          color: colors.mint,
                          size: 30,
                        ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 7,
                  child: Text(
                    current == null
                        ? 'REEL 01'
                        : current.isNetwork
                        ? isHlsSource(current.source)
                              ? 'HLS'
                              : 'STREAM'
                        : extension.length <= 5
                        ? extension
                        : 'LOCAL',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Manrope',
                      color: current == null
                          ? colors.textMuted
                          : Colors.white.withValues(alpha: 0.74),
                      fontSize: 7,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SizedBox(
              height: 92,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    current?.title ?? '等待一段影像',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.3,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _StatusPill(
                        icon: current == null
                            ? Icons.radio_button_checked_rounded
                            : current.isNetwork
                            ? Icons.wifi_rounded
                            : Icons.folder_outlined,
                        label: current == null
                            ? 'READY'
                            : current.isNetwork
                            ? isHlsSource(current.source)
                                  ? 'HLS'
                                  : 'URL'
                            : 'LOCAL',
                        color: current == null
                            ? colors.mint
                            : colors.textSecondary,
                      ),
                      const Spacer(),
                      ValueListenableBuilder<Duration>(
                        valueListenable: duration,
                        builder: (context, value, child) {
                          return Text(
                            value > Duration.zero
                                ? formatDuration(value)
                                : '--:--',
                            style: TextStyle(
                              color: colors.textMuted,
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    sourceLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 9, color: colors.textMuted),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InterpolationTargetSelector extends StatelessWidget {
  const _InterpolationTargetSelector({
    required this.value,
    required this.busy,
    required this.onOpened,
    required this.onChanged,
  });

  final double? value;
  final bool busy;
  final VoidCallback onOpened;
  final ValueChanged<double?> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final label = value == null ? '自动' : '${value!.toInt()} FPS';
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
      decoration: BoxDecoration(
        color: colors.panelSoft,
        borderRadius: BorderRadius.circular(_controlRadius),
        border: Border.all(color: colors.borderSoft),
      ),
      child: Row(
        children: [
          Icon(Icons.speed_rounded, size: 16, color: colors.mint),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '插帧目标',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value == null ? '跟随显示器刷新率' : '目标 $label，受显示器限制',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.textMuted, fontSize: 9),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<double>(
            enabled: !busy,
            initialValue: value ?? 0,
            tooltip: '选择插帧目标帧率',
            onOpened: onOpened,
            onSelected: (selected) {
              onChanged(selected <= 0 ? null : selected);
            },
            color: colors.panelRaised,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: colors.border),
            ),
            itemBuilder: (context) => [
              CheckedPopupMenuItem<double>(
                value: 0,
                checked: value == null,
                child: const Text('自动（显示器刷新率）'),
              ),
              for (final rate in _interpolationFrameRates)
                CheckedPopupMenuItem<double>(
                  value: rate,
                  checked: value == rate,
                  child: Text('${rate.toInt()} FPS'),
                ),
            ],
            child: Container(
              height: 30,
              constraints: const BoxConstraints(minWidth: 76),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: colors.panelRaised,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy)
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: colors.mint,
                      ),
                    )
                  else
                    Text(
                      label,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 14,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InspectorTabs extends StatelessWidget {
  const _InspectorTabs({required this.selected, required this.onChanged});

  final _InspectorTab selected;
  final ValueChanged<_InspectorTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Container(
      height: 42,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.panelSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderSoft),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.24
                  : 0.08,
            ),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _InspectorTabButton(
              icon: Icons.play_circle_outline_rounded,
              label: '播放',
              selected: selected == _InspectorTab.playback,
              onTap: () => onChanged(_InspectorTab.playback),
            ),
          ),
          const SizedBox(width: 3),
          Expanded(
            child: _InspectorTabButton(
              icon: Icons.auto_fix_high_rounded,
              label: '增强',
              selected: selected == _InspectorTab.enhancements,
              onTap: () => onChanged(_InspectorTab.enhancements),
            ),
          ),
        ],
      ),
    );
  }
}

class _InspectorTabButton extends StatelessWidget {
  const _InspectorTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        overlayColor: WidgetStatePropertyAll(
          colors.mint.withValues(alpha: 0.08),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: selected ? colors.panelRaised : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? colors.mint : colors.textMuted,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: selected ? colors.textPrimary : colors.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InspectorSectionLabel extends StatelessWidget {
  const _InspectorSectionLabel({required this.title, required this.trailing});

  final String title;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Row(
      children: [
        Container(
          width: 5,
          height: 5,
          decoration: BoxDecoration(color: colors.mint, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Text(
          title,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
        ),
        const SizedBox(width: 10),
        Expanded(child: Divider(color: colors.borderSoft, height: 1)),
        const SizedBox(width: 9),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: colors.panelSoft,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: colors.borderSoft),
          ),
          child: Text(
            trailing,
            style: TextStyle(
              fontFamily: 'Manrope',
              color: colors.textMuted,
              fontSize: 7,
              fontWeight: FontWeight.w800,
              letterSpacing: 0,
            ),
          ),
        ),
      ],
    );
  }
}

class _EnhancementSetting extends StatelessWidget {
  const _EnhancementSetting({
    required this.icon,
    required this.title,
    required this.enabledSubtitle,
    required this.disabledSubtitle,
    required this.activeColor,
    required this.enabled,
    required this.busy,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String enabledSubtitle;
  final String disabledSubtitle;
  final Color activeColor;
  final bool enabled;
  final bool busy;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: enabled
              ? [
                  activeColor.withValues(alpha: 0.105),
                  colors.panelSoft.withValues(alpha: 0.94),
                ]
              : [colors.panelSoft, colors.panelRaised.withValues(alpha: 0.58)],
        ),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: enabled
              ? activeColor.withValues(alpha: 0.34)
              : colors.borderSoft,
        ),
        boxShadow: enabled
            ? [
                BoxShadow(
                  color: activeColor.withValues(alpha: 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: enabled
                  ? activeColor.withValues(alpha: 0.14)
                  : colors.panelRaised.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: enabled
                    ? activeColor.withValues(alpha: 0.2)
                    : colors.borderSoft,
              ),
            ),
            child: Icon(
              icon,
              color: enabled ? activeColor : colors.textMuted,
              size: 19,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  enabled ? enabledSubtitle : disabledSubtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9,
                    height: 1.35,
                    color: enabled ? activeColor : colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 48,
            height: 40,
            child: Center(
              child: busy
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: activeColor,
                      ),
                    )
                  : Transform.scale(
                      scale: 0.86,
                      child: Switch(value: enabled, onChanged: onChanged),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AiSubtitleSetting extends StatelessWidget {
  const _AiSubtitleSetting({
    required this.enabled,
    required this.busy,
    required this.language,
    required this.onChanged,
    required this.onLanguageChanged,
  });

  final bool enabled;
  final bool busy;
  final String language;
  final ValueChanged<bool> onChanged;
  final ValueChanged<String> onLanguageChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final activeColor = colors.mint;
    final languageLabel =
        AiSubtitleService.supportedLanguages[language] ?? '中文';
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: enabled
              ? [
                  activeColor.withValues(alpha: 0.105),
                  colors.panelSoft.withValues(alpha: 0.94),
                ]
              : [colors.panelSoft.withValues(alpha: 0.8), colors.panelRaised],
        ),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: enabled
              ? activeColor.withValues(alpha: 0.34)
              : colors.borderSoft,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: enabled
                      ? activeColor.withValues(alpha: 0.14)
                      : colors.panelRaised,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: enabled
                        ? activeColor.withValues(alpha: 0.2)
                        : colors.borderSoft,
                  ),
                ),
                child: Icon(
                  enabled
                      ? Icons.closed_caption_rounded
                      : Icons.closed_caption_off_rounded,
                  color: enabled ? activeColor : colors.textMuted,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'AI 实时字幕',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      enabled ? 'Whisper 本地识别 · $languageLabel' : '关闭 · 使用原有字幕',
                      style: TextStyle(
                        fontSize: 9,
                        height: 1.35,
                        color: enabled ? activeColor : colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (busy) ...[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: activeColor,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Transform.scale(
                scale: 0.86,
                child: Switch(value: enabled, onChanged: onChanged),
              ),
            ],
          ),
          if (enabled) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '识别语言',
                  style: TextStyle(color: colors.textMuted, fontSize: 10),
                ),
                const Spacer(),
                PopupMenuButton<String>(
                  initialValue: language,
                  tooltip: '选择语音识别语言',
                  color: colors.panelRaised,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: colors.border),
                  ),
                  onSelected: onLanguageChanged,
                  itemBuilder: (context) => [
                    for (final entry
                        in AiSubtitleService.supportedLanguages.entries)
                      PopupMenuItem<String>(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  child: Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: colors.panelRaised,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          languageLabel,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.expand_more_rounded,
                          size: 14,
                          color: colors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _RecentMediaTile extends StatelessWidget {
  const _RecentMediaTile({
    required this.media,
    required this.active,
    required this.onTap,
  });

  final MediaEntry media;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Container(
      decoration: BoxDecoration(
        color: active
            ? colors.mintSoft.withValues(alpha: 0.86)
            : colors.panelSoft.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active
              ? colors.mint.withValues(alpha: 0.3)
              : colors.borderSoft,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: active
                        ? colors.mint.withValues(alpha: 0.12)
                        : colors.panelSoft,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: active
                          ? colors.mint.withValues(alpha: 0.2)
                          : colors.borderSoft,
                    ),
                  ),
                  child: Icon(
                    media.isNetwork
                        ? Icons.language_rounded
                        : Icons.movie_outlined,
                    color: active ? colors.mint : colors.textMuted,
                    size: 17,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        media.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: active
                              ? colors.textPrimary
                              : colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        media.isNetwork ? sourceHost(media.source) : '本地',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 8.5,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  active ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                  size: 16,
                  color: active ? colors.mint : colors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentEmptyState extends StatelessWidget {
  const _RecentEmptyState();

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.panelSoft,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.borderSoft),
              ),
              child: Icon(
                Icons.video_library_outlined,
                size: 18,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '最近播放会显示在这里',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorOverlay extends StatelessWidget {
  const _ErrorOverlay({
    required this.message,
    required this.onRetry,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return ColoredBox(
      color: colors.overlayBackground.withValues(alpha: 0.96),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  color: colors.danger,
                  size: 34,
                ),
                const SizedBox(height: 14),
                Text(
                  '无法播放此媒体',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: colors.controlTextPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.5,
                    color: colors.controlTextSecondary,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton(
                      onPressed: onDismiss,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.controlTextSecondary,
                        side: BorderSide(color: colors.controlBorder),
                      ),
                      child: const Text('关闭'),
                    ),
                    if (onRetry != null) ...[
                      const SizedBox(width: 10),
                      FilledButton(
                        onPressed: onRetry,
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.mint,
                          foregroundColor: colors.ink,
                        ),
                        child: const Text('重试'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NetworkAddressInput {
  const _NetworkAddressInput({required this.address, this.audioAddress});

  final String address;
  final String? audioAddress;
}

class _NetworkAddressDialog extends StatefulWidget {
  const _NetworkAddressDialog();

  @override
  State<_NetworkAddressDialog> createState() => _NetworkAddressDialogState();
}

class _NetworkAddressDialogState extends State<_NetworkAddressDialog> {
  final _controller = TextEditingController();
  final _audioController = TextEditingController();
  String? _error;
  String? _audioError;

  @override
  void dispose() {
    _controller.dispose();
    _audioController.dispose();
    super.dispose();
  }

  Future<void> _pasteAddress(TextEditingController controller) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) {
      return;
    }
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      return;
    }
    setState(() {
      controller.text = text;
      controller.selection = TextSelection.collapsed(offset: text.length);
      if (identical(controller, _controller)) {
        _error = null;
      } else {
        _audioError = null;
      }
    });
  }

  void _submit() {
    final error = validateNetworkMediaAddress(_controller.text);
    final audio = _audioController.text.trim();
    final audioError = audio.isEmpty
        ? null
        : validateNetworkMediaAddress(audio);
    if (error != null || audioError != null) {
      setState(() {
        _error = error;
        _audioError = audioError;
      });
      return;
    }
    Navigator.of(context).pop(
      _NetworkAddressInput(
        address: _controller.text.trim(),
        audioAddress: audio.isEmpty ? null : audio,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Dialog(
      backgroundColor: colors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_dialogRadius),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.sizeOf(context).height - 48,
        ),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: colors.mintSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.link_rounded,
                      color: colors.mint,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      '播放网络地址',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                    color: colors.textSecondary,
                    tooltip: '关闭',
                  ),
                ],
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _controller,
                autofocus: true,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autofillHints: const [AutofillHints.url],
                onSubmitted: (_) => _submit(),
                onChanged: (_) {
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                decoration: InputDecoration(
                  hintText: 'https://www.bilibili.com/video/BV...',
                  errorText: _error,
                  prefixIcon: Icon(
                    Icons.language_rounded,
                    size: 19,
                    color: colors.textMuted,
                  ),
                  suffixIcon: IconButton(
                    onPressed: () => _pasteAddress(_controller),
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    tooltip: '粘贴',
                    color: colors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _audioController,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autofillHints: const [AutofillHints.url],
                onSubmitted: (_) => _submit(),
                onChanged: (_) {
                  if (_audioError != null) {
                    setState(() => _audioError = null);
                  }
                },
                decoration: InputDecoration(
                  hintText: '音频轨 M4S 地址（可选）',
                  errorText: _audioError,
                  prefixIcon: Icon(
                    Icons.audiotrack_rounded,
                    size: 19,
                    color: colors.textMuted,
                  ),
                  suffixIcon: IconButton(
                    onPressed: () => _pasteAddress(_audioController),
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    tooltip: '粘贴音频轨',
                    color: colors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Row(
                children: [
                  _MiniTag(label: 'M3U8'),
                  SizedBox(width: 7),
                  _MiniTag(label: 'M4S'),
                  SizedBox(width: 7),
                  _MiniTag(label: 'BILIBILI'),
                  SizedBox(width: 7),
                  _MiniTag(label: 'HTTPS'),
                ],
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _submit,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('开始播放'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(120, 42),
                      backgroundColor: colors.mint,
                      foregroundColor: colors.ink,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UpdateAvailableDialog extends StatefulWidget {
  const _UpdateAvailableDialog({
    required this.info,
    required this.updateService,
  });

  final UpdateInfo info;
  final UpdateService updateService;

  @override
  State<_UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<_UpdateAvailableDialog> {
  bool _downloading = false;
  bool _paused = false;
  double? _progress;
  String _status = '';
  String? _error;

  Future<void> _startDownload() async {
    if (_downloading) {
      return;
    }
    setState(() {
      _downloading = true;
      _paused = false;
      _error = null;
      _status = _progress == null ? '正在连接更新服务器...' : '正在继续下载...';
    });
    try {
      final archive = await widget.updateService.downloadUpdate(
        widget.info,
        onProgress: (fraction, status) {
          if (!mounted) {
            return;
          }
          setState(() {
            _progress = fraction;
            _status = status;
          });
        },
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _downloading = false;
        _progress = 1;
        _status = '下载完成，正在启动更新程序...';
      });
      Navigator.of(context).pop(archive);
    } on UpdateDownloadPausedException {
      if (mounted) {
        setState(() {
          _downloading = false;
          _paused = true;
          _status = '下载已暂停，已保留当前进度';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _error = error.toString();
          _status = '更新下载失败';
        });
      }
    }
  }

  void _pauseDownload() {
    if (!_downloading) {
      return;
    }
    setState(() => _status = '正在暂停下载...');
    widget.updateService.pauseDownload();
  }

  void _close() {
    if (_downloading) {
      widget.updateService.pauseDownload();
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    final info = widget.info;
    return PopScope(
      canPop: !_downloading,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _downloading) {
          _pauseDownload();
        }
      },
      child: Dialog(
        backgroundColor: colors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_dialogRadius),
          side: BorderSide(color: colors.border),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.sizeOf(context).height - 48,
          ),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: colors.mintSoft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.system_update_rounded,
                        color: colors.mint,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '发现新版本',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'v$lunaPlayerVersion → v${info.version}',
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _close,
                      icon: const Icon(Icons.close_rounded, size: 19),
                      color: colors.textSecondary,
                      tooltip: _downloading ? '暂停并关闭' : '关闭',
                    ),
                  ],
                ),
                if (info.notes.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.panelSoft,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: colors.borderSoft),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: SingleChildScrollView(
                        child: Text(
                          info.notes,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 11,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                if (_downloading || _paused || _progress != null) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(
                    value: _progress,
                    minHeight: 5,
                    borderRadius: BorderRadius.circular(3),
                    backgroundColor: colors.borderSoft,
                    color: colors.mint,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    _status,
                    style: TextStyle(color: colors.textSecondary, fontSize: 10),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: colors.danger.withValues(alpha: 0.24),
                      ),
                    ),
                    child: Text(
                      '更新失败：$_error\n已下载部分会保留，重试时会继续下载。',
                      style: TextStyle(
                        color: colors.danger,
                        fontSize: 10,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _close,
                      child: Text(_downloading ? '暂停并关闭' : '稍后'),
                    ),
                    const SizedBox(width: 8),
                    if (_downloading)
                      OutlinedButton.icon(
                        onPressed: _pauseDownload,
                        icon: const Icon(Icons.pause_rounded, size: 18),
                        label: const Text('暂停'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: _startDownload,
                        icon: Icon(
                          _paused || _error != null
                              ? Icons.play_arrow_rounded
                              : Icons.download_rounded,
                          size: 18,
                        ),
                        label: Text(
                          _paused
                              ? '继续下载'
                              : _error != null
                              ? '重试下载'
                              : '下载并安装',
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.mint,
                          foregroundColor: colors.ink,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FileAssociationDialog extends StatefulWidget {
  const _FileAssociationDialog({required this.initialSelection});

  final Set<String> initialSelection;

  @override
  State<_FileAssociationDialog> createState() => _FileAssociationDialogState();
}

class _FileAssociationDialogState extends State<_FileAssociationDialog> {
  late final Set<String> _selected = {...widget.initialSelection};

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Dialog(
      backgroundColor: colors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_dialogRadius),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.sizeOf(context).height - 48,
        ),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: colors.mintSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.link_rounded,
                      color: colors.mint,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      '文件关联设置',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 19),
                    color: colors.textSecondary,
                    tooltip: '关闭',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '选择要加入“打开方式”的后缀。Windows 默认打开方式仍由系统设置管理。',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final extension in supportedMediaExtensions)
                        FilterChip(
                          label: Text('.$extension'),
                          selected: _selected.contains(extension),
                          onSelected: (selected) {
                            setState(() {
                              if (selected) {
                                _selected.add(extension);
                              } else {
                                _selected.remove(extension);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(Set<String>.of(_selected)),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.mint,
                      foregroundColor: colors.ink,
                    ),
                    child: const Text('应用关联'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: colors.panelRaised,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.borderSoft),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: colors.textMuted,
          fontSize: 9,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
