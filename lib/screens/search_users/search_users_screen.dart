import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_error_logger.dart';
import '../../services/auth_session_service.dart';
import '../../services/relations/user_relations_controller.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/auth/widgets/commensys_canvas_backdrop.dart';
import '../../widgets/search_users/search_user_profile_modal.dart';
import '../../widgets/search_users/search_user_row_card.dart';
import '../../widgets/sos/home/ticket_pile/ticket_reporter_profile_data.dart';

/// Main App "Search Users" screen showing ONLY users the viewer genuinely encountered
/// via Commensys events (tapping See Profile / Volunteer Profile or answering/declining a call).
class SearchUsersScreen extends StatefulWidget {
  final ApiClient api;
  final AuthSessionService? authSession;
  final UserRelationsController? relations;

  const SearchUsersScreen({
    super.key,
    required this.api,
    this.authSession,
    this.relations,
  });

  @override
  State<SearchUsersScreen> createState() => _SearchUsersScreenState();
}

class _SearchUsersScreenState extends State<SearchUsersScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  Timer? _debounce;
  List<TicketReporterProfileData> _users = const <TicketReporterProfileData>[];
  bool _loading = true, _wasTabVisible = false;
  String? _error;
  int _reqSeq = 0;

  String get _auth => (widget.authSession?.currentSession?.authorizationHeader ?? '').trim();

  @override
  void initState() {
    super.initState();
    widget.relations?.addListener(_onRelationsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_fetchUsers());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isVisible = TickerMode.valuesOf(context).enabled;
    if (isVisible && !_wasTabVisible && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_fetchUsers());
      });
    }
    _wasTabVisible = isVisible;
  }

  @override
  void didUpdateWidget(covariant SearchUsersScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.relations != widget.relations) {
      oldWidget.relations?.removeListener(_onRelationsChanged);
      widget.relations?.addListener(_onRelationsChanged);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.relations?.removeListener(_onRelationsChanged);
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onRelationsChanged() {
    final rel = widget.relations;
    if (!mounted || rel == null) return;
    setState(() {
      _users = [for (final u in _users) applyRelationSnapshot(u, rel)];
    });
  }

  void _onQueryChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () {
      if (mounted) unawaited(_fetchUsers(query: value));
    });
  }

  Future<void> _fetchUsers({String? query}) async {
    final auth = _auth;
    if (auth.isEmpty) {
      if (mounted) setState(() { _users = const <TicketReporterProfileData>[]; _loading = false; _error = null; });
      return;
    }
    final seq = ++_reqSeq;
    final effectiveQuery = (query ?? _searchCtrl.text).trim();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.fetchEncounteredUsers(query: effectiveQuery, authorizationHeader: auth);
      if (!mounted || seq != _reqSeq) return;
      final rawItems = (res['items'] as List?) ?? const [];
      final parsed = [
        for (final item in rawItems)
          if (item is Map)
            TicketReporterProfileData.fromEncounterJson(
              Map<String, dynamic>.from(item),
              relations: widget.relations,
            ),
      ];
      setState(() {
        _users = parsed;
        _loading = false;
      });
    } on ApiHttpException catch (err) {
      recordHandledError('SearchUsers.fetch', err);
      if (mounted && seq == _reqSeq) {
        setState(() {
          _error = 'Unable to load users right now. Please try again.';
          _loading = false;
        });
      }
    } on Exception catch (err) {
      recordHandledError('SearchUsers.fetch', err);
      if (mounted && seq == _reqSeq) {
        setState(() {
          _error = 'Unable to load users right now. Please try again.';
          _loading = false;
        });
      }
    }
  }

  static bool _shouldAnimateSpinner(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final inTest = WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');
    return !disableAnim && !inTest;
  }

  Widget _buildSearchBar() {
    final hasQuery = _searchCtrl.text.trim().isNotEmpty;
    return Container(
      key: const Key('search_users_bar_box'),
      constraints: const BoxConstraints(minHeight: 50),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFCBD5E1), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x380A1938), offset: Offset(0, 6), blurRadius: 16, spreadRadius: 0),
          BoxShadow(color: Color(0x1E0A1938), offset: Offset(0, 2), blurRadius: 4, spreadRadius: 0),
        ],
      ),
      child: TextField(
        key: const Key('search_users_input'),
        controller: _searchCtrl,
        onChanged: _onQueryChanged,
        onSubmitted: (v) => unawaited(_fetchUsers(query: v)),
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF0F172A), fontSize: 14, fontWeight: FontWeight.w500),
        decoration: InputDecoration(
          hintText: 'Search by name or username',
          hintStyle: const TextStyle(fontFamily: 'Arial', color: Color(0xFF64748B), fontSize: 13.5, fontWeight: FontWeight.w400),
          filled: true,
          fillColor: Colors.transparent,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: AppTokens.royalBlueAccent, width: 1.6),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF475569), size: 22),
          suffixIcon: hasQuery
              ? IconButton(
                  key: const Key('search_users_clear_btn'),
                  tooltip: 'Clear search',
                  constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                  onPressed: () {
                    _searchCtrl.clear();
                    _onQueryChanged('');
                  },
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF475569), size: 20),
                )
              : null,
        ),
      ),
    );
  }

  Widget _centeredScrollable(Key key, Widget child) => LayoutBuilder(
    builder: (_, constraints) => SingleChildScrollView(
      key: key,
      physics: const AlwaysScrollableScrollPhysics(),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Center(
          child: Padding(padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20), child: child),
        ),
      ),
    ),
  );

  Widget _buildContent(BuildContext context) {
    if (_loading && _users.isEmpty) {
      return _centeredScrollable(
        const Key('search_users_loading_state'),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_shouldAnimateSpinner(context))
              const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white)),
            const SizedBox(height: 12),
            const Text('Loading users...', style: TextStyle(fontFamily: 'Arial', color: Color(0xFFCBD5E1), fontSize: 13)),
          ],
        ),
      );
    }
    if (_error != null) {
      return _centeredScrollable(
        const Key('search_users_error_state'),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFFECACA), fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            ElevatedButton(
              key: const Key('search_users_retry_btn'),
              onPressed: _fetchUsers,
              style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppTokens.navyCanvasTop, minimumSize: const Size(116, 44)),
              child: const Text('Try Again', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    }
    if (_users.isEmpty) {
      final hasQuery = _searchCtrl.text.trim().isNotEmpty;
      final emptyMsg = hasQuery
          ? 'No matching users found for your search.'
          : 'No users found yet. View a participant profile or respond to a call in an event to see them here.';
      return _centeredScrollable(
        const Key('search_users_empty_state'),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_rounded, size: 46, color: Color(0x99CBD5E1)),
            const SizedBox(height: 10),
            Text(
              emptyMsg,
              textAlign: TextAlign.center,
              style: const TextStyle(fontFamily: 'Arial', color: Color(0xFFCBD5E1), fontSize: 12.5, fontWeight: FontWeight.w400, height: 1.4),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _fetchUsers(),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ListView.separated(
          key: const Key('search_users_list'),
          controller: _scrollCtrl,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(top: 6, bottom: 24),
          itemCount: _users.length,
          separatorBuilder: (_, __) => Container(height: 1, color: const Color(0x2EFFFFFF)),
          itemBuilder: (ctx, i) {
            final user = _users[i];
            return SearchUserRowCard(
              user: user,
              onTap: () => showSearchUserProfileModal(
                ctx,
                initialProfile: user,
                api: widget.api,
                authSession: widget.authSession,
                relations: widget.relations,
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('search_users_screen'),
      backgroundColor: AppTokens.navyCanvasTop,
      body: CommensysCanvasBackdrop(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Search Users',
                      key: Key('search_users_title'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: 'Arial', color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Find people you have met in Commensys events.',
                      key: Key('search_users_subtitle'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: 'Arial', color: Color(0xFFE2E8F0), fontSize: 12.5, fontWeight: FontWeight.w400),
                    ),
                    const SizedBox(height: 18),
                    _buildSearchBar(),
                    const SizedBox(height: 12),
                    Expanded(child: _buildContent(context)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
