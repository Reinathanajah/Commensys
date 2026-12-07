import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:web/web.dart' as web;

import 'call_rtc_web_dom.dart';

/// Manages persistent per-participant HTMLVideoElement + HtmlElementView registrations
/// for Main App multi-party Event Group Calls so paging never detaches live streams.
class LiveKitParticipantVideoRegistry {
  static int _seq = 0;

  final Map<String, web.HTMLVideoElement> _videoEls = <String, web.HTMLVideoElement>{};
  final Map<String, String> _viewTypes = <String, String>{};
  final Map<String, bool> _videoActive = <String, bool>{};

  bool isVideoActive(String userId) => _videoActive[userId] == true;

  web.HTMLVideoElement _ensureVideoEl(String userId) {
    final existing = _videoEls[userId];
    if (existing != null) return existing;
    final el = web.document.createElement('video') as web.HTMLVideoElement
      ..autoplay = true
      ..muted = true
      ..playsInline = true
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'cover'
      ..style.pointerEvents = 'none';
    final viewType = 'commensys-lk-peer-${++_seq}';
    ui_web.platformViewRegistry.registerViewFactory(viewType, (_) {
      scheduleVideoPlaybackResume(el);
      return el;
    });
    _videoEls[userId] = el;
    _viewTypes[userId] = viewType;
    return el;
  }

  void attachTrack(String userId, web.MediaStreamTrack? track, {required bool allowVideo}) {
    final show = allowVideo && track != null && track.readyState == 'live';
    _videoActive[userId] = show;
    final el = _videoEls[userId] ?? (show ? _ensureVideoEl(userId) : null);
    if (el == null) return;
    attachStreamToElement(el, show ? (web.MediaStream()..addTrack(track)) : null, forceReplay: show);
  }

  void pruneInactive(Set<String> activeIds) {
    for (final uid in _videoActive.keys.where((k) => !activeIds.contains(k)).toList()) {
      _videoActive[uid] = false;
      final el = _videoEls[uid];
      if (el != null) attachStreamToElement(el, null);
    }
  }

  Widget buildView(String userId, {Key? key}) {
    _ensureVideoEl(userId);
    final viewType = _viewTypes[userId]!;
    return HtmlElementView(key: key ?? ValueKey<String>('lk_vid_$userId'), viewType: viewType);
  }

  void clearAll() {
    for (final el in _videoEls.values) {
      attachStreamToElement(el, null);
    }
    _videoActive.clear();
  }
}

/// Builds a web HtmlElementView video slot and forces stream replay whenever the DOM view re-attaches.
Widget buildWebCallVideoSlot({
  Key? key,
  required String viewType,
  required VoidCallback ensureRegistered,
  required VoidCallback onReplay,
}) {
  ensureRegistered();
  return HtmlElementView(
    key: key,
    viewType: viewType,
    onPlatformViewCreated: (_) => onReplay(),
  );
}

String? updateWebOngoingCallTitle(String? savedTitle, String? activeTitle) {
  if (activeTitle != null && activeTitle.isNotEmpty) {
    final prev = savedTitle ?? web.document.title;
    web.document.title = '$activeTitle | Commensys';
    return prev;
  }
  if (savedTitle != null) web.document.title = savedTitle;
  return null;
}
