import 'package:cloud_firestore/cloud_firestore.dart';

import '../utils/profile_utils.dart';

enum ReviewResult { ok, alreadyReviewed, invalid }

/// Reseñas: usuarios/{target}/reviews/{authorId_planId}
///
/// El ID compuesto garantiza UNA reseña por autor y por plan (no se puede
/// spamear 👎 a la misma persona). Nada se edita ni se borra.
class ReviewService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  Future<ReviewResult> submitPositive({
    required String authorId,
    required String targetId,
    required String planId,
  }) {
    return _submit(
      authorId: authorId,
      targetId: targetId,
      planId: planId,
      type: 'positive',
    );
  }

  Future<ReviewResult> submitNegative({
    required String authorId,
    required String targetId,
    required String planId,
    required String reasonTag,
    required String comment,
  }) {
    final words = countWords(comment);
    if (reasonTag.trim().isEmpty ||
        words < kMinNegativeReviewWords ||
        words > kMaxNegativeReviewWords) {
      return Future.value(ReviewResult.invalid);
    }
    return _submit(
      authorId: authorId,
      targetId: targetId,
      planId: planId,
      type: 'negative',
      reasonTag: reasonTag,
      comment: comment.trim(),
    );
  }

  Future<ReviewResult> _submit({
    required String authorId,
    required String targetId,
    required String planId,
    required String type,
    String? reasonTag,
    String? comment,
  }) async {
    if (authorId.isEmpty || targetId.isEmpty || authorId == targetId) {
      return ReviewResult.invalid;
    }
    final userRef = _db.collection('usuarios').doc(targetId);
    final reviewRef = userRef.collection('reviews').doc('${authorId}_$planId');
    final field =
        type == 'positive' ? 'reputation.positivas' : 'reputation.negativas';

    return _db.runTransaction<ReviewResult>((tx) async {
      final existing = await tx.get(reviewRef);
      if (existing.exists) return ReviewResult.alreadyReviewed;

      tx.set(reviewRef, {
        'authorId': authorId,
        'planId': planId,
        'type': type,
        'reasonTag': reasonTag ?? '',
        'comment': comment ?? '',
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.update(userRef, {field: FieldValue.increment(1)});
      return ReviewResult.ok;
    });
  }

  /// Reseñas negativas para el modal "Ver" (sin índice compuesto: filtramos
  /// por type y ordenamos en cliente).
  Future<List<Map<String, dynamic>>> negativeReviews(String userId,
      {int limit = 50}) async {
    final snap = await _db
        .collection('usuarios')
        .doc(userId)
        .collection('reviews')
        .where('type', isEqualTo: 'negative')
        .limit(limit)
        .get();
    final list = snap.docs.map((d) => d.data()).toList();
    list.sort((a, b) {
      final da = toDateTime(a['createdAt']) ?? DateTime(2000);
      final db = toDateTime(b['createdAt']) ?? DateTime(2000);
      return db.compareTo(da);
    });
    return list;
  }
}
