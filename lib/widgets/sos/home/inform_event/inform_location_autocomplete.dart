import 'package:flutter/material.dart';

import '../../../../theme/app_tokens.dart';
import '../../../map/resolved_location_helper.dart';
import '../../../profile/civic_profile_input_decoration.dart';
import 'inform_event_buffer_controller.dart';

/// Kalceria-aligned verified location input with live autocomplete dropdown and post-interaction notice.
class InformLocationAutocomplete extends StatelessWidget {
  final InformEventBufferController controller;

  const InformLocationAutocomplete({super.key, required this.controller});

  Widget _buildTrailingStatus() {
    if (controller.isLookingUpLocation) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppTokens.royalBlueAccent),
        ),
      );
    }
    if (controller.isLocationVerified && controller.locationController.text.trim().isNotEmpty) {
      return const Icon(Icons.check_circle_rounded, key: Key('inform_location_verified_icon'), size: 18, color: Color(0xFF15803D));
    }
    return const Icon(Icons.search_rounded, size: 18, color: Color(0xFF64748B));
  }

  Widget _buildDropdownItem(int index, ResolvedGeoPlace item) {
    final head = item.headline.isNotEmpty ? item.headline : item.formatted;
    final sub = item.subtitle.isNotEmpty
        ? item.subtitle
        : [item.city, item.province].where((s) => s.isNotEmpty).join(', ');
    return InkWell(
      key: Key('inform_location_option_$index'),
      onTap: () => controller.selectLocationSuggestion(item),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                head,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              if (sub.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Arial', color: Color(0xFF475569), fontSize: 11, fontWeight: FontWeight.w400),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = controller.locationController.text.trim();
    final showUnverifiedNotice = controller.hasTouchedLocation &&
        query.length >= 2 &&
        !controller.isLocationVerified &&
        !controller.isSearchingLocation &&
        (!controller.isLocationDropdownOpen || controller.locationSuggestions.isEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const Key('inform_location_input'),
          controller: controller.locationController,
          textInputAction: TextInputAction.search,
          autocorrect: false,
          onChanged: controller.onLocationQueryChanged,
          onTap: controller.onLocationFieldFocused,
          style: const TextStyle(fontFamily: 'Arial', color: AppTokens.navyCanvasTop, fontSize: 13, fontWeight: FontWeight.w400),
          decoration: civicProfileInputDecoration(
            'Contoh: Jl. Margonda Raya, Kec. Beji, Kota Depok',
            suffixIcon: _buildTrailingStatus(),
          ),
        ),
        if (showUnverifiedNotice) ...[
          const SizedBox(height: 4),
          const Text(
            'Lokasi belum terverifikasi. Pilih tempat dari daftar atau peta.',
            key: Key('inform_location_unverified_notice'),
            style: TextStyle(fontFamily: 'Arial', color: Color(0xFFB42318), fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
        if (controller.isLocationDropdownOpen && controller.locationSuggestions.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            key: const Key('inform_location_dropdown'),
            constraints: const BoxConstraints(maxHeight: 176),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTokens.controlBorder, width: 1.25),
              boxShadow: const [BoxShadow(color: Color(0x1F0A1938), blurRadius: 10, offset: Offset(0, 4))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ListView.separated(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: controller.locationSuggestions.length,
                separatorBuilder: (_, __) => const Divider(height: 1, thickness: 1, color: Color(0xFFE2E8F0)),
                itemBuilder: (_, idx) => _buildDropdownItem(idx, controller.locationSuggestions[idx]),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
