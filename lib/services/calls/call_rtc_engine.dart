import 'package:flutter/widgets.dart';

import 'call_models.dart';
import 'call_rtc_engine_stub.dart' if (dart.library.js_interop) 'call_rtc_engine_web.dart';

typedef CallIceCallback = void Function(Map<String, dynamic> candidate);
typedef CallStateCallback = void Function(String state);
typedef CallBooleanCallback = void Function(bool value);

abstract class CallRtcEngine {
  factory CallRtcEngine() => createCallRtcEngine();

  bool get isSupported;
  bool get isMuted;
  bool get isCamEnabled;
  bool get isSpeakerOn;
  bool get hasMultipleCameras;
  bool get isRemoteCamEnabled;
  bool get isFrontCamera;
  bool get isPreviewingLocalVideo;
  bool get hasPublishedVideoTrack;
  bool get isInLiveKitRoom;
  int get remoteParticipantCount;
  double get localVideoBlurSigma;

  CallIceCallback? onLocalIceCandidate;
  CallStateCallback? onConnectionStateChanged;
  CallBooleanCallback? onRemoteCamChanged;
  VoidCallback? onRemoteHangup;
  VoidCallback? onRemoteTrackReady;
  VoidCallback? onLiveKitParticipantsChanged;
  VoidCallback? onForegroundWake;
  void Function(Map<String, dynamic> sdp)? onDcRenegotiateOffer;
  void Function(Map<String, dynamic> sdp)? onDcRenegotiateAnswer;
  void Function(Map<String, dynamic> payload)? onDcMediaMode;

  Future<void> initialize({required List<Map<String, dynamic>> iceServers});
  Future<bool> startLocalVideoPreview();
  Future<bool> acquireMedia({required bool wantVideo, bool isCallee = false});
  Future<Map<String, dynamic>> createOffer();
  Future<Map<String, dynamic>> handleOfferAndCreateAnswer(Map<String, dynamic> sdp);
  Future<void> handleAnswer(Map<String, dynamic> sdp);
  Future<Map<String, dynamic>?> upgradeToVideo();
  Future<void> downgradeToVoice();
  Future<Map<String, dynamic>> handleRenegotiateOffer(Map<String, dynamic> sdp);
  Future<void> handleRenegotiateAnswer(Map<String, dynamic> sdp);
  Future<bool> joinLiveKitRoom({
    required String url,
    required String token,
    required String roomName,
    String? targetPeerUserId,
    bool allowMultiParty = false,
    required bool wantVideo,
    bool autoEnableCamera = false,
  });
  Future<void> leaveLiveKitRoom();
  bool isParticipantVideoEnabled(String userId);
  Widget buildParticipantVideoView(String userId, {Key? key});
  Future<void> showOngoingCallNotification({required String title, required String subtitle, required bool isVideo});
  Future<void> clearOngoingCallNotification();
  Future<void> addIceCandidate(Map<String, dynamic> candidate);
  Future<void> setMicMuted(bool muted);
  Future<bool> setCamEnabled(bool enabled);
  Future<void> flipCamera();
  Future<void> setSpeakerphone(bool enabled);
  void setLocalVideoBlur(double sigmaPx);
  void notifyRemoteCamState(bool enabled);
  void startOutgoingRingtone();
  void startIncomingRingtone();
  void startCallWaitingTone();
  void stopCallWaitingTone();
  void stopTones();
  Future<void> showBackgroundIncomingAlert({
    required String callerName, required CallMediaMode mediaMode,
    required String eventTitle, required String payloadJson, VoidCallback? onNotificationClick,
  });
  Future<void> clearBackgroundIncomingAlert();
  void bindIncomingNotificationTap(void Function(String payloadJson) handler);
  Future<String?> consumePendingNotificationPayload();
  Widget buildLocalVideoView({Key? key});
  Widget buildRemoteVideoView({Key? key});
  Future<void> teardownConnection();
  void dispose();
}
