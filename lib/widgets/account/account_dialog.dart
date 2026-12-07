import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session_service.dart';
import 'account_dialog_profile_view.dart';
import 'account_dialog_shell.dart';

/// Read-only account summary modal (account abuse reporting lives exclusively in Edit Profile).
class AccountDialog extends StatelessWidget {
  final VoidCallback onClose;
  final ApiClient? apiClient;
  final AuthSessionService? authSession;
  final String? authorizationHeader;

  const AccountDialog({super.key, required this.onClose, this.apiClient, this.authSession, this.authorizationHeader});

  @override
  Widget build(BuildContext context) {
    return AccountDialogShell(
      child: AccountDialogProfileView(
        key: const ValueKey('profile_view'),
        authSession: authSession,
        onClose: onClose,
      ),
    );
  }
}
