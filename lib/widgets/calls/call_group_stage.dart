import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/calls/call_models.dart';
import '../../services/calls/call_rtc_engine.dart';
import '../auth/widgets/commensys_canvas_backdrop.dart';
import 'call_group_tile.dart';

/// Zoom-style paginated multi-participant call stage: max 4 tiles per frame,
/// responsive across phone/tablet/desktop/emulator, with dimmed boundary arrows.
class CallGroupStage extends StatefulWidget {
  static const int kMaxTilesPerPage = 4;

  final List<CallGroupMember> members;
  final CallMediaMode mediaMode;
  final CallRtcEngine rtc;
  final bool isLocalCamEnabled;
  final bool isLocalMuted;
  final VoidCallback? onFlipCamera;
  final int flipCount;

  const CallGroupStage({
    super.key,
    required this.members,
    required this.mediaMode,
    required this.rtc,
    required this.isLocalCamEnabled,
    required this.isLocalMuted,
    this.onFlipCamera,
    this.flipCount = 0,
  });

  @override
  State<CallGroupStage> createState() => _CallGroupStageState();
}

class _CallGroupStageState extends State<CallGroupStage> {
  final PageController _pageCtrl = PageController();
  int _pageIndex = 0;

  int get _totalPages => math.max(1, (widget.members.length / CallGroupStage.kMaxTilesPerPage).ceil());

  @override
  void didUpdateWidget(covariant CallGroupStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final maxIdx = _totalPages - 1;
    if (_pageIndex > maxIdx) {
      _pageIndex = maxIdx;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageCtrl.hasClients) _pageCtrl.jumpToPage(maxIdx);
      });
    }
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  void _goToPage(int next) {
    final target = next.clamp(0, _totalPages - 1);
    if (target == _pageIndex) return;
    setState(() => _pageIndex = target);
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!_pageCtrl.hasClients) return;
    if (disableAnim) {
      _pageCtrl.jumpToPage(target);
    } else {
      _pageCtrl.animateToPage(target, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    }
  }

  Widget _tile(CallGroupMember m, double width) => CallGroupTile(
        member: m,
        mediaMode: widget.mediaMode,
        rtc: widget.rtc,
        tileWidth: width,
        isLocalCamEnabled: widget.isLocalCamEnabled,
        isLocalMuted: widget.isLocalMuted,
        onFlipCamera: widget.onFlipCamera,
        flipCount: widget.flipCount,
      );

  Widget _buildGridContent(List<CallGroupMember> slice, BoxConstraints box, bool isWide, double gap) {
    final contentWidth = math.min(box.maxWidth, 1120.0);
    final colW = (contentWidth - gap) / 2;
    if (slice.length == 1) {
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isWide ? 560 : contentWidth, maxHeight: box.maxHeight),
          child: _tile(slice[0], math.min(contentWidth, 560)),
        ),
      );
    }
    if (slice.length == 2) {
      if (isWide) {
        return Row(children: [Expanded(child: _tile(slice[0], colW)), SizedBox(width: gap), Expanded(child: _tile(slice[1], colW))]);
      }
      return Column(children: [Expanded(child: _tile(slice[0], contentWidth)), SizedBox(height: gap), Expanded(child: _tile(slice[1], contentWidth))]);
    }
    if (slice.length == 3) {
      final bottomW = isWide ? colW : contentWidth * 0.72;
      return Column(
        children: [
          Expanded(child: Row(children: [Expanded(child: _tile(slice[0], colW)), SizedBox(width: gap), Expanded(child: _tile(slice[1], colW))])),
          SizedBox(height: gap),
          Expanded(child: Center(child: SizedBox(width: bottomW, child: _tile(slice[2], bottomW)))),
        ],
      );
    }
    return Column(
      children: [
        Expanded(child: Row(children: [Expanded(child: _tile(slice[0], colW)), SizedBox(width: gap), Expanded(child: _tile(slice[1], colW))])),
        SizedBox(height: gap),
        Expanded(child: Row(children: [Expanded(child: _tile(slice[2], colW)), SizedBox(width: gap), Expanded(child: _tile(slice[3], colW))])),
      ],
    );
  }

  Widget _navArrow({
    required Key key,
    required IconData icon,
    required String tooltip,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.28,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: key,
              onTap: enabled ? onTap : null,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Icon(
                    icon,
                    color: Colors.white,
                    size: 32,
                    shadows: const [Shadow(color: Color(0x66000000), blurRadius: 6)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalPages = _totalPages;
    final hasPrev = _pageIndex > 0;
    final hasNext = _pageIndex < totalPages - 1;
    final pad = MediaQuery.paddingOf(context);
    return CommensysCanvasBackdrop(
      key: const Key('call_group_stage'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                0,
                pad.top + 82,
                0,
                pad.bottom + (totalPages > 1 ? 148 : 104),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 600;
                  final gap = isWide ? 12.0 : 8.0;
                  return PageView.builder(
                    key: const Key('call_group_page_view'),
                    controller: _pageCtrl,
                    itemCount: totalPages,
                    onPageChanged: (idx) => setState(() => _pageIndex = idx),
                    itemBuilder: (_, page) {
                      final start = page * CallGroupStage.kMaxTilesPerPage;
                      if (start >= widget.members.length) return const SizedBox.shrink();
                      final end = math.min(start + CallGroupStage.kMaxTilesPerPage, widget.members.length);
                      final slice = widget.members.sublist(start, end);
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1120),
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: isWide ? 24 : 12, vertical: 6),
                            child: _buildGridContent(slice, constraints, isWide, gap),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
          if (totalPages > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: pad.bottom + 94,
              child: Center(
                child: Row(
                  key: const Key('call_group_bottom_nav'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _navArrow(
                      key: const Key('call_group_prev_page_btn'),
                      icon: Icons.chevron_left_rounded,
                      tooltip: hasPrev ? 'Halaman peserta sebelumnya' : 'Sudah di halaman pertama',
                      enabled: hasPrev,
                      onTap: () => _goToPage(_pageIndex - 1),
                    ),
                    const SizedBox(width: 28),
                    _navArrow(
                      key: const Key('call_group_next_page_btn'),
                      icon: Icons.chevron_right_rounded,
                      tooltip: hasNext ? 'Halaman peserta berikutnya' : 'Sudah di halaman terakhir',
                      enabled: hasNext,
                      onTap: () => _goToPage(_pageIndex + 1),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
