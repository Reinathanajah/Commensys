import '../calls/call_models.dart';
import 'widget_notification_models.dart';

const String kEnvelopeNotificationTitle = 'Pesan baru pada Envelope';

enum EnvelopeNotificationKind {
  volunteerJoined,
  volunteerLeft,
  adminMessage,
  systemMessage,
  communityBroadcast,
}

/// Structured notification-bar summary derived from any canonical Widget Envelope message.
class EnvelopeBarSummary {
  final String title;
  final String senderDisplayName;
  final bool isSystemSender;
  final String categoryLabel;
  final String previewText;
  final EnvelopeNotificationKind kind;

  const EnvelopeBarSummary({
    required this.title,
    required this.senderDisplayName,
    required this.isSystemSender,
    required this.categoryLabel,
    required this.previewText,
    required this.kind,
  });

  String get headlineText => 'Pesan baru dari $senderDisplayName pada Envelope';

  String get osNotificationBody => '$categoryLabel: $previewText';
}

/// Normalizes any Envelope notification content into clean, single-weight plain text.
String normalizeEnvelopePlainText(String raw) {
  return raw
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll(RegExp(r'\s*[—–]\s*'), ', ')
      .replaceAll(RegExp(r'[*_`~#]+'), '')
      .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Formats elapsed time since message creation into live Indonesian relative counter text.
String formatEnvelopeRelativeTime(DateTime createdAt, {DateTime? now}) {
  final currentUtc = (now ?? DateTime.now()).toUtc();
  final createdUtc = createdAt.toUtc();
  final seconds = currentUtc.difference(createdUtc).inSeconds;
  if (seconds < 3) return 'Baru saja';
  if (seconds < 60) return '$seconds dtk yang lalu';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '${minutes}m yang lalu';
  final hours = minutes ~/ 60;
  if (hours < 24) return '${hours}j yang lalu';
  final days = hours ~/ 24;
  return '${days}h yang lalu';
}

/// Formats a Widget Envelope message into clean plain-text copy for the OS and in-app notification bar.
EnvelopeBarSummary summarizeEnvelopeNotification(WidgetNotificationMessage msg) {
  final userMeta = msg.userMeta;
  if (userMeta != null) {
    final actor = normalizeVolunteerDisplayName(userMeta.actorName);
    if (userMeta.kind == 'volunteer_accepted') {
      return EnvelopeBarSummary(
        title: kEnvelopeNotificationTitle,
        senderDisplayName: actor,
        isSystemSender: false,
        categoryLabel: 'Relawan Masuk Event',
        previewText: normalizeEnvelopePlainText(
          '$actor bergabung ke Event ${userMeta.eventTitle}',
        ),
        kind: EnvelopeNotificationKind.volunteerJoined,
      );
    }
    if (userMeta.kind == 'volunteer_abandoned') {
      final note = normalizeEnvelopePlainText(userMeta.note ?? '');
      final suffix = note.isNotEmpty ? ' ($note)' : '';
      return EnvelopeBarSummary(
        title: kEnvelopeNotificationTitle,
        senderDisplayName: actor,
        isSystemSender: false,
        categoryLabel: 'Relawan Keluar Event',
        previewText: normalizeEnvelopePlainText(
          '$actor keluar dari Event ${userMeta.eventTitle}$suffix',
        ),
        kind: EnvelopeNotificationKind.volunteerLeft,
      );
    }
  }

  final adminMeta = msg.adminMeta;
  if (adminMeta != null) {
    final reason = normalizeEnvelopePlainText(adminMeta.reason);
    final lead = normalizeEnvelopePlainText(adminMeta.buildLeadText());
    return EnvelopeBarSummary(
      title: kEnvelopeNotificationTitle,
      senderDisplayName: 'Admin Commensys',
      isSystemSender: true,
      categoryLabel: 'Admin Commensys',
      previewText: reason.isNotEmpty ? '$lead. $reason' : lead,
      kind: EnvelopeNotificationKind.adminMessage,
    );
  }

  final reportMeta = msg.reportMeta;
  if (reportMeta != null) {
    final reply = normalizeEnvelopePlainText(reportMeta.adminResponse);
    final body = reply.isNotEmpty
        ? 'Laporan ${reportMeta.reportId}: $reply'
        : 'Pembaruan moderasi Laporan ${reportMeta.reportId}';
    return EnvelopeBarSummary(
      title: kEnvelopeNotificationTitle,
      senderDisplayName: 'Admin Commensys',
      isSystemSender: true,
      categoryLabel: 'Admin Commensys',
      previewText: normalizeEnvelopePlainText(body),
      kind: EnvelopeNotificationKind.adminMessage,
    );
  }

  final recMeta = msg.recMeta;
  if (recMeta != null) {
    return EnvelopeBarSummary(
      title: kEnvelopeNotificationTitle,
      senderDisplayName: 'Commensys System',
      isSystemSender: true,
      categoryLabel: 'Commensys System',
      previewText: normalizeEnvelopePlainText(
        'Rekomendasi Event: ${recMeta.eventTitle} (${recMeta.matchPercent}%)',
      ),
      kind: EnvelopeNotificationKind.systemMessage,
    );
  }

  final compact = normalizeEnvelopePlainText(msg.text);
  if (msg.senderType == WidgetNotificationSenderType.system) {
    final rawName = msg.senderName.trim();
    final isAdminBroadcast = rawName.toLowerCase().contains('admin');
    return EnvelopeBarSummary(
      title: kEnvelopeNotificationTitle,
      senderDisplayName: rawName.isNotEmpty ? rawName : 'Commensys System',
      isSystemSender: true,
      categoryLabel: isAdminBroadcast ? 'Admin Commensys' : 'Commensys System',
      previewText: compact.isNotEmpty ? compact : 'Ada pesan terbaru dari Commensys System.',
      kind: isAdminBroadcast ? EnvelopeNotificationKind.adminMessage : EnvelopeNotificationKind.systemMessage,
    );
  }

  final userSender = normalizeVolunteerDisplayName(msg.senderName);
  return EnvelopeBarSummary(
    title: kEnvelopeNotificationTitle,
    senderDisplayName: userSender,
    isSystemSender: false,
    categoryLabel: 'Info Komunitas',
    previewText: compact.isNotEmpty ? compact : 'Ada pembaruan terbaru pada Envelope Anda.',
    kind: EnvelopeNotificationKind.communityBroadcast,
  );
}
