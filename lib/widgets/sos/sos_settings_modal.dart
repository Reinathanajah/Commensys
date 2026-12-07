import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../screens/auth_screen.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/media/avatar_crop_processor.dart';
import '../../services/media_capture_service.dart';
import '../profile/crop/profile_photo_crop_dialog.dart';
import '../profile/profile_settings_actions.dart';
import '../profile/profile_settings_body.dart';
import '../profile/sections/delete_account_blur_overlay.dart';
import '../profile/sections/profile_settings_runner.dart';

typedef AvatarCropHandler = Future<String?> Function(BuildContext context, Uint8List imageBytes, String mimeType);

/// Unified Edit Profile, Settings & Report Account facade with secure photo crop flow.
class SosSettingsModal extends StatefulWidget {
  final bool? isNotificationOn, isSoundOn;
  final ValueChanged<bool>? onNotificationToggled, onSoundToggled;
  final VoidCallback onBack;
  final AuthSessionService? authSession;
  final ApiClient? api;
  final MediaCaptureService? mediaService;
  final AvatarCropHandler? cropAvatar;
  final VoidCallback? onSignOut, onProfileSaved;

  const SosSettingsModal({
    super.key, this.isNotificationOn, this.isSoundOn,
    this.onNotificationToggled, this.onSoundToggled, required this.onBack,
    this.authSession, this.api, this.mediaService, this.cropAvatar, this.onSignOut, this.onProfileSaved,
  });

  @override
  State<SosSettingsModal> createState() => _SosSettingsModalState();
}

class _SosSettingsModalState extends State<SosSettingsModal> {
  final _c = ProfileSettingsControllers();
  bool _isSaving = false, _hasLocalEdits = false, _avatarDirty = false;
  String? _avatarData, _profileError;

  @override
  void initState() {
    super.initState();
    _syncSession(force: true);
    widget.authSession?.sessionListenable.addListener(_onSessionChanged);
  }

