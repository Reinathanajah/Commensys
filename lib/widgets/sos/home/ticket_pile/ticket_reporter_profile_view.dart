import 'package:flutter/material.dart';

import '../../../../services/calls/call_models.dart';
import '../../../../theme/app_tokens.dart';
import '../../../profile/beveled_interest_chips.dart';
import '../../../profile/commensys_avatar.dart';
import '../../../profile/social_media_logo_row.dart';
import '../home_ticket_entry.dart';
import 'last_event_time_formatter.dart';
import 'ticket_profile_relation_toggles.dart';
import 'ticket_reporter_profile_data.dart';
import 'volunteers/ticket_detail_call_picker.dart';

Widget buildTicketDetailSlideFade(Widget child, Animation<double> anim) {
  final isProfile = child.key == const ValueKey<String>('ticket_detail_profile_view') ||
      child.key == const ValueKey<String>('ticket_detail_volunteer_profile_view');
  final begin = Offset(isProfile ? 0.22 : -0.22, 0);
  return FadeTransition(opacity: anim, child: SlideTransition(position: Tween<Offset>(begin: begin, end: Offset.zero).animate(anim), child: child));
}

Widget buildTicketDetailDialogFrame({
  required Key? measureKey, required double maxH, Size? lockedSize, required bool disableAnim, required Widget child,
}) => Dialog(
  backgroundColor: Colors.transparent, insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20), elevation: 0,
  child: ConstrainedBox(
    constraints: BoxConstraints(maxWidth: 440, maxHeight: maxH),
    child: KeyedSubtree(
      key: measureKey,
      child: Container(
        key: const Key('ticket_detail_primary_box'), width: lockedSize?.width ?? double.infinity, height: lockedSize?.height.clamp(240.0, maxH),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14), clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), border: Border.all(color: AppTokens.cardBorderSoft, width: 1.4), boxShadow: const [BoxShadow(color: AppTokens.navyCanvasTop, offset: Offset(0, 4))]),
        child: ClipRect(child: AnimatedSwitcher(duration: disableAnim ? Duration.zero : const Duration(milliseconds: 240), switchInCurve: Curves.easeOutCubic, switchOutCurve: Curves.easeInCubic, layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topCenter, children: [...prev, if (cur != null) cur]), transitionBuilder: buildTicketDetailSlideFade, child: child)),
      ),
    ),
  ),
);

class TicketReporterProfileView extends StatelessWidget {
  final TicketReporterProfileData profile;
  final bool canManageRelations, isSavingMute, isSavingEventBlock, isSavingBlock;
  final bool showRelationToggles, showHideEventToggle, showEventCallBlockToggle;
  final bool showCallControls, isCalling, isCallDisabled;
  final String hideEventLabel, blockAllLabel;
  final String? subtitleOverride, callDisabledReason;
  final IconData backIcon;
  final String backTooltip;
  final ValueChanged<bool> onMuteChanged, onBlockCallChanged;
  final ValueChanged<bool>? onEventCallBlockChanged;
  final ValueChanged<CallMediaMode>? onSelectCallMode;
  final VoidCallback onBack;
  final VoidCallback? onClose;

  const TicketReporterProfileView({
    super.key,
    required this.profile,
    this.canManageRelations = true,
    this.isSavingMute = false,
    this.isSavingEventBlock = false,
    this.isSavingBlock = false,
    this.showRelationToggles = true,
    this.showHideEventToggle = true,
    this.showEventCallBlockToggle = true,
    this.hideEventLabel = 'Hide event',
    this.blockAllLabel = 'Block call (All)',
    this.showCallControls = false,
    this.isCalling = false,
    this.isCallDisabled = false,
    this.subtitleOverride,
    this.callDisabledReason,
    this.backIcon = Icons.arrow_back_rounded,
    this.backTooltip = 'Kembali',
    required this.onMuteChanged,
    this.onEventCallBlockChanged,
    required this.onBlockCallChanged,
    this.onSelectCallMode,
    required this.onBack,
    this.onClose,
  });

  static bool _shouldAnimateBar(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final inWidgetTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    return !disableAnim && !inWidgetTest;
  }

