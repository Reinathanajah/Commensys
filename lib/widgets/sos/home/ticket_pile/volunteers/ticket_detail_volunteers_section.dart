import 'package:flutter/material.dart';

import '../../../../../services/calls/call_models.dart';
import '../../../../../theme/app_tokens.dart';
import 'volunteer_chip_card.dart';

/// Event Detail "Volunteers" subtitle + divider + invisible bounded 2-column scrollable grid.
class TicketDetailVolunteersSection extends StatefulWidget {
  final List<EventVolunteerParticipant> volunteers;
  final bool loading;
  final ValueChanged<EventVolunteerParticipant> onTapVolunteer;

  const TicketDetailVolunteersSection({
    super.key,
    required this.volunteers,
    this.loading = false,
    required this.onTapVolunteer,
  });

  @override
  State<TicketDetailVolunteersSection> createState() => _TicketDetailVolunteersSectionState();
}

class _TicketDetailVolunteersSectionState extends State<TicketDetailVolunteersSection> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('ticket_detail_volunteers_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Volunteers',
          style: TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 15, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Divider(height: 1, thickness: 1, color: AppTokens.borderSubtle),
        const SizedBox(height: 10),
        if (widget.loading && widget.volunteers.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text(
              'Memuat daftar relawan...',
              style: TextStyle(fontFamily: 'Arial', color: AppTokens.inkSecondary, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          )
        else if (widget.volunteers.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Belum ada relawan yang mengambil event ini.',
              style: TextStyle(fontFamily: 'Arial', color: AppTokens.inkSecondary, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          )
        else
          ConstrainedBox(
            key: const Key('ticket_volunteers_scroll_bounds'),
            constraints: const BoxConstraints(maxHeight: 132),
            child: RawScrollbar(
              controller: _scrollController,
              thumbVisibility: widget.volunteers.length > 4,
              trackVisibility: false,
              thumbColor: const Color(0xFF94A3B8),
              trackColor: Colors.transparent,
              trackBorderColor: Colors.transparent,
              thickness: 5,
              radius: const Radius.circular(999),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const sidePad = 2.0, colGap = 10.0, rowGap = 10.0, barGutter = 10.0;
                  final avail = (constraints.maxWidth - barGutter - (sidePad * 2)).clamp(160.0, double.infinity);
                  final itemW = ((avail - colGap) / 2).floorToDouble();
                  final rows = <Widget>[];
                  for (var i = 0; i < widget.volunteers.length; i += 2) {
                    final left = widget.volunteers[i];
                    final right = (i + 1 < widget.volunteers.length) ? widget.volunteers[i + 1] : null;
                    rows.add(Padding(
                      padding: EdgeInsets.only(bottom: i + 2 < widget.volunteers.length ? rowGap : 4),
                      child: Row(
                        children: [
                          SizedBox(
                            width: itemW,
                            child: VolunteerChipCard(volunteer: left, onTap: () => widget.onTapVolunteer(left)),
                          ),
                          const SizedBox(width: colGap),
                          SizedBox(
                            width: itemW,
                            child: right == null
                                ? const SizedBox.shrink()
                                : VolunteerChipCard(volunteer: right, onTap: () => widget.onTapVolunteer(right)),
                          ),
                        ],
                      ),
                    ));
                  }
                  return SingleChildScrollView(
                    key: const Key('ticket_volunteers_scroll_view'),
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(sidePad, 2, barGutter + sidePad, 4),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}
