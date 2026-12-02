import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/review_service.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/biqoe_ui.dart';

/// Formulario de reseña negativa:
///  1) Etiqueta obligatoria  2) Comentario de 50 a 300 palabras.
Future<bool?> showNegativeReviewModal(
  BuildContext context, {
  required String authorId,
  required String targetId,
  required String targetName,
  required String planId,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _NegativeReviewSheet(
      authorId: authorId,
      targetId: targetId,
      targetName: targetName,
      planId: planId,
    ),
  );
}

class _NegativeReviewSheet extends StatefulWidget {
  final String authorId;
  final String targetId;
  final String targetName;
  final String planId;
  const _NegativeReviewSheet({
    required this.authorId,
    required this.targetId,
    required this.targetName,
    required this.planId,
  });

  @override
  State<_NegativeReviewSheet> createState() => _NegativeReviewSheetState();
}

class _NegativeReviewSheetState extends State<_NegativeReviewSheet> {
  static const List<String> _tags = [
    'No asistió',
    'Comportamiento inadecuado',
    'Spam',
    'Otro',
  ];

  final TextEditingController _controller = TextEditingController();
  String? _tag;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int get _words => countWords(_controller.text);

  String? get _validation {
    if (_words < kMinNegativeReviewWords) {
      return 'Escribe al menos $kMinNegativeReviewWords palabras para justificar (llevas $_words)';
    }
    if (_words > kMaxNegativeReviewWords) {
      return 'Máximo $kMaxNegativeReviewWords palabras (llevas $_words).';
    }
    return null;
  }

  bool get _canSend => _tag != null && _validation == null && !_sending;

  Future<void> _submit() async {
    if (!_canSend) return;
    setState(() => _sending = true);
    try {
      final result = await ReviewService().submitNegative(
        authorId: widget.authorId,
        targetId: widget.targetId,
        planId: widget.planId,
        reasonTag: _tag!,
        comment: _controller.text,
      );
      if (!mounted) return;
      switch (result) {
        case ReviewResult.ok:
          Navigator.pop(context, true);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content:
                  Text('Reporte enviado. Gracias por cuidar la comunidad.')));
          break;
        case ReviewResult.alreadyReviewed:
          Navigator.pop(context, false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Ya calificaste a esta persona en este plan.')));
          break;
        case ReviewResult.invalid:
          setState(() => _sending = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content:
                  Text('Revisa los datos del reporte (50 a 300 palabras).')));
          break;
      }
    } catch (e) {
      debugPrint('review error: $e');
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('No se pudo enviar el reporte. Inténtalo de nuevo.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _validation;
    final started = _controller.text.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(top: 60),
      decoration: const BoxDecoration(
        color: BiqoeColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 26),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                      'Reportar a ${publicDisplayName(widget.targetName)}',
                      style: GoogleFonts.poppins(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: BiqoeColors.primary)),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context, false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Las reseñas negativas son públicas y no se pueden editar ni borrar. Sé claro y respetuoso.',
              style: GoogleFonts.poppins(
                  color: Colors.grey[600], fontSize: 12.5, height: 1.5),
            ),
            const SizedBox(height: 18),
            Text('Motivo',
                style: GoogleFonts.poppins(
                    fontWeight: FontWeight.w600, color: BiqoeColors.primary)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in _tags)
                  ChoiceChip(
                    label: Text(t),
                    selected: _tag == t,
                    onSelected: (_) => setState(() => _tag = t),
                    labelStyle: GoogleFonts.poppins(
                      fontSize: 13,
                      color: _tag == t ? Colors.white : BiqoeColors.primary,
                      fontWeight: FontWeight.w500,
                    ),
                    selectedColor: BiqoeColors.primary,
                    backgroundColor: Colors.white,
                    showCheckmark: false,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Text('Cuéntanos qué pasó',
                style: GoogleFonts.poppins(
                    fontWeight: FontWeight.w600, color: BiqoeColors.primary)),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              minLines: 5,
              maxLines: 10,
              textCapitalization: TextCapitalization.sentences,
              style: GoogleFonts.poppins(fontSize: 14, height: 1.5),
              decoration: InputDecoration(
                hintText: 'Describe lo ocurrido (entre 50 y 300 palabras)...',
                hintStyle: GoogleFonts.poppins(
                    color: Colors.grey[400], fontSize: 13.5),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.all(16),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              started && error != null
                  ? error
                  : '$_words/$kMaxNegativeReviewWords palabras (mínimo $kMinNegativeReviewWords)',
              style: GoogleFonts.poppins(
                fontSize: 12,
                color: started && error != null
                    ? BiqoeColors.danger
                    : Colors.grey[500],
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: BiqoeColors.primary,
                  disabledBackgroundColor: Colors.grey.shade300,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: _canSend ? _submit : null,
                child: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2),
                      )
                    : Text('Enviar reporte',
                        style: GoogleFonts.poppins(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 15)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
