import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/review_service.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/biqoe_ui.dart';

typedef _ReviewMap = Map<String, dynamic>;

/// Ventana emergente con las reseñas negativas anónimas de un usuario.
Future<void> showReviewsListModal(BuildContext context, String userId) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ReviewsListDialog(userId: userId),
  );
}

class _ReviewsListDialog extends StatefulWidget {
  final String userId;
  const _ReviewsListDialog({required this.userId});

  @override
  State<_ReviewsListDialog> createState() => _ReviewsListDialogState();
}

class _ReviewsListDialogState extends State<_ReviewsListDialog> {
  late final Future<List<_ReviewMap>> _future =
      ReviewService().negativeReviews(widget.userId);

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 28),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 620),
        decoration: BoxDecoration(
          color: BiqoeColors.background,
          borderRadius: BorderRadius.circular(28),
          boxShadow: kSoftShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ---------- Cabecera ----------
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: BiqoeColors.danger.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.thumb_down_rounded,
                      color: BiqoeColors.danger,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Reseñas negativas',
                          style: GoogleFonts.poppins(
                            fontSize: 16.5,
                            fontWeight: FontWeight.bold,
                            color: BiqoeColors.primary,
                          ),
                        ),
                        Text(
                          'Comentarios anónimos de la comunidad',
                          style: GoogleFonts.poppins(
                            fontSize: 11.5,
                            color: Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: Colors.black54,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: Colors.grey.shade200),

            // ---------- Lista ordenada y anónima ----------
            Flexible(
              child: FutureBuilder<List<_ReviewMap>>(
                future: _future,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: EmptyState(
                        emoji: '😕',
                        title: 'No pudimos cargar las reseñas',
                        subtitle: 'Inténtalo de nuevo en un momento.',
                      ),
                    );
                  }
                  if (!snap.hasData) {
                    return const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: BiqoeColors.primary,
                        ),
                      ),
                    );
                  }

                  final list = List<_ReviewMap>.from(snap.data!)
                    ..sort((a, b) {
                      final da = toDateTime(a['createdAt']) ?? DateTime(2000);
                      final db = toDateTime(b['createdAt']) ?? DateTime(2000);
                      return db.compareTo(da); // Más recientes primero
                    });

                  if (list.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: EmptyState(
                        emoji: '✨',
                        title: 'Sin reseñas negativas',
                        subtitle: 'Este perfil no tiene reportes.',
                      ),
                    );
                  }

                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
                    shrinkWrap: true,
                    physics: const BouncingScrollPhysics(),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, i) {
                      final r = list[i];
                      final date = toDateTime(r['createdAt']);
                      final tag = (r['reasonTag'] ?? 'Reporte').toString();
                      final comment = (r['comment'] ?? '').toString().trim();

                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.grey.shade200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: BiqoeColors.danger
                                        .withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    tag,
                                    style: GoogleFonts.poppins(
                                      color: BiqoeColors.danger,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                if (date != null)
                                  Text(
                                    formatShortDate(date),
                                    style: GoogleFonts.poppins(
                                      fontSize: 11.5,
                                      color: Colors.grey[500],
                                    ),
                                  ),
                              ],
                            ),
                            if (comment.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                comment,
                                style: GoogleFonts.poppins(
                                  fontSize: 13.5,
                                  height: 1.55,
                                  color: BiqoeColors.text,
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
