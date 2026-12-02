import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../services/profile_guard_middleware.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/biqoe_ui.dart';
import 'reviews_list_modal.dart';

typedef _UserMap = Map<String, dynamic>;

const Map<String, List<String>> kStampCatalog = {
  'explorer': ['🧭', 'Explorador'],
  'early_bird': ['🌅', 'Madrugador'],
  'host': ['🎤', 'Anfitrión'],
  'adventurer': ['🏔️', 'Aventurero'],
  'foodie': ['🍽️', 'Foodie'],
  'verified': ['✅', 'Verificado'],
};

class PublicProfileScreen extends StatelessWidget {
  final String userId;
  final String currentUserId;

  const PublicProfileScreen({
    super.key,
    required this.userId,
    required this.currentUserId,
  });

  bool get _isMe => userId.isNotEmpty && userId == currentUserId;

  @override
  Widget build(BuildContext context) {
    if (userId.isEmpty || userId == 'guest') {
      return Scaffold(
        backgroundColor: BiqoeColors.background,
        appBar: _appBar(context),
        body: EmptyState(
          emoji: '🔐',
          title: 'Inicia sesión',
          subtitle: 'Necesitas una cuenta para ver y editar tu perfil.',
          actionLabel: 'Iniciar sesión',
          onAction: () => context.go('/login'),
        ),
      );
    }

    return Scaffold(
      backgroundColor: BiqoeColors.background,
      appBar: _appBar(context),
      body: StreamBuilder<DocumentSnapshot<_UserMap>>(
        stream: FirebaseFirestore.instance
            .collection('usuarios')
            .doc(userId)
            .snapshots(),
        builder: (context, snap) {
          if (snap.hasError) {
            return const EmptyState(
                emoji: '😕',
                title: 'No pudimos cargar el perfil',
                subtitle: 'Inténtalo de nuevo en un momento.');
          }
          if (!snap.hasData) {
            return const Center(
                child: CircularProgressIndicator(color: BiqoeColors.primary));
          }
          if (!snap.data!.exists) {
            return const EmptyState(
                emoji: '🫥',
                title: 'Perfil no disponible',
                subtitle: 'Este usuario ya no existe.');
          }
          return _buildBody(context, snap.data!.data()!);
        },
      ),
    );
  }

