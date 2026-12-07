import 'package:commencys/services/auth_session_service.dart';
import 'package:commencys/theme/app_tokens.dart';
import 'package:flutter/material.dart';

/// Compact device account pairing sheet so dedicated port :8081 authenticates against live backend :8000.
Future<void> openPhoneDummyAccountSheet(
  BuildContext context, {
  required AuthSessionService authSession,
  VoidCallback? onSignedIn,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF0F172A),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (ctx) => _PhoneDummyAccountSheetBody(authSession: authSession, onSignedIn: onSignedIn),
  );
}

class _PhoneDummyAccountSheetBody extends StatefulWidget {
  final AuthSessionService authSession;
  final VoidCallback? onSignedIn;

  const _PhoneDummyAccountSheetBody({required this.authSession, this.onSignedIn});

  @override
  State<_PhoneDummyAccountSheetBody> createState() => _PhoneDummyAccountSheetBodyState();
}

class _PhoneDummyAccountSheetBodyState extends State<_PhoneDummyAccountSheetBody> {
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final u = _userCtrl.text.trim(), p = _passCtrl.text;
    if (u.isEmpty || p.isEmpty) {
      setState(() => _error = 'Isi username/email dan kata sandi.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.authSession.signIn(username: u, password: p);
      if (!mounted) return;
      widget.onSignedIn?.call();
      Navigator.of(context).pop();
    } on Object catch (err) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    await widget.authSession.signOut();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.authSession.currentSession;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Akun Perangkat Mobile (Live Notifikasi)',
            style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            session != null
                ? 'Terhubung sebagai @${session.username} (${session.displayName}). Semua notifikasi Envelope & panggilan masuk akan dikirim real-time ke layar HP ini.'
                : 'Masuk dengan akun Commensys Anda agar bilah notifikasi HP ini menerima seluruh event App, relawan, Admin/System, dan panggilan secara real-time.',
            style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFCBD5E1), fontSize: 12.5, height: 1.4),
          ),
          const SizedBox(height: 14),
          if (session != null) ...[
            OutlinedButton.icon(
              key: const Key('phone_dummy_signout_btn'),
              onPressed: _busy ? null : _signOut,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFCA5A5),
                side: const BorderSide(color: Color(0x66EF4444)),
                minimumSize: const Size(0, 44),
              ),
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: const Text('Putuskan Akun Perangkat'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Atau ganti akun langsung:',
              style: TextStyle(fontFamily: 'Arial', color: Color(0xFF94A3B8), fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            key: const Key('phone_dummy_login_user'),
            controller: _userCtrl,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Username atau Email',
              labelStyle: TextStyle(color: Color(0xFF94A3B8)),
              filled: true,
              fillColor: Color(0xFF1E293B),
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('phone_dummy_login_pass'),
            controller: _passCtrl,
            obscureText: true,
            style: const TextStyle(color: Colors.white),
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              labelText: 'Kata Sandi',
              labelStyle: TextStyle(color: Color(0xFF94A3B8)),
              filled: true,
              fillColor: Color(0xFF1E293B),
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12)),
          ],
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('phone_dummy_login_submit'),
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: AppTokens.royalBlueAccent,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 46),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Hubungkan ke Bilah Notifikasi', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
