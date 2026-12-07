import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import '../../theme/app_tokens.dart';
import '../account/report_account_dialog.dart';
import 'profile_motion.dart';

/// Edit Profile entry launching the pure white Report Account popup modal via a right arrow.
class ProfileReportAccountCard extends StatelessWidget {
  final AuthSessionService? authSession;
  final ApiClient? api;

  const ProfileReportAccountCard({super.key, this.authSession, this.api});

  Future<void> _openPopup(BuildContext context) async {
    await showProfileGenieDialog<Map<String, dynamic>>(
      context,
      barrierLabel: 'Laporkan Akun',
      builder: (_) => ReportAccountDialog(
        apiClient: api ?? authSession?.api,
        authSession: authSession,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Report Account',
      child: ProfilePressFeedback(
        child: InkWell(
          key: const Key('edit_profile_report_account_trigger'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openPopup(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Icon(Icons.flag_rounded, color: AppTokens.royalBlueAccent, size: 21),
                  ),
                  SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      'Report Account',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                  ),
                  SizedBox(width: 8),
                  Icon(Icons.arrow_forward_rounded, color: AppTokens.navyCanvasTop, size: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
