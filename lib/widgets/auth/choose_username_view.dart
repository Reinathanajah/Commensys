import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../screens/auth/auth_input_security.dart';
import '../../screens/auth/username_suggestion_helper.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import '../profile/profile_motion.dart';
import 'auth_form_widgets.dart';
import 'widgets/commensys_canvas_backdrop.dart';

/// Final registration onboarding step collecting Display Name before the Welcome greeting curtain.
class ChooseUsernameView extends StatefulWidget {
  final AuthSessionService? authSession;
  final VoidCallback onCompleted;

  const ChooseUsernameView({super.key, required this.authSession, required this.onCompleted});

  @override
  State<ChooseUsernameView> createState() => _ChooseUsernameViewState();
}

class _ChooseUsernameViewState extends State<ChooseUsernameView> {
  final TextEditingController _ctrl = TextEditingController();
  bool _submitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final sess = widget.authSession?.currentSession;
    final suggested = generateSuggestedDisplayName(
      displayName: sess?.displayName,
      username: sess?.username,
      email: sess?.email,
    );
    if (suggested.isNotEmpty) {
      _ctrl.value = TextEditingValue(
        text: suggested,
        selection: TextSelection.collapsed(offset: suggested.length),
      );
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final clean = _ctrl.text.trim();
    if (clean.length < 2) return setState(() => _errorMessage = 'Display Name minimal 2 karakter.');
    if (AuthInputSecurity.hasUnsafePayload(clean)) {
      return setState(() => _errorMessage = 'Input ditolak: terdeteksi karakter atau pola berbahaya.');
    }
    if (widget.authSession == null || widget.authSession!.currentSession == null) return widget.onCompleted();
    setState(() { _submitting = true; _errorMessage = null; });
    try {
      await widget.authSession!.updateProfile(displayName: clean);
      if (mounted) widget.onCompleted();
    } on ApiHttpException catch (err) {
      _setNameErr(err);
    } on Exception catch (err) {
      _setNameErr(err);
    }
  }

  void _setNameErr(Object err) {
    recordHandledError('ChooseUsername', err);
    if (mounted) setState(() { _submitting = false; _errorMessage = extractReadableApiError(err, fallback: 'Gagal menyimpan Display Name. Silakan coba lagi.'); });
  }

  Widget _buildErrorBanner(String message) => Semantics(
    liveRegion: true,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.error_outline_rounded, size: 16, color: Color(0xFFFEE2E2))),
        const SizedBox(width: 7),
        Expanded(
          child: Text(message, style: const TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, color: Color(0xFFFEE2E2), fontSize: 13, fontWeight: FontWeight.w600, height: 1.35)),
        ),
      ],
    ),
  );

  Widget _buildSubmitButton() => ProfilePressFeedback(
    enabled: !_submitting,
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [BoxShadow(color: Color(0xFF93C5FD), offset: Offset(0, 3), blurRadius: 0), BoxShadow(color: Color(0x330A1938), offset: Offset(0, 8), blurRadius: 18)],
      ),
      child: ElevatedButton(
        key: const Key('choose-username-submit-btn'),
        onPressed: _submitting ? null : _submit,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.white, foregroundColor: AppTokens.navyCanvasTop,
          disabledBackgroundColor: const Color(0xFFE2E8F0), disabledForegroundColor: const Color(0xFF475569),
          elevation: 0, minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, fontSize: 15, fontWeight: FontWeight.w700),
        ),
        child: Text(_submitting ? 'Menyimpan...' : 'Lanjutkan'),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 360;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppTokens.navyCanvasTop,
        body: CommensysCanvasBackdrop(
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: compact ? 18 : 24, vertical: 24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: (constraints.maxHeight - 48).clamp(0.0, 2000.0)),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 400),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Semantics(header: true, child: Text('Choose Username', style: TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, fontSize: compact ? 26 : 30, fontWeight: FontWeight.w700, color: Colors.white, height: 1.2))),
                          const SizedBox(height: 6),
                          const Text(
                            'Nama tampilan diisi otomatis dari akun Anda. Ubah sesuai keinginan atau langsung lanjut.',
                            style: TextStyle(fontFamily: 'Arial', fontFamilyFallback: AppTokens.fontStack, fontSize: 13, color: Color(0xFFCBD5E1), height: 1.4),
                          ),
                          const SizedBox(height: 16),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _ctrl,
                            builder: (_, val, __) => AuthUnderlineInput(
                              key: const Key('choose-username-input'),
                              controller: _ctrl,
                              hintText: 'Display Name',
                              textInputAction: TextInputAction.done,
                              autofillHints: const [AutofillHints.nickname, AutofillHints.name],
                              inputFormatters: [...AuthInputSecurity.formatters(), LengthLimitingTextInputFormatter(50)],
                              isValid: val.text.trim().length >= 2 && !AuthInputSecurity.hasUnsafePayload(val.text),
                              onChanged: (_) { if (_errorMessage != null) setState(() => _errorMessage = null); },
                              onSubmitted: _submitting ? null : (_) => _submit(),
                            ),
                          ),
                          if (_errorMessage != null) ...[const SizedBox(height: 10), _buildErrorBanner(_errorMessage!)],
                          const SizedBox(height: 18),
                          _buildSubmitButton(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
