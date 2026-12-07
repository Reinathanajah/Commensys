import 'package:flutter/material.dart';

import '../../../theme/app_tokens.dart';

class HomeSeeTicketBox extends StatefulWidget {
  final int count;
  const HomeSeeTicketBox({super.key, required this.count});

  @override
  State<HomeSeeTicketBox> createState() => _HomeSeeTicketBoxState();
}

class _HomeSeeTicketBoxState extends State<HomeSeeTicketBox> {
  int _prevCount = 0;

  @override
  void initState() {
    super.initState();
    _prevCount = widget.count;
  }

  @override
  void didUpdateWidget(covariant HomeSeeTicketBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.count != widget.count) _prevCount = oldWidget.count;
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final increasing = widget.count >= _prevCount;

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        key: const Key('home_see_ticket_box'),
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: AppTokens.surfaceIceTint, borderRadius: BorderRadius.circular(9)),
              child: const Icon(Icons.layers_rounded, size: 17, color: AppTokens.royalBlueAccent),
            ),
            const SizedBox(width: 9),
            const Text(
              'See Ticket',
              maxLines: 1,
              softWrap: false,
              style: TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 18, fontWeight: FontWeight.w800, height: 1.15),
            ),
            const SizedBox(width: 10),
            AnimatedSwitcher(
              duration: disableAnim ? Duration.zero : const Duration(milliseconds: 220),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(position: Tween<Offset>(begin: Offset(0, increasing ? 0.5 : -0.5), end: Offset.zero).animate(anim), child: child),
              ),
              child: Text(
                '${widget.count}',
                key: ValueKey(widget.count),
                style: const TextStyle(
                  fontFamily: 'Times New Roman',
                  fontFamilyFallback: ['Times New Roman', 'Georgia', 'serif'],
                  color: Colors.black,
                  fontSize: 21.6,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HomePileArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const HomePileArrowButton({super.key, required this.icon, required this.tooltip, this.onTap});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      style: IconButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.black,
        disabledBackgroundColor: Colors.transparent,
        disabledForegroundColor: Colors.black.withValues(alpha: 0.28),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(icon, size: 22),
    );
  }
}
