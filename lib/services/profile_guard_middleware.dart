import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../utils/profile_utils.dart';
import '../widgets/biqoe_ui.dart';
import 'current_user_profile.dart';

typedef GuardMap = Map<String, dynamic>;

enum ProfileAction { joinPlan, createPlan, chat }

class ProfileStatus {
  final bool hasBio;
  final bool hasPhotos;
  final bool hasBirthDate;
  final bool isAdult;
  final bool isFaceVerified;
  final String faceStatus;

  const ProfileStatus({
    required this.hasBio,
    required this.hasPhotos,
    required this.hasBirthDate,
    required this.isAdult,
    required this.isFaceVerified,
    required this.faceStatus,
  });

  bool get isFacePendingManual => faceStatus == kFaceStatusPendingManual;
  bool get isFaceRejected => faceStatus == kFaceStatusRejected;

  bool get hasBasicFields => hasBio && hasPhotos && hasBirthDate && isAdult;

  bool get isComplete => hasBasicFields && isFaceVerified;
}

/// "Fricción inteligente": antes de crear/unirse a un plan o escribir en un
/// chat grupal exige perfil completo (3 fotos + verificación facial + edad + bio).
class ProfileGuardMiddleware {
  ProfileGuardMiddleware._();

  // Caché de usuarios ya aprobados (evita una lectura por cada mensaje).
  static final Set<String> _approved = {};

  static void invalidate(String uid) => _approved.remove(uid);

  static ProfileStatus statusFromData(GuardMap? d) {
    final bio = (d?['bio'] ?? '').toString().trim();
    final birth = toDateTime(d?['birthDate']);
    final age = calculateAge(birth);
    final faceStatus = userFaceStatus(d);
    final faceVerified = isUserFaceVerified(d);

    return ProfileStatus(
      hasBio: bio.isNotEmpty && countWords(bio) <= kMaxBioWords,
      hasPhotos: userPhotos(d).length >= kRequiredPhotos,
      hasBirthDate: birth != null,
      isAdult: birth == null ? true : (age ?? 0) >= kMinAge,
      isFaceVerified: faceVerified,
      faceStatus: faceStatus,
    );
  }

  /// Devuelve true si el usuario puede continuar. Si no, muestra el
  /// bottom sheet adecuado (login o completar perfil) y devuelve false.
  static Future<bool> checkProfile(
    BuildContext context,
    String userId, {
    ProfileAction action = ProfileAction.joinPlan,
  }) async {
    if (biqoeIsGuest() || userId.isEmpty || userId == 'guest') {
      await _showLoginSheet(context);
      return false;
    }
    if (_approved.contains(userId)) return true;

    GuardMap? data;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(userId)
          .get();
      data = doc.data();
    } catch (e) {
      debugPrint('ProfileGuard error: $e');
      // Si falla la red no bloqueamos de forma permanente: dejamos pasar
      // y las reglas de Firestore serán la última barrera.
      return true;
    }

    final status = statusFromData(data);
    if (status.isComplete) {
      _approved.add(userId);
      return true;
    }
    if (!context.mounted) return false;
    await _showIncompleteSheet(context, status, action);
    return false;
  }

  static String _actionText(ProfileAction a) {
    switch (a) {
      case ProfileAction.joinPlan:
        return 'unirte a este grupo';
      case ProfileAction.createPlan:
        return 'crear un plan';
      case ProfileAction.chat:
        return 'escribir en este grupo';
    }
  }

  static Future<void> _showLoginSheet(BuildContext context) {
    final router = GoRouter.of(context);
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: BiqoeColors.primary.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.lock_outline_rounded,
                  size: 30,
                  color: BiqoeColors.primary,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Inicia sesión para participar',
                textAlign: TextAlign.center,
                style: GoogleFonts.poppins(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                  color: BiqoeColors.primary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Necesitas una cuenta para crear planes, unirte a grupos y chatear.',
                textAlign: TextAlign.center,
                style: GoogleFonts.poppins(
                  color: Colors.grey[600],
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: BiqoeColors.primary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    router.go('/login');
                  },
                  child: Text(
                    'Iniciar sesión / Registrarme',
                    style: GoogleFonts.poppins(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Future<void> _showIncompleteSheet(
    BuildContext context,
    ProfileStatus status,
    ProfileAction action,
  ) {
    final router = GoRouter.of(context);
    final bool onlyWaitingManualReview =
        status.hasBasicFields && status.isFacePendingManual;

    Widget row({
      required bool done,
      required String label,
      IconData? customIcon,
      Color? customColor,
    }) {
      final IconData icon = customIcon ??
          (done ? Icons.check_circle_rounded : Icons.radio_button_unchecked);
      final Color color =
          customColor ?? (done ? BiqoeColors.success : Colors.grey.shade400);

      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.poppins(
                  fontSize: 13.5,
                  color: done ? Colors.grey[500] : BiqoeColors.text,
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
          ],
        ),
      );
    }

    String faceLabel;
    IconData? faceIcon;
    Color? faceColor;

    if (status.isFaceVerified) {
      faceLabel = 'Verificación facial';
    } else if (status.isFacePendingManual) {
      faceLabel = 'Verificación facial (en revisión por Biqoe)';
      faceIcon = Icons.hourglass_top_rounded;
      faceColor = BiqoeColors.accent;
    } else if (status.isFaceRejected) {
      faceLabel = 'Verificación facial rechazada (reintentar)';
      faceIcon = Icons.error_outline_rounded;
      faceColor = BiqoeColors.danger;
    } else {
      faceLabel = 'Verificación facial (selfie en vivo)';
    }

    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SheetHandle(),
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: (onlyWaitingManualReview
                            ? BiqoeColors.accent
                            : BiqoeColors.primary)
                        .withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    onlyWaitingManualReview
                        ? Icons.hourglass_top_rounded
                        : Icons.verified_user_outlined,
                    size: 30,
                    color: onlyWaitingManualReview
                        ? BiqoeColors.accent
                        : BiqoeColors.primary,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Center(
                child: Text(
                  onlyWaitingManualReview
                      ? 'Verificación en revisión'
                      : 'Completa tu perfil',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.poppins(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: BiqoeColors.primary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  onlyWaitingManualReview
                      ? 'El equipo de Biqoe está revisando tu foto. Apenas la aprobemos podrás ${_actionText(action)}.'
                      : 'Completa tus $kRequiredPhotos fotos, verificación facial, edad y bio para ${_actionText(action)}.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.poppins(
                    color: Colors.grey[600],
                    fontSize: 13.5,
                    height: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              row(
                done: status.hasPhotos,
                label: '$kRequiredPhotos fotos de perfil',
              ),
              row(
                done: status.isFaceVerified,
                label: faceLabel,
                customIcon: faceIcon,
                customColor: faceColor,
              ),
              row(
                done: status.hasBirthDate && status.isAdult,
                label: status.hasBirthDate && !status.isAdult
                    ? 'Debes tener $kMinAge años o más'
                    : 'Tu fecha de nacimiento (edad)',
              ),
              row(
                done: status.hasBio,
                label: 'Una bio (máx. $kMaxBioWords palabras)',
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: BiqoeColors.primary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    if (!onlyWaitingManualReview) {
                      router.push('/profile/edit');
                    }
                  },
                  child: Text(
                    onlyWaitingManualReview
                        ? 'Entendido'
                        : 'Completar mi perfil',
                    style: GoogleFonts.poppins(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