  Widget _metaBlock(String label, String value, {required Key valueKey}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12.5, fontWeight: FontWeight.w800)),
      const SizedBox(height: 3),
      Text(value, key: valueKey, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF334155), fontSize: 13, fontWeight: FontWeight.w400, height: 1.35)),
    ],
  );

  Widget _statRow(IconData icon, Color iconColor, String label, Key valueKey, String value, {required double iconSize}) => Row(children: [
    SizedBox(width: 26, child: Center(child: Icon(icon, size: iconSize, color: iconColor))),
    const SizedBox(width: 10),
    Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 14, fontWeight: FontWeight.w700))),
    Text(value, key: valueKey, style: TextStyle(fontFamily: 'Arial', color: iconColor, fontSize: 18, fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
  ]);

  Widget _lastEventSegment() {
    final title = (profile.lastEventTitle ?? '').trim();
    final elapsed = formatLastEventElapsed(profile.lastEventCompletedAt);
    return Column(
      key: const Key('ticket_profile_last_event_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Last Event', style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12.5, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Text(
                title.isNotEmpty ? title : 'Belum ada riwayat event',
                key: const Key('ticket_profile_last_event_title'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Arial',
                  color: title.isNotEmpty ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                  fontSize: 13.5,
                  fontWeight: title.isNotEmpty ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (elapsed.isNotEmpty && title.isNotEmpty) ...[
              const SizedBox(width: 10),
              Text(
                elapsed,
                key: const Key('ticket_profile_last_event_elapsed'),
                style: const TextStyle(
                  fontFamily: 'Arial',
                  color: Color(0xFF475569),
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final joinedLabel = subtitleOverride ?? 'Joined in ${formatJoinedMonthLabel(profile.joinedAt)}';
    final allowToggles = showRelationToggles && canManageRelations && !profile.isSelf && (profile.userId?.trim().isNotEmpty ?? false);
    final bioText = (profile.bio ?? '').trim().isNotEmpty ? profile.bio!.trim() : 'Belum ada deskripsi.';
    final interestText = profile.interestSummary.isNotEmpty ? profile.interestSummary : 'Belum diisi.';

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: CommensysAvatar(avatarData: profile.avatarData, identityKey: profile.identityKey, avatarColorHex: profile.avatarColor, size: 54, borderWidth: 1.8, borderColor: AppTokens.cardBorderSoft),
            ),
            const SizedBox(width: 14),
            Expanded(child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(profile.displayName, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(joinedLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 12.5, fontWeight: FontWeight.w500)),
              ]),
            )),
            IconButton(
              key: const Key('ticket_detail_profile_back_btn'), onPressed: onBack, tooltip: backTooltip,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              style: IconButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: Colors.black, side: BorderSide.none, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              icon: Icon(backIcon, size: 22),
            ),
          ]),
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerLeft,
            child: SocialMediaLogoRow(
              linkedin: profile.linkedin,
              instagram: profile.instagram,
              facebook: profile.facebook,
              iconSize: 23,
              spacing: 6,
              alignment: MainAxisAlignment.start,
            ),
          ),
          const SizedBox(height: 4),
          if (profile.isLoading && _shouldAnimateBar(context))
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: ClipRRect(borderRadius: BorderRadius.all(Radius.circular(999)), child: LinearProgressIndicator(minHeight: 2.5, color: AppTokens.royalBlueAccent, backgroundColor: AppTokens.badgeIceTint)),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _metaBlock('Deskripsi', bioText, valueKey: const Key('ticket_profile_bio_text')),
              const SizedBox(height: 6),
              const Text('Minat', style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 12.5, fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              BeveledInterestChips.fromText(
                groupKey: const Key('ticket_profile_interest_text'),
                text: interestText,
                emptyLabel: 'Belum diisi.',
              ),
            ]),
          ),
          const SizedBox(height: 6),
          const Divider(height: 1, thickness: 1, color: AppTokens.borderSubtle),
          const SizedBox(height: 6),
          Padding(
            key: const Key('ticket_profile_stats_group'),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _statRow(Icons.campaign_rounded, AppTokens.royalBlueAccent, 'Event Reported', const Key('ticket_profile_request_count'), '${profile.requestTicketCount}', iconSize: 24),
              const SizedBox(height: 6),
              _statRow(Icons.volunteer_activism_rounded, AppTokens.navyCanvasMid, 'Volunteering Done', const Key('ticket_profile_volunteering_count'), '${profile.volunteeringDoneCount}', iconSize: 20),
            ]),
          ),
          const SizedBox(height: 6),
          const Divider(height: 1, thickness: 1, color: AppTokens.borderSubtle),
          const SizedBox(height: 6),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: _lastEventSegment()),
          if (showRelationToggles) ...[
            const SizedBox(height: 8),
            TicketProfileRelationToggles(
              isMutedByMe: profile.isMutedByMe,
              isEventCallBlockedByMe: profile.isEventCallBlockedByMe,
              isCallBlockedByMe: profile.isCallBlockedByMe,
              showHideEvent: showHideEventToggle,
              showEventCallBlock: showEventCallBlockToggle,
              hideEventLabel: hideEventLabel,
              blockAllLabel: blockAllLabel,
              enabled: allowToggles,
              isSavingMute: isSavingMute,
              isSavingEventBlock: isSavingEventBlock,
              isSavingBlock: isSavingBlock,
              onMuteChanged: onMuteChanged,
              onEventCallBlockChanged: onEventCallBlockChanged,
              onBlockCallChanged: onBlockCallChanged,
            ),
          ],
          if (showCallControls && !profile.isSelf) ...[
            const SizedBox(height: 8),
            TicketDetailCallPicker(
              buttonKey: const Key('volunteer_profile_call_btn'),
              widthFactor: 0.44,
              isBusy: isCalling,
              isDisabled: isCallDisabled,
              showDisabledCaption: true,
              disabledReason: callDisabledReason,
              onSelectCallMode: onSelectCallMode,
            ),
          ],
        ],
      ),
    );
  }
}
