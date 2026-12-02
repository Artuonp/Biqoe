import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../utils/profile_utils.dart';
import '../../widgets/biqoe_ui.dart';

typedef _VerifyMap = Map<String, dynamic>;
typedef _VerifyDoc = QueryDocumentSnapshot<_VerifyMap>;
typedef _VerifySnap = QuerySnapshot<_VerifyMap>;

class FaceVerificationReviewScreen extends StatelessWidget {
  const FaceVerificationReviewScreen({super.key});

  Future<void> _decide(
    BuildContext context, {
    required String targetUserId,
    required bool approve,
  }) async {
    final adminId = FirebaseAuth.instance.currentUser?.uid ?? '';
    final batch = FirebaseFirestore.instance.batch();

    final reqRef = FirebaseFirestore.instance
        .collection('face_verifications')
        .doc(targetUserId);
    final userRef =
        FirebaseFirestore.instance.collection('usuarios').doc(targetUserId);

    batch.update(reqRef, {
      'status': approve ? 'approved' : 'rejected',
      'reviewedBy': adminId,
      'reviewedAt': FieldValue.serverTimestamp(),
    });

    batch.set(
      userRef,
      {
        'isFaceVerified': approve,
        'faceVerificationStatus':
            approve ? kFaceStatusVerified : kFaceStatusRejected,
        // Si se rechaza, reseteamos intentos para que cambie sus fotos y reintente
        'faceVerificationAttempts': 0,
        'faceVerificationUpdatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );

    await batch.commit();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            approve ? 'Usuario verificado ✅' : 'Verificación rechazada',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final stream = FirebaseFirestore.instance
        .collection('face_verifications')
        .where('status', isEqualTo: 'pending')
        .snapshots();

    return Scaffold(
      backgroundColor: BiqoeColors.background,
      appBar: AppBar(
        backgroundColor: BiqoeColors.background,
        elevation: 0,
        title: Text(
          'Verificaciones pendientes',
          style: GoogleFonts.poppins(
            color: BiqoeColors.primary,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
      ),
      body: StreamBuilder<_VerifySnap>(
        stream: stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return const EmptyState(
              emoji: '😕',
              title: 'Error cargando solicitudes',
              subtitle: 'Revisa tus permisos de administrador.',
            );
          }
          if (!snap.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: BiqoeColors.primary),
            );
          }

          final docs = List<_VerifyDoc>.from(snap.data!.docs);
          if (docs.isEmpty) {
            return const EmptyState(
              emoji: '✨',
              title: 'Todo al día',
              subtitle: 'No hay rostros pendientes por revisar.',
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            itemCount: docs.length,
            separatorBuilder: (_, __) => const SizedBox(height: 16),
            itemBuilder: (context, index) {
              final doc = docs[index];
              final _VerifyMap d = doc.data();
              final name = (d['userName'] ?? 'Usuario').toString();
              final selfie = (d['selfieUrl'] ?? '').toString();
              final photos = (d['profilePhotos'] as List?)
                      ?.map((e) => e.toString())
                      .where((e) => e.isNotEmpty)
                      .toList() ??
                  const <String>[];
              final sim =
                  ((d['lastSimilarity'] as num?)?.toDouble() ?? 0) * 100;

              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: kSoftShadow,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: GoogleFonts.poppins(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: BiqoeColors.primary,
                            ),
                          ),
                        ),
                        if (sim > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: BiqoeColors.softBlue,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              'IA: ${sim.toStringAsFixed(0)}%',
                              style: GoogleFonts.poppins(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: BiqoeColors.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Selfie en vivo vs. Fotos de perfil',
                      style: GoogleFonts.poppins(
                        fontSize: 12,
                        color: Colors.grey[600],
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 130,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _imgCard(selfie, 'Selfie', highlight: true),
                          for (int i = 0; i < photos.length; i++)
                            _imgCard(photos[i], 'Foto ${i + 1}'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: BiqoeColors.danger,
                              side: const BorderSide(color: BiqoeColors.danger),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            onPressed: () => _decide(
                              context,
                              targetUserId: doc.id,
                              approve: false,
                            ),
                            child: Text(
                              'Rechazar',
                              style: GoogleFonts.poppins(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: BiqoeColors.success,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            onPressed: () => _decide(
                              context,
                              targetUserId: doc.id,
                              approve: true,
                            ),
                            child: Text(
                              'Aprobar',
                              style: GoogleFonts.poppins(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _imgCard(String url, String label, {bool highlight = false}) {
    return Container(
      width: 100,
      margin: const EdgeInsets.only(right: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: highlight
            ? Border.all(color: BiqoeColors.accent, width: 2.5)
            : Border.all(color: Colors.grey.shade200),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (url.isNotEmpty)
            CachedNetworkImage(imageUrl: url, fit: BoxFit.cover)
          else
            Container(color: Colors.grey[200]),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: GoogleFonts.poppins(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
