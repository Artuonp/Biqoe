import 'package:cloud_firestore/cloud_firestore.dart';

typedef ProfileMap = Map<String, dynamic>;

// ===========================================================================
// CONSTANTES DE NEGOCIO (cámbialas aquí y se aplican en toda la app)
// ===========================================================================
const int kMaxBioWords = 200;
const int kMinNegativeReviewWords = 50;
const int kMaxNegativeReviewWords = 300;
const int kRequiredPhotos = 3;

/// Verificación facial local
const int kMaxFaceVerificationAttempts = 3;
const double kFaceSimilarityThreshold = 0.60;
const String kFaceStatusUnverified = 'unverified';
const String kFaceStatusVerified = 'verified';
const String kFaceStatusPendingManual = 'pending_manual';
const String kFaceStatusRejected = 'rejected';

/// Edad mínima para usar la parte social. Pon 0 si no quieres restricción.
const int kMinAge = 18;

/// Valor por defecto de supportRank (el soporte lo baja a 1, 2, 3...).
const int kDefaultSupportRank = 99999;

/// Días tras la fecha del plan en los que el chat sigue activo.
const int kChatExpirationDays = 15;

// ===========================================================================
// TEXTO
// ===========================================================================

int countWords(String text) {
  final t = text.trim();
  if (t.isEmpty) return 0;
  return t.split(RegExp(r'\s+')).length;
}

/// "Juan Carlos Pérez" -> "Juan P."   |   "Juan" -> "Juan"
String publicDisplayName(String? full) {
  final parts = (full ?? '')
      .trim()
      .split(RegExp(r'\s+'))
      .where((e) => e.isNotEmpty)
      .toList();
  if (parts.isEmpty) return 'Viajero';
  if (parts.length == 1) return parts.first;
  return '${parts.first} ${parts.last[0].toUpperCase()}.';
}

String initialOf(String? name) {
  final n = (name ?? '').trim();
  return n.isEmpty ? '?' : n[0].toUpperCase();
}

// ===========================================================================
// DATOS DEL DOCUMENTO usuarios/{uid}
// ===========================================================================

String? userFullName(ProfileMap? d) {
  if (d == null) return null;
  final v = (d['name'] ?? d['nombre'])?.toString().trim();
  return (v == null || v.isEmpty) ? null : v;
}

List<String> userPhotos(ProfileMap? d) {
  final raw = d?['fotos'];
  if (raw is List) {
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList();
  }
  return const [];
}

/// Foto principal: fotos[0] -> imagen -> photoUrl... -> ''
String userPhoto(ProfileMap? d) {
  if (d == null) return '';
  final photos = userPhotos(d);
  if (photos.isNotEmpty) return photos.first;
  for (final key in const ['imagen', 'photoUrl', 'photoURL', 'profileImage']) {
    final v = d[key]?.toString().trim() ?? '';
    if (v.isNotEmpty) return v;
  }
  return '';
}

String userFaceStatus(ProfileMap? d) {
  if (d == null) return kFaceStatusUnverified;
  if (d['isFaceVerified'] == true) return kFaceStatusVerified;
  final raw = d['faceVerificationStatus']?.toString().trim() ?? '';
  if (raw.isEmpty) return kFaceStatusUnverified;
  return raw;
}

bool isUserFaceVerified(ProfileMap? d) =>
    userFaceStatus(d) == kFaceStatusVerified;

Map<String, int> userReputation(ProfileMap? d) {
  final rep = d?['reputation'];
  int read(Map m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is num) return v.toInt();
    }
    return 0;
  }

  if (rep is Map) {
    return {
      'positivas': read(rep, ['positivas', 'up']),
      'negativas': read(rep, ['negativas', 'down']),
      'verificadas': read(rep, ['verificadas', 'verified']),
    };
  }
  return {'positivas': 0, 'negativas': 0, 'verificadas': 0};
}

// ===========================================================================
// FECHAS
// ===========================================================================

DateTime? toDateTime(dynamic v) {
  if (v is Timestamp) return v.toDate();
  if (v is DateTime) return v;
  return null;
}

int? calculateAge(DateTime? birth, {DateTime? now}) {
  if (birth == null) return null;
  final n = now ?? DateTime.now();
  int age = n.year - birth.year;
  if (n.month < birth.month || (n.month == birth.month && n.day < birth.day)) {
    age--;
  }
  return age < 0 ? null : age;
}

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

const List<String> _weekdays = [
  'Lun',
  'Mar',
  'Mié',
  'Jue',
  'Vie',
  'Sáb',
  'Dom'
];
const List<String> _monthsShort = [
  'ene',
  'feb',
  'mar',
  'abr',
  'may',
  'jun',
  'jul',
  'ago',
  'sep',
  'oct',
  'nov',
  'dic'
];
const List<String> _monthsLong = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre'
];

String _two(int n) => n.toString().padLeft(2, '0');

String formatPlanDate(DateTime d) =>
    '${_weekdays[d.weekday - 1]} ${d.day} ${_monthsShort[d.month - 1]} · ${_two(d.hour)}:${_two(d.minute)}';

String formatDayLong(DateTime d) => '${d.day} de ${_monthsLong[d.month - 1]}';

String formatBirthDate(DateTime d) => '${formatDayLong(d)} de ${d.year}';

String formatShortDate(DateTime d) =>
    '${_two(d.day)}/${_two(d.month)}/${d.year}';

// ===========================================================================
// PLANES
// ===========================================================================

List<ProfileMap> previewProfiles(ProfileMap plan, {int max = 3}) {
  final members = (plan['members'] as List?)?.map((e) => e.toString()) ?? [];
  final profiles = plan['memberProfiles'];
  final out = <ProfileMap>[];
  for (final uid in members) {
    if (out.length >= max) break;
    ProfileMap p = {};
    if (profiles is Map && profiles[uid] is Map) {
      p = ProfileMap.from(profiles[uid] as Map);
    }
    out.add({'uid': uid, 'n': p['n'] ?? '', 'i': p['i'] ?? ''});
  }
  return out;
}

bool isPlanChatExpired(DateTime? planDate, {DateTime? now}) {
  if (planDate == null) return false;
  return (now ?? DateTime.now())
      .isAfter(planDate.add(const Duration(days: kChatExpirationDays)));
}
