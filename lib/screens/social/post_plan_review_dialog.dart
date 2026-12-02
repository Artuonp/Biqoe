import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/review_service.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/avatar_stack.dart';
import '../../widgets/biqoe_ui.dart';

enum _PeerChoice { skip, positive, negative }

class _PeerDraft {
  _PeerChoice choice = _PeerChoice.skip;
  String? reasonTag;
  final TextEditingController commentCtrl = TextEditingController();

  void dispose() => commentCtrl.dispose();
}

/// Revisa si el usuario tiene planes pasados (+24h desde su fecha) pendientes de evaluar.
/// Si cerró con la "X" antes, volverá a aparecer cada vez que entre a la app
/// hasta que envíe las calificaciones o indique que no asistió.
Future<void> checkAndShowPendingPlanReviews(
  BuildContext context,
  String userId,
) async {
  if (userId.isEmpty || userId == 'guest') return;

  try {
    final snap = await FirebaseFirestore.instance
        .collection('social_plans')
        .where('members', arrayContains: userId)
        .get();

    final cutoff = DateTime.now().subtract(const Duration(hours: 24));

    for (final doc in snap.docs) {
      final data = doc.data();
      final planDate = toDateTime(data['date']);
      if (planDate == null || planDate.isAfter(cutoff)) continue;

      final completedBy =
          List<String>.from(data['reviewCompletedBy'] ?? const []);
      if (completedBy.contains(userId)) continue;

      final members = List<String>.from(data['members'] ?? const []);
      final otherMembers = members.where((m) => m != userId).toList();

      // Si el usuario estaba solo en el plan, lo marcamos como completado en silencio
      if (otherMembers.isEmpty) {
        await doc.reference.update({
          'reviewCompletedBy': FieldValue.arrayUnion([userId])
        });
        continue;
      }

      if (!context.mounted) return;

      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PostPlanReviewDialog(
          planId: doc.id,
          planData: data,
          currentUserId: userId,
        ),
      );

      // Mostramos máximo un modal por apertura para no abrumar
      break;
    }
  } catch (e) {
    debugPrint('Error buscando reseñas pendientes: $e');
  }
}

class PostPlanReviewDialog extends StatefulWidget {
  final String planId;
  final Map<String, dynamic> planData;
  final String currentUserId;

  const PostPlanReviewDialog({
    super.key,
    required this.planId,
    required this.planData,
    required this.currentUserId,
  });

  @override
  State<PostPlanReviewDialog> createState() => _PostPlanReviewDialogState();
}

class _PostPlanReviewDialogState extends State<PostPlanReviewDialog> {
  static const List<String> _tags = [
    'No asistió',
    'Comportamiento inadecuado',
    'Spam',
    'Otro',
  ];

  late final List<String> _peers;
  late final Map<String, dynamic> _profiles;
  final Map<String, _PeerDraft> _drafts = {};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final members = List<String>.from(widget.planData['members'] ?? const []);
    _peers = members.where((id) => id != widget.currentUserId).toList();
    _profiles = widget.planData['memberProfiles'] is Map
        ? Map<String, dynamic>.from(widget.planData['memberProfiles'] as Map)
        : <String, dynamic>{};

