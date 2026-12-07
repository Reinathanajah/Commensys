import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import 'report_account_card_content.dart';

class ReportAccountDialog extends StatelessWidget {
  final ApiClient? apiClient;
  final AuthSessionService? authSession;
  final String? authorizationHeader, initialTarget, incidentId;

  const ReportAccountDialog({
    super.key,
    this.apiClient,
    this.authSession,
    this.authorizationHeader,
    this.initialTarget,
    this.incidentId,
  });

  @override
  Widget build(BuildContext context) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: ReportAccountCardContent(
            apiClient: apiClient ?? authSession?.api,
            authSession: authSession,
            authorizationHeader: authorizationHeader,
            initialTarget: initialTarget,
            incidentId: incidentId,
            onCancel: () => Navigator.of(context).maybePop(),
            onSubmitted: (res, _) {
              Navigator.of(context).maybePop(res);
              messenger?.showSnackBar(
                SnackBar(
                  content: Text('Laporan ${res['id'] ?? ''} dikirim ke pengawas.'),
                  backgroundColor: const Color(0xFF15803D),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
