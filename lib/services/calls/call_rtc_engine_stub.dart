import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app_error_logger.dart';
import 'call_models.dart';
import 'call_rtc_engine.dart';

CallRtcEngine createCallRtcEngine() => StubCallRtcEngine();

/// Non-web (Android / test VM) engine handling native incoming call notifications & ringtone bridge.
class StubCallRtcEngine implements CallRtcEngine {
  static const MethodChannel _callsChannel = MethodChannel('com.commencys.app/calls');

  bool _muted = false, _camEnabled = false, _speakerOn = true, _remoteCam = false, _isFrontCamera = true, _previewingLocalVideo = false;
  double _localVideoBlurSigma = 0.0;
  void Function(String payloadJson)? _tapHandler;

  StubCallRtcEngine() {
    if (!_isTestBinding) _callsChannel.setMethodCallHandler(_onNativeCall);
  }

  static bool get _isTestBinding =>
      WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');

  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (call.method == 'onCallNotificationTapped' && call.arguments is Map) {
      final map = call.arguments as Map;
      final raw = map['payloadJson']?.toString() ?? '';
      final action = map['action']?.toString() ?? '';
      if (raw.isNotEmpty) {
        final tagged = action.isNotEmpty ? '{"_notif_action":"$action","raw":$raw}' : raw;
        _tapHandler?.call(tagged);
      }
    }
    return null;
  }

  @override
  bool get isSupported => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
  @override
  bool get isMuted => _muted;
  @override
  bool get isCamEnabled => _camEnabled;
  @override
  bool get isSpeakerOn => _speakerOn;
  @override
  bool get hasMultipleCameras => true;
  @override
  bool get isRemoteCamEnabled => _remoteCam;
  @override
  bool get isFrontCamera => _isFrontCamera;
  @override
  bool get isPreviewingLocalVideo => _previewingLocalVideo;
  @override
  bool get hasPublishedVideoTrack => _hasPublishedVideo || _inLiveKit;
  @override
  bool get isInLiveKitRoom => _inLiveKit;
  @override
  int get remoteParticipantCount => _remoteParticipants;
  @override
  double get localVideoBlurSigma => _localVideoBlurSigma;

  bool _inLiveKit = false;
  bool _hasPublishedVideo = false;
  int _remoteParticipants = 1;

  @override
  CallIceCallback? onLocalIceCandidate;
  @override
  CallStateCallback? onConnectionStateChanged;
  @override
  CallBooleanCallback? onRemoteCamChanged;
  @override
  VoidCallback? onRemoteHangup;
  @override
  VoidCallback? onRemoteTrackReady;
  @override
  VoidCallback? onLiveKitParticipantsChanged;
  @override
  VoidCallback? onForegroundWake;
  @override
  void Function(Map<String, dynamic> sdp)? onDcRenegotiateOffer;
  @override
  void Function(Map<String, dynamic> sdp)? onDcRenegotiateAnswer;
  @override
  void Function(Map<String, dynamic> payload)? onDcMediaMode;

  @override
  Future<void> initialize({required List<Map<String, dynamic>> iceServers}) async {}
  @override
  Future<bool> startLocalVideoPreview() async { _previewingLocalVideo = true; _camEnabled = true; _localVideoBlurSigma = 4.0; return true; }
  @override
  Future<bool> acquireMedia({required bool wantVideo, bool isCallee = false}) async { _previewingLocalVideo = false; _camEnabled = wantVideo; _hasPublishedVideo = wantVideo; _localVideoBlurSigma = 0.0; return true; }
  @override
  Future<Map<String, dynamic>> createOffer() async => {'type': 'offer', 'sdp': 'v=0\r\n'};
  @override
  Future<Map<String, dynamic>> handleOfferAndCreateAnswer(Map<String, dynamic> sdp) async => {'type': 'answer', 'sdp': 'v=0\r\n'};
  @override
  Future<void> handleAnswer(Map<String, dynamic> sdp) async => onConnectionStateChanged?.call('connected');
  @override
  Future<Map<String, dynamic>?> upgradeToVideo() async { _camEnabled = true; _hasPublishedVideo = true; return {'type': 'offer', 'sdp': 'v=0\r\nm=video\r\n'}; }
  @override
  Future<void> downgradeToVoice() async { _camEnabled = false; _remoteCam = false; _hasPublishedVideo = false; onRemoteCamChanged?.call(false); }
  @override
  Future<Map<String, dynamic>> handleRenegotiateOffer(Map<String, dynamic> sdp) async => {'type': 'answer', 'sdp': 'v=0\r\nm=video\r\n'};
  @override
  Future<void> handleRenegotiateAnswer(Map<String, dynamic> sdp) async {}
  @override
  Future<bool> joinLiveKitRoom({
    required String url,
    required String token,
    required String roomName,
    String? targetPeerUserId,
    bool allowMultiParty = false,
    required bool wantVideo,
    bool autoEnableCamera = false,
  }) async {
    _inLiveKit = true;
    _remoteParticipants = allowMultiParty ? 2 : 1;
    if (!wantVideo) {
      _camEnabled = false;
      _remoteCam = false;
      onRemoteCamChanged?.call(false);
    } else if (autoEnableCamera) {
      _camEnabled = true;
    }
    onLiveKitParticipantsChanged?.call();
    return true;
  }
  @override
  Future<void> leaveLiveKitRoom() async { _inLiveKit = false; _remoteParticipants = 1; }
  @override
  bool isParticipantVideoEnabled(String userId) => _remoteCam;
  @override
  Widget buildParticipantVideoView(String userId, {Key? key}) => SizedBox.expand(key: key);
  @override
  Future<void> showOngoingCallNotification({required String title, required String subtitle, required bool isVideo}) =>
      _invokeChannel<void>('showOngoingCallNotification', {'title': title, 'subtitle': subtitle, 'isVideo': isVideo});
  @override
  Future<void> clearOngoingCallNotification() => _invokeChannel<void>('cancelOngoingCallNotification');
  @override
  Future<void> addIceCandidate(Map<String, dynamic> candidate) async {}
  @override
  Future<void> setMicMuted(bool muted) async {
    _muted = muted;
    await _invokeChannel<void>('setMicrophoneMute', {'muted': muted});
  }
  @override
  Future<bool> setCamEnabled(bool enabled) async { _camEnabled = enabled; return enabled; }
  @override
  Future<void> flipCamera() async {
    if (!_camEnabled) return;
    _isFrontCamera = !_isFrontCamera;
  }
  @override
  Future<void> setSpeakerphone(bool enabled) async {
    _speakerOn = enabled;
    await _invokeChannel<void>('setSpeakerphone', {'enabled': enabled});
  }
  @override
  void setLocalVideoBlur(double sigmaPx) {
    _localVideoBlurSigma = sigmaPx < 0 ? 0.0 : sigmaPx;
  }
  @override
  void notifyRemoteCamState(bool enabled) { _remoteCam = enabled; onRemoteCamChanged?.call(enabled); }
  @override
  void startOutgoingRingtone() {}
  @override
  void startIncomingRingtone() {}
  @override
  void startCallWaitingTone() {}
  @override
  void stopCallWaitingTone() {}
  @override
  void stopTones() {}

  Future<T?> _invokeChannel<T>(String method, [Map<String, dynamic>? args]) async {
    if (_isTestBinding) return null;
    try {
      return await _callsChannel.invokeMethod<T>(method, args);
    } on MissingPluginException catch (err) {
      ignoreExpectedCleanup('calls.rtc_stub.$method', err);
      return null;
    } on PlatformException catch (err, st) {
      recordHandledError('calls.rtc_stub.$method', err, st);
      return null;
    }
  }

  @override
  Future<void> showBackgroundIncomingAlert({
    required String callerName, required CallMediaMode mediaMode,
    required String eventTitle, required String payloadJson, VoidCallback? onNotificationClick,
  }) => _invokeChannel<void>('showIncomingCallNotification', {
    'callerName': callerName,
    'mediaType': mediaMode == CallMediaMode.video ? 'video' : 'voice',
    'eventTitle': eventTitle,
    'payloadJson': payloadJson,
  });

  @override
  Future<void> clearBackgroundIncomingAlert() => _invokeChannel<void>('cancelIncomingCallNotification');

  @override
  void bindIncomingNotificationTap(void Function(String payloadJson) handler) {
    _tapHandler = handler;
    unawaited(_invokeChannel<void>('requestNotificationPermission'));
  }

  @override
  Future<String?> consumePendingNotificationPayload() => _invokeChannel<String>('consumeLaunchCallPayload');

  @override
  Widget buildLocalVideoView({Key? key}) => SizedBox.expand(key: key);
  @override
  Widget buildRemoteVideoView({Key? key}) => SizedBox.expand(key: key);

  @override
  Future<void> teardownConnection() async {
    _muted = false; _camEnabled = false; _remoteCam = false; _speakerOn = true; _isFrontCamera = true; _previewingLocalVideo = false; _inLiveKit = false; _hasPublishedVideo = false; _remoteParticipants = 1; _localVideoBlurSigma = 0.0;
    await _invokeChannel<void>('resetCallAudioMode');
    await clearBackgroundIncomingAlert();
  }

  @override
  void dispose() {
    _tapHandler = null;
    unawaited(clearBackgroundIncomingAlert());
  }
}
