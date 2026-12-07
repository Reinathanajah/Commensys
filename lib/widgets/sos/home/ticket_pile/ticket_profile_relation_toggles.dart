import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';

/// Spaced relation toggle bars:
/// - Event Detail Reporter: Hide event + Block call (This Event) + Block call (All)
/// - Event Detail Volunteer: Block call (This Event) + Block call (All) [Hide event omitted]
/// - Search Users Profile: Hide Event + Block Call (global synced antidote toggles)
class TicketProfileRelationToggles extends StatelessWidget {
  final bool isMutedByMe;
  final bool isEventCallBlockedByMe;
  final bool isCallBlockedByMe;
  final bool showHideEvent;
  final bool showEventCallBlock;
  final String hideEventLabel;
  final String blockAllLabel;
  final bool enabled;
  final bool isSavingMute;
  final bool isSavingEventBlock;
  final bool isSavingBlock;
  final ValueChanged<bool> onMuteChanged;
  final ValueChanged<bool>? onEventCallBlockChanged;
  final ValueChanged<bool> onBlockCallChanged;

  const TicketProfileRelationToggles({
    super.key,
    required this.isMutedByMe,
    this.isEventCallBlockedByMe = false,
    required this.isCallBlockedByMe,
    this.showHideEvent = true,
    this.showEventCallBlock = true,
    this.hideEventLabel = 'Hide event',
    this.blockAllLabel = 'Block call (All)',
    this.enabled = true,
    this.isSavingMute = false,
    this.isSavingEventBlock = false,
    this.isSavingBlock = false,
    required this.onMuteChanged,
    this.onEventCallBlockChanged,
    required this.onBlockCallChanged,
  });

  Widget _toggleRow({
    required Key rowKey,
    required Key switchKey,
    required String label,
    required bool value,
    required bool busy,
    required Color activeTrackColor,
    required ValueChanged<bool>? onChanged,
  }) {
    final canToggle = enabled && !busy && onChanged != null;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: canToggle,
        label: label,
        child: Container(
          key: rowKey,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTokens.cardBorderSoft, width: 1.2),
            boxShadow: const [BoxShadow(color: AppTokens.navyCanvasMid, offset: Offset(0, 2))],
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Arial',
                    color: canToggle ? Colors.black : const Color(0xFF64748B),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Switch(
                key: switchKey,
                value: value,
                onChanged: canToggle ? onChanged : null,
                activeThumbColor: Colors.white,
                activeTrackColor: activeTrackColor,
                inactiveThumbColor: Colors.white,
                inactiveTrackColor: const Color(0xFF64748B),
                trackOutlineColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected) ? activeTrackColor : const Color(0xFF475569),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      if (showHideEvent)
        _toggleRow(
          rowKey: const Key('ticket_profile_mute_row'),
          switchKey: const Key('ticket_profile_mute_switch'),
          label: hideEventLabel,
          value: isMutedByMe,
          busy: isSavingMute,
          activeTrackColor: AppTokens.navyCanvasTop,
          onChanged: onMuteChanged,
        ),
      if (showEventCallBlock)
        _toggleRow(
          rowKey: const Key('ticket_profile_block_event_call_row'),
          switchKey: const Key('ticket_profile_block_event_call_switch'),
          label: 'Block call (This Event)',
          value: isEventCallBlockedByMe,
          busy: isSavingEventBlock,
          activeTrackColor: AppTokens.royalBlueAccent,
          onChanged: onEventCallBlockChanged,
        ),
      _toggleRow(
        rowKey: const Key('ticket_profile_block_call_row'),
        switchKey: const Key('ticket_profile_block_call_switch'),
        label: blockAllLabel,
        value: isCallBlockedByMe,
        busy: isSavingBlock,
        activeTrackColor: AppTokens.p1Fill,
        onChanged: onBlockCallChanged,
      ),
    ];
    return Column(
      key: const Key('ticket_profile_relation_toggles'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          rows[i],
        ],
      ],
    );
  }
}