  PreferredSizeWidget _appBar(BuildContext context) {
    return AppBar(
      backgroundColor: BiqoeColors.background,
      elevation: 0,
      scrolledUnderElevation: 0,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back, color: BiqoeColors.primary),
        onPressed: () => context.canPop() ? context.pop() : context.go('/'),
      ),
      actions: _isMe
          ? [
              IconButton(
                tooltip: 'Editar perfil',
                icon:
                    const Icon(Icons.edit_outlined, color: BiqoeColors.primary),
                onPressed: () => context.push('/profile/edit'),
              ),
              IconButton(
                tooltip: 'Configuración',
                icon: const Icon(Icons.settings_outlined,
                    color: BiqoeColors.primary),
                onPressed: () => context.push('/settings'),
              ),
              const SizedBox(width: 6),
            ]
          : null,
    );
  }

  Widget _buildBody(BuildContext context, _UserMap data) {
    final photos = userPhotos(data);
    final mainPhoto = userPhoto(data);
    final name = userFullName(data);
    final age = calculateAge(toDateTime(data['birthDate']));
    final bio = (data['bio'] ?? '').toString().trim();
    final rep = userReputation(data);
    final stamps =
        (data['stamps'] as List?)?.map((e) => e.toString()).toList() ??
            const <String>[];
    final extraPhotos =
        photos.length > 1 ? photos.skip(1).take(2).toList() : <String>[];
    final status = ProfileGuardMiddleware.statusFromData(data);

    final String faceStatus = userFaceStatus(data);
    final bool faceVerified = faceStatus == kFaceStatusVerified;
    final bool facePending = faceStatus == kFaceStatusPendingManual;
    final bool fullyComplete = status.isComplete && faceVerified;

    final int positives = rep['positivas'] ?? 0;
    final int negatives = rep['negativas'] ?? 0;
    final int verified = rep['verificadas'] ?? 0;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 50),
          children: [
            // ---------- Foto principal + pill de edad ----------
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.bottomCenter,
                  children: [
                    AspectRatio(
                      aspectRatio: 4 / 5,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(34),
                          boxShadow: kSoftShadow,
                          color: BiqoeColors.softBlue,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: mainPhoto.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: mainPhoto,
                                fit: BoxFit.cover,
                                errorWidget: (c, u, e) =>
                                    _PhotoPlaceholder(name: name),
                              )
                            : _PhotoPlaceholder(name: name),
                      ),
                    ),
                    if (age != null)
                      Positioned(
                        bottom: -17,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 22, vertical: 9),
                          decoration: BoxDecoration(
                            color: BiqoeColors.primary,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: Colors.white, width: 3),
                            boxShadow: kSoftShadow,
                          ),
                          child: Text('$age años',
                              style: GoogleFonts.poppins(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SizedBox(height: age != null ? 34 : 20),

            // ---------- Nombre + badge de identidad verificada ----------
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      publicDisplayName(name),
                      style: GoogleFonts.poppins(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                          color: BiqoeColors.primary),
                    ),
                  ),
                  if (faceVerified) ...[
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.verified_rounded,
                      color: BiqoeColors.primary,
                      size: 22,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),

            // ---------- Trust Card minimalista ----------
            Container(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(26),
                boxShadow: kSoftShadow,
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _TrustColumn(
                        icon: Icons.thumb_up_rounded,
                        value: positives,
                        label: 'Positivas',
                        color: BiqoeColors.success,
                      ),
                    ),
                    _divider(),
                    Expanded(
                      child: _TrustColumn(
                        icon: Icons.thumb_down_rounded,
                        value: negatives,
                        label: 'Negativas',
                        color: BiqoeColors.danger,
                        onTap: negatives > 0
                            ? () => showReviewsListModal(context, userId)
                            : null,
                        showActionHint: negatives > 0,
                      ),
                    ),
                    _divider(),
                    Expanded(
                      child: _TrustColumn(
                        icon: Icons.verified_rounded,
                        value: verified,
                        label: 'Verificados',
                        color: BiqoeColors.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ---------- Aviso de perfil incompleto / revisión facial (solo dueño) ----------
            if (_isMe && !fullyComplete) ...[
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: BiqoeColors.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.8),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        facePending
                            ? Icons.hourglass_top_rounded
                            : Icons.face_retouching_natural_rounded,
                        color: BiqoeColors.primary,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        facePending
                            ? 'Tu verificación facial está siendo revisada por el equipo de Biqoe.'
                            : 'Completa tu perfil (3 fotos, verificación facial, edad y bio) para unirte y crear planes.',
                        style: GoogleFonts.poppins(
                            fontSize: 12.5,
                            height: 1.45,
                            color: BiqoeColors.primary),
                      ),
                    ),
                    if (!facePending)
                      TextButton(
                        onPressed: () => context.push('/profile/edit'),
                        child: Text('Completar',
                            style: GoogleFonts.poppins(
                                fontWeight: FontWeight.bold,
                                color: BiqoeColors.primary)),
                      ),
                  ],
                ),
              ),
            ],

            // ---------- Bio ----------
            const SizedBox(height: 22),
            _SectionCard(
              title: 'Sobre mí',
              child: bio.isEmpty
                  ? Text(
                      _isMe
                          ? 'Aún no has escrito tu bio. ¡Cuéntale al grupo quién eres!'
                          : 'Este viajero aún no ha escrito su bio.',
                      style: GoogleFonts.poppins(
                          fontSize: 13.5, color: Colors.grey[500], height: 1.5),
                    )
                  : Text(bio,
                      style: GoogleFonts.poppins(
                          fontSize: 14, height: 1.6, color: BiqoeColors.text)),
            ),

            // ---------- Galería extra ----------
            if (extraPhotos.isNotEmpty) ...[
              const SizedBox(height: 18),
              Row(
                children: [
                  for (int i = 0; i < 2; i++) ...[
                    if (i > 0) const SizedBox(width: 14),
                    Expanded(
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: i < extraPhotos.length
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(24),
                                child: CachedNetworkImage(
                                  imageUrl: extraPhotos[i],
                                  fit: BoxFit.cover,
                                  errorWidget: (c, u, e) =>
                                      Container(color: Colors.grey[200]),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ],
              ),
            ],

            // ---------- Stamps ----------
            const SizedBox(height: 18),
            _SectionCard(
              title: 'Insignias',
              child: stamps.isEmpty
                  ? Text(
                      _isMe
                          ? 'Aún no tienes insignias. Participa en eventos y planes para ganarlas.'
                          : 'Sin insignias todavía.',
                      style: GoogleFonts.poppins(
                          fontSize: 13.5, color: Colors.grey[500]),
                    )
                  : Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final id in stamps)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 9),
                            decoration: BoxDecoration(
                              color: BiqoeColors.softBlue,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(kStampCatalog[id]?[0] ?? '🏅',
                                    style: const TextStyle(fontSize: 18)),
                                const SizedBox(width: 6),
                                Text(kStampCatalog[id]?[1] ?? id,
                                    style: GoogleFonts.poppins(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: BiqoeColors.primary)),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),

            // ---------- Atajo a Guardados + QR (solo el dueño) ----------
            if (_isMe) ...[
              const SizedBox(height: 18),
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () => context.push('/saved'),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        const Icon(Icons.favorite_border_rounded,
                            color: BiqoeColors.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text('Mis guardados',
                              style: GoogleFonts.poppins(
                                  fontWeight: FontWeight.w600,
                                  color: BiqoeColors.primary)),
                        ),
                        const Icon(Icons.chevron_right_rounded,
                            color: BiqoeColors.primary),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              _SectionCard(
                title: 'Mi código QR',
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: QrImageView(
                      data: userId,
                      version: QrVersions.auto,
                      size: 170,
                      eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square,
                          color: BiqoeColors.primary),
                      dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: BiqoeColors.primary),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _divider() => VerticalDivider(
      width: 1,
      thickness: 1,
      color: Colors.grey.shade200,
      indent: 8,
      endIndent: 8);
}

class _PhotoPlaceholder extends StatelessWidget {
  final String? name;
  const _PhotoPlaceholder({this.name});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: BiqoeColors.softBlue,
      alignment: Alignment.center,
      child: Text(
        initialOf(name),
        style: GoogleFonts.poppins(
            fontSize: 96,
            fontWeight: FontWeight.bold,
            color: BiqoeColors.primary.withValues(alpha: 0.35)),
      ),
    );
  }
}

class _TrustColumn extends StatelessWidget {
  final IconData icon;
  final int value;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool showActionHint;

  const _TrustColumn({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
    this.onTap,
    this.showActionHint = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: color, size: 19),
              ),
              const SizedBox(height: 8),
              Text(
                '$value',
                style: GoogleFonts.poppins(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                  color: BiqoeColors.primary,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.poppins(
                  fontSize: 11.5,
                  color: Colors.grey[600],
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (showActionHint) ...[
                const SizedBox(height: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Ver',
                        style: GoogleFonts.poppins(
                          color: color,
                          fontWeight: FontWeight.w600,
                          fontSize: 10.5,
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 13, color: color),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;
  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: kSoftShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: GoogleFonts.poppins(
                  fontWeight: FontWeight.bold,
                  fontSize: 15.5,
                  color: BiqoeColors.primary)),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}
