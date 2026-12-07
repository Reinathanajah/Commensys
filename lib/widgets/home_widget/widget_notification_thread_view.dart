import 'package:flutter/material.dart';

import '../../services/notifications/widget_notification_models.dart';
import '../../services/notifications/widget_notification_thread_grouping.dart';
import 'widget_live_elapsed_row.dart';
import 'widget_notification_chat_bubble.dart';
import 'widget_notification_day_pill.dart';

/// Kalceria-inspired chronological notification thread with pinned day dividers, sleek scrollbar, & smart bottom scroll.
class WidgetNotificationThreadView extends StatefulWidget {
  final List<WidgetNotificationMessage> messages;

  const WidgetNotificationThreadView({super.key, required this.messages});

  @override
  State<WidgetNotificationThreadView> createState() => _WidgetNotificationThreadViewState();
}

class _WidgetNotificationThreadViewState extends State<WidgetNotificationThreadView> {
  final ScrollController _scrollCtrl = ScrollController();
  bool _showScrollToBottom = false;
  bool _initialScrolled = false;
  String _lastTailSignature = '';

  @override
  void initState() {
    super.initState();
    _lastTailSignature = _tailSignature(widget.messages);
    _scrollCtrl.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottomInitial());
  }

  @override
  void didUpdateWidget(covariant WidgetNotificationThreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSig = _tailSignature(widget.messages);
    if (nextSig != _lastTailSignature) {
      final wasNearBottom = _isNearBottom();
      _lastTailSignature = nextSig;
      if (wasNearBottom || !_initialScrolled) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom(animate: _initialScrolled));
      }
    }
  }

  String _tailSignature(List<WidgetNotificationMessage> items) =>
      items.isEmpty ? '0' : '${items.length}:${items.first.id}:${items.last.id}';

  bool _isNearBottom() =>
      !_scrollCtrl.hasClients || (_scrollCtrl.position.maxScrollExtent - _scrollCtrl.position.pixels) <= 90.0;

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final awayFromBottom = (_scrollCtrl.position.maxScrollExtent - _scrollCtrl.position.pixels) > 80.0;
    if (awayFromBottom != _showScrollToBottom && mounted) setState(() => _showScrollToBottom = awayFromBottom);
  }

  void _jumpToBottomInitial() {
    if (!mounted || !_scrollCtrl.hasClients) return;
    _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
    _initialScrolled = true;
    _onScroll();
  }

  void _scrollToBottom({bool animate = true}) {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final target = _scrollCtrl.position.maxScrollExtent;
    final disableMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!animate || disableMotion) { _scrollCtrl.jumpTo(target); return; }
    _scrollCtrl.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  @override
  void dispose() { _scrollCtrl..removeListener(_onScroll)..dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final sections = groupWidgetNotificationsByDay(widget.messages);
    final terminalIncidentIds = collectTerminalIncidentIds(widget.messages);
    return Stack(
      children: [
        ScrollbarTheme(
          data: ScrollbarThemeData(
            thickness: const WidgetStatePropertyAll(5.0),
            radius: const Radius.circular(9999),
            thumbColor: WidgetStateProperty.all(const Color(0x70DBEAFE)),
            trackColor: WidgetStateProperty.all(Colors.transparent),
          ),
          child: Scrollbar(
            controller: _scrollCtrl,
            thumbVisibility: true,
            child: CustomScrollView(
              key: const Key('widget_notification_list'),
              controller: _scrollCtrl,
              slivers: [
                const SliverPadding(padding: EdgeInsets.only(top: 8)),
                for (final section in sections)
                  SliverMainAxisGroup(
                    slivers: [
                      PinnedHeaderSliver(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 2, bottom: 8),
                          child: Center(child: WidgetNotificationDayPill(dayKey: section.dayKey, label: section.label)),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        sliver: SliverList.builder(
                          itemCount: section.messages.length,
                          itemBuilder: (_, idx) {
                            final item = section.messages[idx];
                            final tid = item.incidentId.trim();
                            return WidgetNotificationChatBubble(
                              message: item,
                              eventFinished: tid.isNotEmpty && terminalIncidentIds.contains(tid),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                const SliverPadding(padding: EdgeInsets.only(bottom: 10)),
              ],
            ),
          ),
        ),
        if (_showScrollToBottom)
          Positioned(
            right: 12,
            bottom: 12,
            child: WidgetNotificationScrollBottomButton(onPressed: () => _scrollToBottom(animate: true)),
          ),
      ],
    );
  }
}
