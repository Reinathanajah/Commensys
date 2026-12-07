import 'package:flutter/material.dart';

import '../../models/incident.dart';
import '../../services/api/api_http_exception.dart';
import '../../services/api_client.dart';
import '../../services/app_config.dart';
import '../../services/app_error_logger.dart';
import '../../services/offline/offline_submission_queue.dart';
import '../../services/websocket_service.dart';
import '../../theme/app_tokens.dart';
import '../profile/civic_profile_input_decoration.dart';
import '../profile/profile_motion.dart';
import '../profile/profile_ui_kit.dart';
import 'backend_preset_chips.dart';

class BackendConnectionCard extends StatefulWidget {
  final ApiClient? api;
  final CoordinationSocket? socket;
  final OfflineSubmissionQueue? offlineQueue;
  final String? authorizationHeader, authToken, volunteerName;
  final void Function(Incident incident)? onQueuedSynced;

  const BackendConnectionCard({
    super.key, this.api, this.socket, this.offlineQueue,
    this.authorizationHeader, this.authToken, this.volunteerName, this.onQueuedSynced,
  });

  @override
  State<BackendConnectionCard> createState() => _BackendConnectionCardState();
}

class _BackendConnectionCardState extends State<BackendConnectionCard> {
  late final TextEditingController _urlController;
  String? _statusText;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: AppConfig.baseUrl);
  }

  void _syncConnectedServices() =>
      widget.socket?.connect(url: AppConfig.wsUrlFor(AppConfig.baseUrl));

  void _onProbeError(Object err, StackTrace st, [String? msg]) {
    recordHandledError('settings.backend_probe', err, st);
    if (mounted) {
      setState(() => _statusText = 'Gagal terhubung: ${msg ?? extractReadableApiError(err)}');
    }
  }

  Future<void> _saveAndProbe() async {
    setState(() { _checking = true; _statusText = null; });
    try {
      await AppConfig.saveBaseUrl(_urlController.text);
      _syncConnectedServices();
      final probeClient = widget.api ?? ApiClient(baseUrl: AppConfig.baseUrl);
      try {
        final health = await probeClient.fetchHealth();
        final db = await probeClient.fetchHealthDatabase();
        if (!mounted) return;
        setState(() => _statusText = 'Terhubung (${health['status'] ?? 'ok'}, DB: ${db['mode'] ?? db['status'] ?? 'ok'})');
      } finally {
        if (widget.api == null) probeClient.dispose();
      }
    } on ApiHttpException catch (err, st) { _onProbeError(err, st); }
    on Exception catch (err, st) { _onProbeError(err, st); }
    on ArgumentError catch (err, st) { _onProbeError(err, st, '$err'); }
    finally { if (mounted) setState(() => _checking = false); }
  }

  Future<void> _resetUrl() async {
    await AppConfig.resetBaseUrl();
    _urlController.text = AppConfig.baseUrl;
    _syncConnectedServices();
    if (mounted) setState(() => _statusText = 'Alamat dikembalikan ke default.');
  }

  @override
  void dispose() { _urlController.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final pendingCount = widget.offlineQueue?.pendingCount ?? 0;
    return ProfileStructuredCard(
      title: 'Server & Sinkronisasi',
      headerIcon: Icons.dns_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _urlController,
            style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13, fontWeight: FontWeight.w600),
            decoration: civicProfileInputDecoration('http://127.0.0.1:8000').copyWith(labelText: 'Alamat Server API'),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 8),
          BackendPresetChips(controller: _urlController, onSelected: (_) => setState(() {})),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ProfilePressFeedback(
                child: ProfileSolidActionPill(
                  icon: Icons.sync_rounded,
                  label: 'Simpan & Uji Koneksi',
                  onPressed: _checking ? null : _saveAndProbe,
                  backgroundColor: AppTokens.royalBlueAccent,
                ),
              ),
              ProfilePressFeedback(
                child: ProfileSolidActionPill(
                  icon: Icons.restart_alt_rounded,
                  label: 'Reset Default',
                  onPressed: _checking ? null : _resetUrl,
                  backgroundColor: AppTokens.navyCanvasMid,
                ),
              ),
              if (widget.offlineQueue != null && pendingCount > 0)
                ProfilePressFeedback(
                  child: ProfileSolidActionPill(
                    icon: Icons.upload_rounded,
                    label: 'Kirim Antrean ($pendingCount)',
                    onPressed: () => widget.offlineQueue!.flush(authorizationHeader: widget.authorizationHeader, onSynced: widget.onQueuedSynced),
                    backgroundColor: const Color(0xFF15803D),
                  ),
                ),
            ],
          ),
          if (_checking) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(color: AppTokens.royalBlueAccent, backgroundColor: AppTokens.badgeIceTint),
          ],
          if (_statusText != null) ...[
            const SizedBox(height: 8),
            Text(_statusText!, style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasMid, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ],
        ],
      ),
    );
  }
}
