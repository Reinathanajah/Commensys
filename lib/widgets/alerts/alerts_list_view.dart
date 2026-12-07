import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/audio/incident_audio_player_service.dart';
import '../sos/home/home_ticket_entry.dart';
import '../sos/home/home_ticket_front_card.dart';

class AlertsListView extends StatelessWidget {
  final bool loading;
  final List<Incident> items;
  final bool isVolunteer;
  final String? currentUserId;
  final IncidentAudioPlayerService? audioPlayer;
  final String? authorizationHeader;
  final Future<void> Function() onRefresh;
  final void Function(Incident inc) onAccept;
  final void Function(Incident inc) onReject;
  final void Function(Incident inc) onResolve;
  final void Function(Incident inc)? onCancel;
  final void Function(Incident inc)? onTap;

  const AlertsListView({
    super.key,
    required this.loading,
    required this.items,
    required this.isVolunteer,
    this.currentUserId,
    this.audioPlayer,
    this.authorizationHeader,
    required this.onRefresh,
    required this.onAccept,
    required this.onReject,
    required this.onResolve,
    this.onCancel,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (loading && items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: items.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const SizedBox(height: 36),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFBFDBFE), width: 1.3),
                    boxShadow: const [BoxShadow(color: Color(0xFF0A1938), offset: Offset(0, 3))],
                  ),
                  child: const Column(
                    children: [
                      Icon(Icons.inbox_rounded, size: 32, color: Color(0xFF1D4ED8)),
                      SizedBox(height: 8),
                      Text(
                        'Belum ada laporan aktif saat ini.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontFamily: 'Arial', color: Color(0xFF0A1938), fontSize: 13.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              itemBuilder: (_, idx) {
                final inc = items[idx];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: HomeTicketFrontCard(
                    entry: HomeTicketEntry(incident: inc),
                    index: idx,
                    total: items.length,
                    showLapisLegitStripes: true,
                    onTap: onTap == null ? null : () => onTap!(inc),
                  ),
                );
              },
            ),
    );
  }
}
