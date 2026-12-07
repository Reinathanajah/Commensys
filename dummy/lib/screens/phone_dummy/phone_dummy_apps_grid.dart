import 'package:commencys/services/notifications/widget_notification_models.dart';
import 'package:flutter/material.dart';

class _DummyAppSpec {
  final String label;
  final IconData? icon;
  final Color bg;
  final bool isCommensys;

  const _DummyAppSpec({required this.label, this.icon, required this.bg, this.isCommensys = false});
}

/// Dummy Phone Applications grid strictly separated from Real Widget Code.
class PhoneDummyAppsGrid extends StatelessWidget {
  final VoidCallback onOpenCommensysApp;

  const PhoneDummyAppsGrid({super.key, required this.onOpenCommensysApp});

  static const List<_DummyAppSpec> _apps = [
    _DummyAppSpec(label: 'Commensys', bg: Color(0xFF0E295E), isCommensys: true),
    _DummyAppSpec(label: 'Telepon', icon: Icons.call_rounded, bg: Color(0xFF15803D)),
    _DummyAppSpec(label: 'Pesan', icon: Icons.sms_rounded, bg: Color(0xFF0284C7)),
    _DummyAppSpec(label: 'Kamera', icon: Icons.camera_alt_rounded, bg: Color(0xFF334155)),
    _DummyAppSpec(label: 'Galeri', icon: Icons.photo_library_rounded, bg: Color(0xFF7C3AED)),
    _DummyAppSpec(label: 'Kalender', icon: Icons.calendar_today_rounded, bg: Color(0xFFEA580C)),
    _DummyAppSpec(label: 'Catatan', icon: Icons.sticky_note_2_rounded, bg: Color(0xFFCA8A04)),
    _DummyAppSpec(label: 'Cuaca', icon: Icons.wb_sunny_rounded, bg: Color(0xFF2563EB)),
  ];

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      key: const Key('phone_dummy_apps_grid'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _apps.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 16,
        crossAxisSpacing: 12,
        childAspectRatio: 0.78,
      ),
      itemBuilder: (context, index) {
        final app = _apps[index];
        return Semantics(
          button: true,
          label: app.isCommensys ? 'Buka Aplikasi Commensys' : 'Aplikasi Dummy ${app.label}',
          child: InkWell(
            key: app.isCommensys ? const Key('phone_dummy_open_commensys_btn') : Key('phone_dummy_app_$index'),
            borderRadius: BorderRadius.circular(14),
            onTap: app.isCommensys
                ? onOpenCommensysApp
                : () {
                    ScaffoldMessenger.maybeOf(context)
                      ?..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          duration: const Duration(seconds: 1),
                          content: Text('${app.label} adalah aplikasi dummy layar HP.'),
                        ),
                      );
                  },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: app.bg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: app.isCommensys
                      ? Padding(
                          padding: const EdgeInsets.all(9),
                          child: Image.asset(
                            kCommensysSystemAvatarAsset,
                            width: 32,
                            height: 32,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(Icons.shield_rounded, color: Colors.white, size: 26),
                          ),
                        )
                      : Icon(app.icon, color: Colors.white, size: 25),
                ),
                const SizedBox(height: 6),
                Text(
                  app.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Arial',
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
