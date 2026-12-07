import '../auth/auth_input_security.dart';

const List<String> kDefaultSurveyProfessions = [
  'Dokter',
  'Perawat / Medis',
  'Pemadam / SAR',
  'Teknisi Listrik / Sipil',
  'Keamanan / Satpam',
  'Psikolog / Konselor',
  'Relawan Umum',
];

String? validateSurveyProfession(String raw) {
  final clean = raw.trim();
  if (clean.length < 2) return 'Isi atau pilih profesi Anda minimal 2 karakter.';
  if (AuthInputSecurity.hasUnsafePayload(clean)) return 'Input profesi mengandung karakter tidak aman.';
  return null;
}

String? validateSurveyFull({required String profession, required String interestText}) {
  if (profession.trim().length < 2) return 'Profesi minimal 2 karakter.';
  if (interestText.trim().length < 4) return 'Ceritakan minat bantuan Anda minimal 4 karakter.';
  if (AuthInputSecurity.hasUnsafePayload(profession) || AuthInputSecurity.hasUnsafePayload(interestText)) {
    return 'Input survey mengandung karakter yang dilarang.';
  }
  return null;
}

List<String> detectLocalSurveyLabels(String profession, String interestText) {
  final text = '${profession.toLowerCase()} ${interestText.toLowerCase()}';
  final labels = <String>[];
  if (RegExp(r'dokter|perawat|medis|sakit|pnyakit|kaki|luka|pingsan|napas|jantung|obat|cedera|keseleo').hasMatch(text)) {
    labels.add('Medis & Kesehatan');
  }
  if (RegExp(r'damkar|padam|api|asap|bakar|korslet|gas|lpg').hasMatch(text)) {
    labels.add('Kebakaran & Listrik');
  }
  if (RegExp(r'sar|evakuasi|celaka|tabrak|jatuh|tandu|ambulans').hasMatch(text)) {
    labels.add('Kecelakaan & Evakuasi');
  }
  if (RegExp(r'teknisi|elektro|sipil|listrik|pipa|bocor|banjir|lift|pohon|jalan').hasMatch(text)) {
    labels.add('Fasilitas & Utilitas');
  }
  if (RegExp(r'satpam|sekuriti|aman|polisi|patroli|curi|rampok|begal').hasMatch(text)) {
    labels.add('Keamanan Komunitas');
  }
  if (RegExp(r'psikolog|konselor|trauma|panik|cemas|mental').hasMatch(text)) {
    labels.add('Dukungan Psikososial');
  }
  return labels;
}