  @override
  void didUpdateWidget(covariant SosSettingsModal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authSession == widget.authSession) return;
    oldWidget.authSession?.sessionListenable.removeListener(_onSessionChanged);
    widget.authSession?.sessionListenable.addListener(_onSessionChanged);
    _syncSession(force: true);
  }

  void _onSessionChanged() { if (mounted) setState(() => _syncSession()); }

  void _syncSession({bool force = false}) {
    if (_hasLocalEdits && !force) return;
    final prev = _c.lastSig;
    final av = _c.syncFromSession(widget.authSession?.currentSession, force: force);
    if (_c.lastSig != prev) _avatarData = av;
  }

  @override
  void dispose() {
    widget.authSession?.sessionListenable.removeListener(_onSessionChanged);
    _c.dispose();
    super.dispose();
  }

  void _snack(String msg, Color bg) { if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg), backgroundColor: bg)); }

  Future<void> _applyAvatarCrop(Uint8List bytes, String mime) async {
    final cropper = widget.cropAvatar ?? (ctx, b, m) => showProfilePhotoCropDialog(ctx, imageBytes: b, mimeType: m);
    final croppedUri = await cropper(context, bytes, mime);
    if (croppedUri != null && mounted) setState(() { _avatarData = croppedUri; _avatarDirty = true; _profileError = null; });
  }

  void _onSettingsError(String area, String prefix, Object e, {bool snack = false}) {
    recordHandledError(area, e);
    if (!mounted) return;
    final msg = prefix.isEmpty ? extractReadableApiError(e, fallback: '$e') : '$prefix: ${extractReadableApiError(e, fallback: "$e")}';
    setState(() => _profileError = msg);
    if (snack) _snack(msg, const Color(0xFFB42318));
  }

  Future<void> _pickAvatar() async {
    try {
      final photo = await (widget.mediaService ?? MediaCaptureService()).showPhotoSourceSheet(context);
      if (photo != null && mounted) await _applyAvatarCrop(photo.bytes, photo.mimeType);
    } on MediaCaptureException catch (e) { _onSettingsError('SettingsAvatar', 'Foto ditolak', e, snack: true); } on Exception catch (e) { _onSettingsError('SettingsAvatar', 'Foto ditolak', e, snack: true); }
  }

  Future<void> _cropExistingAvatar() async {
    final existing = decodeBase64AvatarUri(_avatarData);
    if (existing == null || !mounted) return;
    try { await _applyAvatarCrop(existing, 'image/png'); }
    on MediaCaptureException catch (e) { _onSettingsError('SettingsCrop', 'Crop avatar gagal', e); }
    on Exception catch (e) { _onSettingsError('SettingsCrop', 'Crop avatar gagal', e); }
  }

  Future<void> _saveProfile() async {
    setState(() { _isSaving = true; _profileError = null; });
    try {
      final err = await runSaveProfileOp(
        authSession: widget.authSession,
        rawDisplayName: _c.displayName.text,
        rawPhone: _c.phone.text,
        rawProfession: null,
        rawInterestText: _c.interest.text,
        rawLinkedin: _c.linkedin.text,
        rawInstagram: _c.instagram.text,
        rawFacebook: _c.facebook.text,
        surveyOfferOptIn: _c.offerOptIn,
        avatarData: _avatarDirty ? (_avatarData ?? '') : null,
        onSnack: _snack,
        onSaved: widget.onProfileSaved,
      );
      if (!mounted) return;
      if (err != null) { setState(() => _profileError = err); } else { _hasLocalEdits = false; _avatarDirty = false; }
    } on ApiHttpException catch (e) { _onSettingsError('SettingsSave', '', e); }
    on Exception catch (e) { _onSettingsError('SettingsSave', '', e); }
    finally { if (mounted) setState(() => _isSaving = false); }
  }

  void _openChangePasswordFlow() {
    final sessionSvc = widget.authSession;
    if (sessionSvc != null && sessionSvc.hasRouteGate) {
      if (Navigator.of(context).canPop()) widget.onBack();
      return sessionSvc.beginInAppChangePassword();
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (routeCtx) => AuthScreen(authSession: sessionSvc, initialStep: AuthStep.verifyCurrentPassword, onAuthenticated: () { if (Navigator.of(routeCtx).canPop()) Navigator.of(routeCtx).pop(); })));
  }

  Future<void> _requestDeleteAccount() async {
    final deleted = await showDeleteAccountBlurConfirmDialog(context, onConfirmDelete: () => ProfileSettingsActions.deleteAccount(authSession: widget.authSession, confirmed: true));
    if (!mounted || !deleted) return;
    widget.onSignOut?.call();
    widget.onBack();
  }

  @override
  Widget build(BuildContext context) => ProfileSettingsBody(
    avatarData: _avatarData, profileError: _profileError,
    isSaving: _isSaving, isNotificationOn: widget.isNotificationOn ?? widget.isSoundOn ?? true,
    displayNameCtrl: _c.displayName, phoneCtrl: _c.phone, professionCtrl: _c.profession, interestCtrl: _c.interest,
    linkedinCtrl: _c.linkedin, instagramCtrl: _c.instagram, facebookCtrl: _c.facebook,
    onPickAvatar: _pickAvatar, onClearAvatar: () => setState(() { _avatarData = ''; _avatarDirty = true; }),
    onCropExistingAvatar: _cropExistingAvatar, onFieldChanged: () => _hasLocalEdits = true,
    onSaveProfile: _saveProfile, onOpenChangePassword: _openChangePasswordFlow, onRequestDeleteAccount: _requestDeleteAccount,
    onNotificationToggled: (v) { widget.onNotificationToggled?.call(v); widget.onSoundToggled?.call(v); },
    onBack: widget.onBack, authSession: widget.authSession, api: widget.api,
  );
}
