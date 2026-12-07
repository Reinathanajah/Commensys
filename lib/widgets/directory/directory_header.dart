import 'package:flutter/material.dart';

import 'directory_header_actions.dart';

/// Header bar for the Commensys Community Directory panel.
class DirectoryHeader extends StatelessWidget {
  final int onlineCount;
  final int totalCount;
  final bool isLoading;
  final bool onlineOnly;
  final VoidCallback onToggleOnlineOnly;
  final VoidCallback? onRefresh;
  final VoidCallback? onSwitchToForm;

  const DirectoryHeader({
    super.key,
    required this.onlineCount,
    required this.totalCount,
    required this.isLoading,
    required this.onlineOnly,
    required this.onToggleOnlineOnly,
    this.onRefresh,
    this.onSwitchToForm,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFCBD5E1),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width - 68).clamp(120.0, 400.0)),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.groups_rounded, size: 18, color: Color(0xFF1A7F37)),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Komunitas Siaga',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Color(0xFF1F2328), fontSize: 13.5, fontWeight: FontWeight.w800, letterSpacing: -0.2),
                      ),
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DirectoryOnlineChip(onlineCount: onlineCount, totalCount: totalCount, onlineOnly: onlineOnly, onTap: onToggleOnlineOnly),
                  if (onRefresh != null) DirectoryRefreshButton(onTap: isLoading ? null : onRefresh),
                  if (onSwitchToForm != null) DirectoryFormSwitchButton(onTap: onSwitchToForm!),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
