import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../screens/auth/auth_input_security.dart';
import '../../../theme/app_tokens.dart';
import '../../account/account_report_submit.dart';
import '../profile_motion.dart';
import 'report_username_dropdown.dart';

/// Shared pure-white account report form with directory username dropdown & 0/200 reason box.
class ProfileReportFormPanel extends StatelessWidget {
  final TextEditingController targetController, reasonController;
  final FocusNode reasonFocusNode;
  final List<ReportableAccountEntry> matches;
  final bool showDropdown, isSubmitting, isLoadingDirectory;
  final String? errorText, directoryError;
  final ValueChanged<String> onTargetChanged, onReasonChanged;
  final VoidCallback onTargetTap, onCancel, onSubmit;
  final VoidCallback? onRetryDirectory;
  final ValueChanged<ReportableAccountEntry> onSelectAccount;

  const ProfileReportFormPanel({
    super.key, required this.targetController, required this.reasonController, required this.reasonFocusNode,
    required this.matches, required this.showDropdown, required this.isSubmitting, required this.errorText,
    this.isLoadingDirectory = false, this.directoryError, this.onRetryDirectory,
    required this.onTargetChanged, required this.onReasonChanged, required this.onTargetTap,
    required this.onSelectAccount, required this.onCancel, required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final reasonLen = reasonController.text.length.clamp(0, kReportReasonMaxLength);
    final reasonFocused = reasonFocusNode.hasFocus;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.flag_rounded, size: 22, color: AppTokens.navyCanvasTop),
                SizedBox(width: 10),
                Expanded(child: Text('Laporkan Akun', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 16.5, fontWeight: FontWeight.w800))),
              ],
            ),
            const SizedBox(height: 14),
            ReportUsernameDropdownField(
              controller: targetController, matches: matches, showDropdown: showDropdown,
              isLoadingDirectory: isLoadingDirectory, directoryError: directoryError,
              onRetryDirectory: onRetryDirectory,
              onTap: onTargetTap, onChanged: onTargetChanged, onSelectAccount: onSelectAccount,
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              decoration: BoxDecoration(
                color: const Color(0xF5FFFFFF),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: reasonFocused ? AppTokens.navyCanvasTop : const Color(0xFF64748B), width: reasonFocused ? 1.5 : 1.1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('report_reason_input'),
                    controller: reasonController,
                    focusNode: reasonFocusNode,
                    maxLines: 3,
                    maxLength: kReportReasonMaxLength,
                    textInputAction: TextInputAction.done,
                    inputFormatters: [...AuthInputSecurity.formatters(), LengthLimitingTextInputFormatter(kReportReasonMaxLength)],
                    onChanged: onReasonChanged,
                    onSubmitted: (_) { if (!isSubmitting) onSubmit(); },
                    style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 13.5),
                    decoration: const InputDecoration(
                      hintText: 'Alasan Pelaporan',
                      hintStyle: TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 13),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      '$reasonLen/$kReportReasonMaxLength',
                      key: const Key('report_reason_counter'),
                      style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 11.5, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                  ),
                ],
              ),
            ),
            if (errorText != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                container: true,
                child: Text(errorText!, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFB42318), fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: isSubmitting ? null : onCancel,
                    style: TextButton.styleFrom(foregroundColor: Colors.black, minimumSize: const Size(44, 44)),
                    child: const Text('Batal', style: TextStyle(fontFamily: 'Arial', color: Colors.black, fontWeight: FontWeight.w700)),
                  ),
                  ProfilePressFeedback(
                    child: TextButton.icon(
                      key: const Key('report_submit_btn'),
                      onPressed: isSubmitting ? null : onSubmit,
                      style: TextButton.styleFrom(foregroundColor: Colors.black, minimumSize: const Size(44, 44)),
                      icon: const Icon(Icons.send_rounded, size: 17, color: AppTokens.navyCanvasTop),
                      label: Text(isSubmitting ? 'Mengirim...' : 'Kirim', style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
