class TestAccountPreset {
  final String label;
  final String username;
  final String password;
  final String phone;
  final String email;
  final String role;

  const TestAccountPreset({
    required this.label,
    required this.username,
    required this.password,
    required this.phone,
    required this.email,
    required this.role,
  });

  bool get isConfigured => username.isNotEmpty && password.isNotEmpty;

  static const reporter = TestAccountPreset(
    label: 'Pelapor',
    username: String.fromEnvironment('SEED_REPORTER_USERNAME', defaultValue: ''),
    password: String.fromEnvironment('SEED_REPORTER_PASSWORD', defaultValue: ''),
    phone: String.fromEnvironment('SEED_REPORTER_PHONE', defaultValue: ''),
    email: String.fromEnvironment('SEED_REPORTER_EMAIL', defaultValue: ''),
    role: 'reporter',
  );

  static const volunteer = TestAccountPreset(
    label: 'Relawan',
    username: String.fromEnvironment('SEED_VOLUNTEER_USERNAME', defaultValue: ''),
    password: String.fromEnvironment('SEED_VOLUNTEER_PASSWORD', defaultValue: ''),
    phone: String.fromEnvironment('SEED_VOLUNTEER_PHONE', defaultValue: ''),
    email: String.fromEnvironment('SEED_VOLUNTEER_EMAIL', defaultValue: ''),
    role: 'volunteer',
  );

  static const admin = TestAccountPreset(
    label: 'Admin',
    username: String.fromEnvironment('SEED_ADMIN_DISPLAY_NAME'),
    password: String.fromEnvironment('SEED_ADMIN_PASSWORD'),
    phone: '',
    email: '',
    role: 'admin',
  );

  static List<TestAccountPreset> get configuredPresets =>
      [reporter, volunteer].where((preset) => preset.isConfigured).toList(growable: false);
}
