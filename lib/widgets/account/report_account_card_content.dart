import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import '../profile/sections/profile_report_form.dart';
import 'account_report_submit.dart';

/// Stateful controller & pure white surface shared by Edit Profile & ReportAccountDialog.
class ReportAccountCardContent extends StatefulWidget {
  final ApiClient? apiClient;
  final AuthSessionService? authSession;
  final String? authorizationHeader, initialTarget, incidentId;
  final VoidCallback onCancel;
  final void Function(Map<String, dynamic> response, String username)? onSubmitted;

  const ReportAccountCardContent({
    super.key,
    this.apiClient,
    this.authSession,
    this.authorizationHeader,
    this.initialTarget,
    this.incidentId,
    required this.onCancel,
    this.onSubmitted,
  });

  @override
  State<ReportAccountCardContent> createState() => _ReportAccountCardContentState();
}

class _ReportAccountCardContentState extends State<ReportAccountCardContent> {
  late final TextEditingController _targetCtrl;
  final TextEditingController _reasonCtrl = TextEditingController();
  final FocusNode _reasonFocus = FocusNode();
  List<ReportableAccountEntry> _directory = const [];
  ReportableAccountEntry? _selected;
  bool _showDropdown = false, _submitting = false, _loadingDirectory = false;
  String? _error, _directoryError;

  String get _authHeader =>
      (widget.authorizationHeader ?? widget.authSession?.currentSession?.authorizationHeader ?? '').trim();

  @override
  void initState() {
    super.initState();
    final initial = normalizeReportUsernameQuery(widget.initialTarget ?? '');
    _targetCtrl = TextEditingController(text: initial);
    if (initial.isNotEmpty) _selected = ReportableAccountEntry(id: '', username: initial);
    _reasonFocus.addListener(() { if (mounted) setState(() {}); });
    _loadDirectory();
  }

  Future<void> _loadDirectory() async {
    if (_loadingDirectory) return;
    setState(() { _loadingDirectory = true; _directoryError = null; });
    final res = await fetchReportableUsernamesWithStatus(
      apiClient: widget.apiClient ?? widget.authSession?.api, authorizationHeader: _authHeader,
    );
    if (!mounted) return;
    setState(() {
      _loadingDirectory = false;
      _directory = res.entries;
      _directoryError = res.error;
      if (_selected != null) _selected = resolveMatchingReportableEntry(res.entries, _selected!.username) ?? _selected;
    });
  }

  void _onTargetChanged(String raw) {
    final q = normalizeReportUsernameQuery(raw).toLowerCase();
    final kept = (_selected != null && _selected!.username.toLowerCase() == q && q.isNotEmpty) ? _selected : null;
    setState(() { _selected = kept; _showDropdown = true; _error = null; });
  }

  Future<void> _submit() async {
    final chosen = _selected;
    if (chosen == null || chosen.username.toLowerCase() != normalizeReportUsernameQuery(_targetCtrl.text).toLowerCase()) {
      setState(() => _error = 'Pilih username yang tersedia dari daftar.');
      return;
    }
    setState(() { _submitting = true; _error = null; });
    final res = await submitAccountAbuseReport(
      target: chosen.username,
      reason: _reasonCtrl.text,
      targetUserId: chosen.id.isNotEmpty ? chosen.id : null,
      incidentId: widget.incidentId,
      authHeader: _authHeader,
      apiClient: widget.apiClient ?? widget.authSession?.api,
      authSession: widget.authSession,
    );
    if (!mounted) return;
    if (!res.ok) {
      setState(() { _submitting = false; _error = res.error; });
      return;
    }
    _targetCtrl.clear();
    _reasonCtrl.clear();
    setState(() { _selected = null; _showDropdown = false; _submitting = false; _error = null; });
    widget.onSubmitted?.call(res.response ?? const <String, dynamic>{}, chosen.username);
  }

  @override
  void dispose() {
    _targetCtrl.dispose();
    _reasonCtrl.dispose();
    _reasonFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.cardBorderSoft, width: 1.25),
        boxShadow: const [
          BoxShadow(color: AppTokens.navyCanvasTop, blurRadius: 0, offset: Offset(0, 3)),
          BoxShadow(color: Color(0x280A1938), blurRadius: 20, offset: Offset(0, 8)),
        ],
      ),
      child: ProfileReportFormPanel(
        targetController: _targetCtrl, reasonController: _reasonCtrl, reasonFocusNode: _reasonFocus,
        matches: filterReportableUsernames(_directory, _targetCtrl.text), showDropdown: _showDropdown && _selected == null,
        isSubmitting: _submitting, errorText: _error, isLoadingDirectory: _loadingDirectory, directoryError: _directoryError,
        onRetryDirectory: _loadDirectory,
        onTargetTap: () { setState(() => _showDropdown = true); if (_directory.isEmpty && !_loadingDirectory) _loadDirectory(); },
        onTargetChanged: _onTargetChanged,
        onReasonChanged: (_) => setState(() => _error = null),
        onSelectAccount: (entry) => setState(() { _selected = entry; _targetCtrl.text = entry.username; _showDropdown = false; _error = null; }),
        onCancel: () {
          _targetCtrl.clear();
          _reasonCtrl.clear();
          setState(() { _selected = null; _showDropdown = false; _error = null; });
          widget.onCancel();
        },
        onSubmit: _submit,
      ),
    );
  }
}
