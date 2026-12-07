import 'package:flutter/material.dart';

import '../screens/alerts_screen.dart';
import '../screens/map_screen.dart';
import '../screens/search_users/search_users_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/sos_screen.dart';
import '../services/coherence/in_app_event_banner_helper.dart';
import '../theme/app_tokens.dart';
import '../widgets/calls/call_overlay_host.dart';
import '../widgets/calls/call_page_exit_item.dart';
import 'app_shell_services.dart';
import 'app_shell_tab_transition.dart';

class AppShellReporterView extends StatefulWidget {
  final int index;
  final int quickSosTrigger, informEventTrigger;
  final ValueChanged<int> onTabSelected;
  final VoidCallback? onOpenPhoneDummyHome;
  final AppShellServices services;
  final VoidCallback onSignOut;
  final VoidCallback? onSettingsSignedOut;
  final ValueNotifier<ResolvedTicketSpotlightRequest?>? alertsSpotlight;

  const AppShellReporterView({
    super.key, required this.index, this.quickSosTrigger = 0, this.informEventTrigger = 0,
    required this.onTabSelected, this.onOpenPhoneDummyHome, required this.services,
    required this.onSignOut, this.onSettingsSignedOut, this.alertsSpotlight,
  });

  @override
  State<AppShellReporterView> createState() => _AppShellReporterViewState();
}

class _AppShellReporterViewState extends State<AppShellReporterView> {
  static const _navSpecs = <(IconData, String)>[
    (Icons.map_rounded, 'Peta'),
    (Icons.receipt_rounded, 'Laporan'),
    (Icons.home_rounded, 'SOS'),
    (Icons.search_rounded, 'Search Users'),
    (Icons.person_rounded, 'Settings'),
  ];
  late final Set<int> _visited = <int>{widget.index.clamp(0, 4)};

  @override
  void didUpdateWidget(covariant AppShellReporterView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visited.add(widget.index.clamp(0, 4));
  }

  Widget _buildTab(int i) {
    if (!_visited.contains(i)) return const SizedBox.shrink();
    final s = widget.services;
    return switch (i) {
      0 => MapScreen(location: s.location, liveLocation: s.liveLocation, coherence: s.coherence, responderTracker: s.responderTracker, api: s.api, authSession: s.authSession, audioPlayer: s.audioPlayer, relations: s.relations),
      1 => AlertsScreen(api: s.api, socket: s.socket, coherence: s.coherence, authSession: s.authSession, audioPlayer: s.audioPlayer, offlineQueue: s.offlineQueue, responderTracker: s.responderTracker, relations: s.relations, spotlightRequest: widget.alertsSpotlight, onOpenMap: () => widget.onTabSelected(0)),
      2 => SosScreen(api: s.api, socket: s.socket, authSession: s.authSession, liveLocation: s.liveLocation, coherence: s.coherence, audioPlayer: s.audioPlayer, relations: s.relations, quickSosTrigger: widget.quickSosTrigger, informEventTrigger: widget.informEventTrigger, onSignOut: widget.onSignOut, onOpenHistory: () => widget.onTabSelected(1), onOpenMap: () => widget.onTabSelected(0)),
      3 => SearchUsersScreen(api: s.api, authSession: s.authSession, relations: s.relations),
      _ => SettingsScreen(location: s.location, authSession: s.authSession, api: s.api, socket: s.socket, offlineQueue: s.offlineQueue, onQueuedSynced: s.coherence.recordLocalIncident, onSignedOut: widget.onSettingsSignedOut, onOpenPhoneDummyHome: widget.onOpenPhoneDummyHome),
    };
  }

  @override
  Widget build(BuildContext context) {
    final idx = widget.index.clamp(0, 4), isDesktop = MediaQuery.sizeOf(context).width >= 1024;
    final pages = AppShellTabTransition(
      index: idx,
      child: IndexedStack(index: idx, children: [for (var i = 0; i < 5; i++) TickerMode(enabled: i == idx, child: _buildTab(i))]),
    );

    final scaffold = isDesktop
        ? Scaffold(
            body: Row(
              children: [
                CallPageExitItem(
                  direction: CallExitDirection.left,
                  order: 0,
                  child: NavigationRail(
                    selectedIndex: idx,
                    onDestinationSelected: widget.onTabSelected,
                    backgroundColor: AppTokens.navyCanvasTop,
                    indicatorColor: AppTokens.royalBlueAccent,
                    labelType: NavigationRailLabelType.all,
                    selectedIconTheme: const IconThemeData(color: Colors.white, size: 22),
                    unselectedIconTheme: const IconThemeData(color: Color(0xFFC7D8F4), size: 22),
                    selectedLabelTextStyle: const TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                    unselectedLabelTextStyle: const TextStyle(fontFamily: 'Arial', color: Color(0xFFC7D8F4), fontSize: 11, fontWeight: FontWeight.w500),
                    destinations: [
                      for (final (icon, label) in _navSpecs)
                        NavigationRailDestination(icon: Icon(icon), label: Text(label)),
                    ],
                    trailing: widget.onOpenPhoneDummyHome == null
                        ? null
                        : Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: IconButton(
                              key: const Key('rail_open_phone_dummy_btn'),
                              tooltip: 'Page HP Dummy & Widget',
                              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                              onPressed: widget.onOpenPhoneDummyHome,
                              icon: const Icon(Icons.widgets_rounded, color: Color(0xFFC7D8F4), size: 22),
                            ),
                          ),
                  ),
                ),
                const VerticalDivider(width: 1, thickness: 0.8, color: AppTokens.seaCanvasBottom),
                Expanded(child: pages),
              ],
            ),
          )
        : Scaffold(
            body: pages,
            bottomNavigationBar: CallPageExitItem(
              direction: CallExitDirection.down,
              order: 0,
              child: NavigationBarTheme(
                data: NavigationBarThemeData(
                  backgroundColor: Colors.white,
                  surfaceTintColor: Colors.white,
                  indicatorColor: Colors.transparent,
                  overlayColor: WidgetStateProperty.all(Colors.transparent),
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
                  height: 58,
                  iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
                    color: states.contains(WidgetState.selected) ? AppTokens.navyCanvasMid : Colors.black,
                    size: 24,
                  )),
                ),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(top: BorderSide(color: Color(0xFFE2E8F0), width: 0.8)),
                  ),
                  child: NavigationBar(
                    selectedIndex: idx,
                    onDestinationSelected: widget.onTabSelected,
                    labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
                    indicatorColor: Colors.transparent,
                    backgroundColor: Colors.white,
                    surfaceTintColor: Colors.white,
                    destinations: [
                      for (final (icon, label) in _navSpecs)
                        NavigationDestination(icon: Icon(icon), selectedIcon: Icon(icon), label: label, tooltip: label),
                    ],
                  ),
                ),
              ),
            ),
          );
    return PopScope(
      canPop: idx == 2,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && idx != 2) widget.onTabSelected(2);
      },
      child: CallOverlayHost(calls: widget.services.calls, child: scaffold),
    );
  }
}