    for (final uid in _peers) {
      final draft = _PeerDraft();
      draft.commentCtrl.addListener(() {
        if (mounted) setState(() {});
      });
      _drafts[uid] = draft;
    }
  }

  @override
  void dispose() {
    for (final d in _drafts.values) {
      d.dispose();
    }
    super.dispose();
  }

  String _peerName(String uid) {
    final p = _profiles[uid];
    if (p is Map && p['n'] != null && p['n'].toString().trim().isNotEmpty) {
      return publicDisplayName(p['n'].toString());
    }
    return 'Participante';
  }

  String _peerImage(String uid) {
    final p = _profiles[uid];
    if (p is Map && p['i'] != null) {
      return p['i'].toString();
    }
    return '';
  }

  String? _validateDraft(_PeerDraft d) {
    if (d.choice != _PeerChoice.negative) return null;
    if (d.reasonTag == null || d.reasonTag!.isEmpty) {
      return 'Selecciona un motivo';
    }
    final words = countWords(d.commentCtrl.text);
    if (words < 50) {
      return 'Mínimo 50 palabras para justificar (llevas $words)';
    }
    if (words > 300) {
      return 'Máximo 300 palabras (llevas $words)';
    }
    return null;
  }

  bool get _isFormValid {
    for (final d in _drafts.values) {
      if (_validateDraft(d) != null) return false;
    }
    return true;
  }

  Future<void> _markCompletedInPlan({required bool attended}) async {
    final ref = FirebaseFirestore.instance
        .collection('social_plans')
        .doc(widget.planId);

    await ref.update({
      'reviewCompletedBy': FieldValue.arrayUnion([widget.currentUserId]),
      if (!attended)
        'didNotAttendIds': FieldValue.arrayUnion([widget.currentUserId]),
    });

    if (attended) {
      // Incrementamos reunión verificada al usuario que asistió y completó su evaluación
      await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(widget.currentUserId)
          .set({
        'reputation': {'verificadas': FieldValue.increment(1)}
      }, SetOptions(merge: true));
    }
  }

  Future<void> _handleDidNotAttend() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await _markCompletedInPlan(attended: false);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('No se pudo guardar. Intenta de nuevo.')),
        );
      }
    }
  }

  Future<void> _handleSubmit() async {
    if (!_isFormValid || _submitting) return;
    setState(() => _submitting = true);

    try {
      final service = ReviewService();

      for (final uid in _peers) {
        final d = _drafts[uid]!;
        if (d.choice == _PeerChoice.positive) {
          await service.submitPositive(
            authorId: widget.currentUserId,
            targetId: uid,
            planId: widget.planId,
          );
        } else if (d.choice == _PeerChoice.negative) {
          await service.submitNegative(
            authorId: widget.currentUserId,
            targetId: uid,
            planId: widget.planId,
            reasonTag: d.reasonTag!,
            comment: d.commentCtrl.text.trim(),
          );
        }
      }

      await _markCompletedInPlan(attended: true);

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('¡Gracias por tu retroalimentación!')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Ocurrió un error al enviar. Inténtalo de nuevo.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = (widget.planData['title'] ?? 'Actividad').toString();
    final emoji = (widget.planData['emoji'] ?? '✨').toString();

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 680),
        decoration: BoxDecoration(
          color: BiqoeColors.background,
          borderRadius: BorderRadius.circular(28),
          boxShadow: kSoftShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // --- CABECERA CON BOTÓN "X" ---
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 14, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(emoji, style: const TextStyle(fontSize: 22)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '¿Cómo estuvo el plan?',
                          style: GoogleFonts.poppins(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: BiqoeColors.primary,
                          ),
                        ),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(
                            fontSize: 12.5,
                            color: Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Botón X: cierra sin marcar en BD, por lo que saldrá en el próximo inicio
                  IconButton(
                    tooltip: 'Cerrar por ahora',
                    onPressed:
                        _submitting ? null : () => Navigator.pop(context),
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

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Califica a los participantes o déjalo en "Omitir".',
                  style: GoogleFonts.poppins(
                    fontSize: 12,
                    color: Colors.grey[600],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // --- LISTA VERTICAL DE PARTICIPANTES ---
            Flexible(
              child: ListView.separated(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                shrinkWrap: true,
                itemCount: _peers.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final uid = _peers[index];
                  return _buildPeerTile(uid);
                },
              ),
            ),

            // --- BOTONES INFERIORES ---
            Container(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(28)),
                border: Border(top: BorderSide(color: Colors.grey.shade200)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: BiqoeColors.primary,
                        disabledBackgroundColor: Colors.grey.shade300,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed:
                          (_isFormValid && !_submitting) ? _handleSubmit : null,
                      child: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : Text(
                              'Guardar y continuar',
                              style: GoogleFonts.poppins(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: _submitting ? null : _handleDidNotAttend,
                    child: Text(
                      'No asistí a esta actividad',
                      style: GoogleFonts.poppins(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: Colors.grey[600],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeerTile(String uid) {
    final draft = _drafts[uid]!;
    final name = _peerName(uid);
    final image = _peerImage(uid);
    final error = _validateDraft(draft);
    final words = countWords(draft.commentCtrl.text);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: draft.choice == _PeerChoice.negative
              ? BiqoeColors.danger.withValues(alpha: 0.35)
              : draft.choice == _PeerChoice.positive
                  ? Colors.green.withValues(alpha: 0.35)
                  : Colors.transparent,
          width: 1.4,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              BiqoeAvatar(imageUrl: image, name: name, size: 40),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: BiqoeColors.primary,
                  ),
                ),
              ),
              _ChoicePill(
                label: '👍',
                selected: draft.choice == _PeerChoice.positive,
                selectedColor: Colors.green.shade50,
                borderColor: Colors.green,
                onTap: () => setState(() {
                  draft.choice = draft.choice == _PeerChoice.positive
                      ? _PeerChoice.skip
                      : _PeerChoice.positive;
                }),
              ),
              const SizedBox(width: 6),
              _ChoicePill(
                label: '👎',
                selected: draft.choice == _PeerChoice.negative,
                selectedColor: BiqoeColors.danger.withValues(alpha: 0.1),
                borderColor: BiqoeColors.danger,
                onTap: () => setState(() {
                  draft.choice = draft.choice == _PeerChoice.negative
                      ? _PeerChoice.skip
                      : _PeerChoice.negative;
                }),
              ),
              const SizedBox(width: 6),
              _ChoicePill(
                label: 'Omitir',
                isText: true,
                selected: draft.choice == _PeerChoice.skip,
                selectedColor: Colors.grey.shade100,
                borderColor: Colors.grey.shade400,
                onTap: () => setState(() => draft.choice = _PeerChoice.skip),
              ),
            ],
          ),

          // --- FORMULARIO EXPANDIBLE SOLO SI ELIGE NEGATIVO (50 a 300 palabras) ---
          if (draft.choice == _PeerChoice.negative) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Text(
              'Motivo del reporte',
              style: GoogleFonts.poppins(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: BiqoeColors.primary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in _tags)
                  ChoiceChip(
                    label: Text(t),
                    selected: draft.reasonTag == t,
                    onSelected: (_) => setState(() => draft.reasonTag = t),
                    labelStyle: GoogleFonts.poppins(
                      fontSize: 11.5,
                      color: draft.reasonTag == t
                          ? Colors.white
                          : BiqoeColors.primary,
                      fontWeight: FontWeight.w500,
                    ),
                    selectedColor: BiqoeColors.primary,
                    backgroundColor: BiqoeColors.background,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: draft.commentCtrl,
              minLines: 3,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              style: GoogleFonts.poppins(fontSize: 13, height: 1.45),
              decoration: InputDecoration(
                hintText: 'Explica qué ocurrió (entre 50 y 300 palabras)...',
                hintStyle: GoogleFonts.poppins(
                  fontSize: 12,
                  color: Colors.grey[400],
                ),
                filled: true,
                fillColor: BiqoeColors.background,
                contentPadding: const EdgeInsets.all(12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    error ?? 'Longitud válida',
                    style: GoogleFonts.poppins(
                      fontSize: 11,
                      color: error != null ? BiqoeColors.danger : Colors.green,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  '$words/300 palabras',
                  style: GoogleFonts.poppins(
                    fontSize: 11,
                    color: Colors.grey[500],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ChoicePill extends StatelessWidget {
  final String label;
  final bool isText;
  final bool selected;
  final Color selectedColor;
  final Color borderColor;
  final VoidCallback onTap;

  const _ChoicePill({
    required this.label,
    this.isText = false,
    required this.selected,
    required this.selectedColor,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: EdgeInsets.symmetric(
          horizontal: isText ? 10 : 9,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: selected ? selectedColor : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? borderColor : Colors.grey.shade300,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Text(
          label,
          style: isText
              ? GoogleFonts.poppins(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                  color: selected ? BiqoeColors.primary : Colors.grey[600],
                )
              : const TextStyle(fontSize: 15),
        ),
      ),
    );
  }
}
