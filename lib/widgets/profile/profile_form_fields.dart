import 'package:flutter/material.dart';

import '../../theme/app_tokens.dart';
import 'civic_profile_input_decoration.dart';
import 'profile_motion.dart';
import 'sections/profile_profession_interest_fields.dart';
import 'sections/profile_social_media_fields.dart';

/// Edit Profile form inputs: Display Name, Minat / Deskripsi, and optional Social Media links.
class ProfileFormFields extends StatelessWidget {
  final TextEditingController displayNameController, interestController;
  final TextEditingController? phoneController, linkedinController, instagramController, facebookController;
  final String immutableProfession;
  final bool isSaving;
  final String? profileError;
  final VoidCallback onFieldChanged, onSave;

  const ProfileFormFields({
    super.key,
    required this.displayNameController,
    this.phoneController,
    this.linkedinController,
    this.instagramController,
    this.facebookController,
    this.immutableProfession = '',
    required this.interestController,
    required this.isSaving,
    required this.profileError,
    required this.onFieldChanged,
    required this.onSave,
  });

  static const _label = TextStyle(color: AppTokens.navyCanvasTop, fontSize: 12, fontWeight: FontWeight.w700);

  @override
  Widget build(BuildContext context) {
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Display Name', style: _label),
          const SizedBox(height: 4),
          TextField(
            key: const Key('edit_profile_display_name'),
            controller: displayNameController,
            maxLength: 50,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.name],
            style: const TextStyle(color: AppTokens.navyCanvasTop, fontSize: 13),
            decoration: civicProfileInputDecoration('Nama tampilan').copyWith(counterText: ''),
            onChanged: (_) => onFieldChanged(),
          ),
          const SizedBox(height: 10),
          ProfileProfessionInterestFields(
            interestController: interestController,
            immutableProfession: immutableProfession,
            onFieldChanged: onFieldChanged,
          ),
          if (linkedinController != null && instagramController != null && facebookController != null)
            ProfileSocialMediaFields(
              linkedinController: linkedinController!,
              instagramController: instagramController!,
              facebookController: facebookController!,
              onFieldChanged: onFieldChanged,
            ),
          if (profileError != null)
            Semantics(
              liveRegion: true,
              container: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(profileError!, style: const TextStyle(color: Color(0xFFB42318), fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: ProfilePressFeedback(
              child: FilledButton(
                key: const Key('edit_profile_save_btn'),
                onPressed: isSaving ? null : onSave,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTokens.royalBlueAccent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(112, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
                child: isSaving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Save', style: TextStyle(fontFamily: 'Arial', fontWeight: FontWeight.w700, fontSize: 13.5)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
