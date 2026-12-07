import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/app_tokens.dart';
import '../../account/account_report_submit.dart';
import '../commensys_avatar.dart';

/// Sanitized Username field with blank-on-miss directory suggestions dropdown.
class ReportUsernameDropdownField extends StatelessWidget {
  final TextEditingController controller;
  final List<ReportableAccountEntry> matches;
  final bool showDropdown, isLoadingDirectory;
  final String? directoryError;
  final VoidCallback onTap;
  final VoidCallback? onRetryDirectory;
  final ValueChanged<String> onChanged;
  final ValueChanged<ReportableAccountEntry> onSelectAccount;

  const ReportUsernameDropdownField({
    super.key,
    required this.controller,
    required this.matches,
    required this.showDropdown,
    this.isLoadingDirectory = false,
    this.directoryError,
    required this.onTap,
    this.onRetryDirectory,
    required this.onChanged,
    required this.onSelectAccount,
  });

  OutlineInputBorder _border(Color color, [double width = 1.1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: color, width: width),
  );

  @override
  Widget build(BuildContext context) {
    final visibleMatches = matches.take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('report_username_input'),
          controller: controller,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          enableSuggestions: false,
          inputFormatters: [
            FilteringTextInputFormatter.deny(RegExp(r'[\x00-\x1F\x7F\u200B-\u200F\u202A-\u202E]')),
            FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9._@-]')),
            LengthLimitingTextInputFormatter(64),
          ],
          onTap: onTap,
          onChanged: onChanged,
          style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 13.5, fontWeight: FontWeight.w600),
          decoration: InputDecoration(
            hintText: 'Username',
            hintStyle: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 13),
            filled: true,
            fillColor: const Color(0xF5FFFFFF),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            border: _border(const Color(0xFF64748B)),
            enabledBorder: _border(const Color(0xFF64748B)),
            focusedBorder: _border(AppTokens.navyCanvasTop, 1.5),
          ),
        ),
        if (showDropdown)
          Container(
            key: const Key('report_username_dropdown'),
            margin: const EdgeInsets.only(top: 6),
            constraints: BoxConstraints(minHeight: 44, maxHeight: visibleMatches.isEmpty ? 44 : 230),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: visibleMatches.isEmpty
                ? (isLoadingDirectory
                    ? const SizedBox(
                        height: 44,
                        child: Center(child: Text('Memuat daftar akun...', style: TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12.5, fontWeight: FontWeight.w600))),
                      )
                    : directoryError != null
                        ? InkWell(
                            key: const Key('report_username_retry_btn'),
                            onTap: onRetryDirectory,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                child: Text(directoryError!, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFB42318), fontSize: 12, fontWeight: FontWeight.w600)),
                              ),
                            ),
                          )
                        : const SizedBox(height: 44))
                : ListView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: visibleMatches.length,
                    itemBuilder: (_, idx) {
                      final item = visibleMatches[idx];
                      return InkWell(
                        key: Key('report_username_option_${item.username}'),
                        onTap: () => onSelectAccount(item),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            child: Row(
                              children: [
                                CommensysAvatar(
                                  avatarData: item.avatarData,
                                  identityKey: item.id.isNotEmpty ? item.id : item.username,
                                  size: 32,
                                  borderWidth: 0,
                                  backgroundColor: AppTokens.royalBlueAccent,
                                  iconColor: Colors.white,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    item.effectiveDisplayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'Arial',
                                      color: Colors.black,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
      ],
    );
  }
}
