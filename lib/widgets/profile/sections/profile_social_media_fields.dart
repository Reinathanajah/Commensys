import 'package:flutter/material.dart';

import '../../../services/profile_validation.dart';
import '../../../services/social/social_link_validation.dart';
import '../../../theme/app_tokens.dart';
import '../civic_profile_input_decoration.dart';

/// Kalceria-inspired Edit Profile "Social Media" segment adapted to Commensys colors
/// for optional LinkedIn, Instagram, and Facebook verification links.
class ProfileSocialMediaFields extends StatefulWidget {
  final TextEditingController linkedinController;
  final TextEditingController instagramController;
  final TextEditingController facebookController;
  final VoidCallback onFieldChanged;

  const ProfileSocialMediaFields({
    super.key,
    required this.linkedinController,
    required this.instagramController,
    required this.facebookController,
    required this.onFieldChanged,
  });

  @override
  State<ProfileSocialMediaFields> createState() => _ProfileSocialMediaFieldsState();
}

class _ProfileSocialMediaFieldsState extends State<ProfileSocialMediaFields> {
  final FocusNode _liFocus = FocusNode();
  final FocusNode _igFocus = FocusNode();
  final FocusNode _fbFocus = FocusNode();

  @override
  void dispose() {
    _liFocus.dispose();
    _igFocus.dispose();
    _fbFocus.dispose();
    super.dispose();
  }

  Widget _buildRow({
    required String platformKey,
    required String label,
    required String assetPath,
    required String placeholder,
    required TextEditingController controller,
    required FocusNode focusNode,
    required ProfileFieldValidation Function(String) validator,
  }) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (_, val, __) {
        final hasValue = val.text.trim().isNotEmpty;
        final check = hasValue ? validator(val.text) : const ProfileFieldValidation(valid: true, normalized: '');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Image.asset(
                  assetPath,
                  width: 19,
                  height: 19,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontFamily: 'Arial',
                      color: AppTokens.navyCanvasTop,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (hasValue)
                  IconButton(
                    key: Key('edit_social_clear_$platformKey'),
                    tooltip: 'Hapus tautan $label',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                    onPressed: () {
                      controller.clear();
                      widget.onFieldChanged();
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                  )
                else
                  IconButton(
                    key: Key('edit_social_add_$platformKey'),
                    tooltip: 'Tambah tautan $label',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                    onPressed: () => focusNode.requestFocus(),
                    icon: const Icon(Icons.add_rounded, size: 19, color: AppTokens.royalBlueAccent),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            TextField(
              key: Key('edit_profile_$platformKey'),
              controller: controller,
              focusNode: focusNode,
              maxLength: 240,
              keyboardType: TextInputType.url,
              textInputAction: platformKey == 'facebook' ? TextInputAction.done : TextInputAction.next,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(color: AppTokens.navyCanvasTop, fontSize: 12.5),
              decoration: civicProfileInputDecoration(placeholder).copyWith(counterText: ''),
              onChanged: (_) => widget.onFieldChanged(),
            ),
            if (!check.valid && check.errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  check.errorMessage!,
                  style: const TextStyle(
                    fontFamily: 'Arial',
                    color: Color(0xFFB42318),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('edit_profile_social_media_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(color: AppTokens.badgeIceTint, height: 22),
        const Text(
          'Social Media',
          style: TextStyle(
            fontFamily: 'Arial',
            color: AppTokens.navyCanvasTop,
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'Opsional. Tautan profil aktif diverifikasi untuk menjaga keaslian akun.',
          style: TextStyle(
            fontFamily: 'Arial',
            color: Color(0xFF475569),
            fontSize: 11.5,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 10),
        _buildRow(
          platformKey: 'linkedin',
          label: 'LinkedIn',
          assetPath: 'assets/images/social_linkedin.png',
          placeholder: 'https://www.linkedin.com/in/username',
          controller: widget.linkedinController,
          focusNode: _liFocus,
          validator: validateLinkedInInput,
        ),
        const SizedBox(height: 10),
        _buildRow(
          platformKey: 'instagram',
          label: 'Instagram',
          assetPath: 'assets/images/social_instagram.png',
          placeholder: 'https://www.instagram.com/username',
          controller: widget.instagramController,
          focusNode: _igFocus,
          validator: validateInstagramInput,
        ),
        const SizedBox(height: 10),
        _buildRow(
          platformKey: 'facebook',
          label: 'Facebook',
          assetPath: 'assets/images/social_facebook.png',
          placeholder: 'https://www.facebook.com/username',
          controller: widget.facebookController,
          focusNode: _fbFocus,
          validator: validateFacebookInput,
        ),
      ],
    );
  }
}
