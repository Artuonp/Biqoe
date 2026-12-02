import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../utils/profile_utils.dart';

enum JoinResult { joined, alreadyMember, full, banned, closed, notFound }

/// Toda la lógica de social_plans + el chat grupal asociado.
///
/// Convención: el chat de un plan es chats/{planId} (mismo ID que el plan).
/// Así no hacen falta queries para encontrar el chat de un plan.
class SocialService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _plans =>
      _db.collection('social_plans');

  DocumentReference<Map<String, dynamic>> _chatRef(String id) =>
      _db.collection('chats').doc(id);

  // -------------------------------------------------------------------------
  // LECTURA
  // -------------------------------------------------------------------------

  /// Un único stream con los próximos planes. Los filtros (Populares,
  /// Planes, Eventos) se aplican en cliente => cambiar de chip cuesta 0
  /// lecturas.
  ///
  /// NOTA: la query del PDF (where date >= hoy + orderBy supportRank +
  /// orderBy membersCount) NO es válida en Firestore: con un filtro de
  /// desigualdad el primer orderBy debe ser el mismo campo (date). Por eso
  /// traemos por fecha y ordenamos Populares en cliente.
  Stream<QuerySnapshot<Map<String, dynamic>>> upcomingPlansStream({
    DateTime? day,
    int limit = 80,
  }) {
    final now = DateTime.now();
    if (day != null) {
      final start = DateTime(day.year, day.month, day.day);
      final end = start.add(const Duration(days: 1));
      return _plans
          .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
          .where('date', isLessThan: Timestamp.fromDate(end))
          .orderBy('date')
          .limit(limit)
          .snapshots();
    }
    final startOfToday = DateTime(now.year, now.month, now.day);
    return _plans
        .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(startOfToday))
        .orderBy('date')
        .limit(limit)
        .snapshots();
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchPlan(String planId) =>
      _plans.doc(planId).snapshots();

  Future<Map<String, dynamic>?> getPlan(String planId) async {
    final doc = await _plans.doc(planId).get();
    return doc.data();
  }

  Future<bool> canCreateEvents(String uid) async {
    if (uid.isEmpty || uid == 'guest') return false;
    try {
      final doc = await _db.collection('usuarios').doc(uid).get();
      return doc.data()?['canCreateEvents'] == true;
    } catch (_) {
      return false;
    }
  }

  // -------------------------------------------------------------------------
  // CREAR
  // -------------------------------------------------------------------------

  /// Crea el plan y su chat grupal en un solo batch (atómico).
  Future<String> createPlan({
    required String type, // 'user_plan' | 'provider_event'
    required String creatorId,
    required String creatorName,
    required String creatorImage,
    required String title,
    required DateTime date,
    required int maxAttendees,
    String description = '',
    String? emoji,
    String? coverImage,
    double price = 0,
  }) async {
    final planRef = _plans.doc();
    final chatRef = _chatRef(planRef.id);
    final msgRef = chatRef.collection('messages').doc();
    final batch = _db.batch();

    final isEvent = type == 'provider_event';
    final creatorPreview = {'n': creatorName, 'i': creatorImage};

    batch.set(planRef, {
      'type': type,
      'title': title,
      'description': description,
      'date': Timestamp.fromDate(date),
      'creatorId': creatorId,
      'creatorName': creatorName,
      'creatorImage': creatorImage,
      'maxAttendees': maxAttendees,
      'members': [creatorId],
      'bannedMembers': <String>[],
      'membersCount': 1,
      // Info mínima de cada asistente para pintar avatares sin leer usuarios.
      'memberProfiles': {creatorId: creatorPreview},
      'supportRank': kDefaultSupportRank,
      'pinnedDestinationId': null,
      'chatId': planRef.id,
      if (!isEvent) 'emoji': (emoji == null || emoji.isEmpty) ? '🎉' : emoji,
      if (isEvent) 'coverImage': coverImage ?? '',
      if (isEvent) 'price': price,
      'createdAt': FieldValue.serverTimestamp(),
    });

    final firstText =
        isEvent ? '🎟️ Evento creado: $title' : '🎉 ${publicDisplayName(creatorName)} creó el plan';

    batch.set(chatRef, {
      'planId': planRef.id,
      'isGroup': true,
      'type': type,
      'participants': [creatorId],
      'creatorId': creatorId,
      'creatorName': creatorName,
      'groupName': title,
      'groupEmoji': isEvent ? '' : ((emoji == null || emoji.isEmpty) ? '🎉' : emoji),
      'groupImage': isEvent ? (coverImage ?? '') : '',
      'planDate': Timestamp.fromDate(date),
      'membersCount': 1,
      'pinnedDestinationId': null,
      'suggestionsCount': <String, dynamic>{},
      'lastMessage': firstText,
      'lastMessageTime': FieldValue.serverTimestamp(),
    });

    batch.set(msgRef, {
      'type': 'system',
      'senderId': 'system',
      'text': firstText,
      'timestamp': FieldValue.serverTimestamp(),
    });

    await batch.commit();
    return planRef.id;
  }

  // -------------------------------------------------------------------------
  // UNIRSE / SALIR (con transacción: el contador nunca se desincroniza)
  // -------------------------------------------------------------------------

  Future<JoinResult> joinPlan({
    required String planId,
    required String userId,
    required String userName,
    required String userImage,
  }) {
    final planRef = _plans.doc(planId);
    final chatRef = _chatRef(planId);

    return _db.runTransaction<JoinResult>((tx) async {
      final snap = await tx.get(planRef);
      if (!snap.exists) return JoinResult.notFound;
      final d = snap.data()!;

      final members = List<String>.from(d['members'] ?? const []);
      final banned = List<String>.from(d['bannedMembers'] ?? const []);
      final max = (d['maxAttendees'] as num?)?.toInt() ?? 0;
      final date = toDateTime(d['date']);

      if (banned.contains(userId)) return JoinResult.banned;
      if (members.contains(userId)) return JoinResult.alreadyMember;
      if (date != null && DateTime.now().isAfter(date)) {
        return JoinResult.closed;
      }
      if (max > 0 && members.length >= max) return JoinResult.full;

      final newCount = members.length + 1;
      final text = '👋 ${publicDisplayName(userName)} se unió al plan';

      tx.update(planRef, {
        'members': FieldValue.arrayUnion([userId]),
        'membersCount': newCount,
        'memberProfiles.$userId': {'n': userName, 'i': userImage},
      });
      tx.set(
        chatRef,
        {
          'participants': FieldValue.arrayUnion([userId]),
          'membersCount': newCount,
          'lastMessage': text,
          'lastMessageTime': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      tx.set(chatRef.collection('messages').doc(), {
        'type': 'system',
        'senderId': 'system',
        'text': text,
        'timestamp': FieldValue.serverTimestamp(),
      });
      return JoinResult.joined;
    });
  }

  /// El organizador no puede salir (el plan quedaría huérfano).
  Future<bool> leavePlan({
    required String planId,
    required String userId,
    required String userName,
  }) {
    final planRef = _plans.doc(planId);
    final chatRef = _chatRef(planId);

    return _db.runTransaction<bool>((tx) async {
      final snap = await tx.get(planRef);
      if (!snap.exists) return false;
      final d = snap.data()!;
      if (d['creatorId'] == userId) return false;
      final members = List<String>.from(d['members'] ?? const []);
      if (!members.contains(userId)) return false;

      final newCount = members.length - 1;
      final text = '🚪 ${publicDisplayName(userName)} salió del plan';

      tx.update(planRef, {
        'members': FieldValue.arrayRemove([userId]),
        'membersCount': newCount,
        'memberProfiles.$userId': FieldValue.delete(),
      });
      tx.set(
        chatRef,
        {
          'participants': FieldValue.arrayRemove([userId]),
          'membersCount': newCount,
          'lastMessage': text,
          'lastMessageTime': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      tx.set(chatRef.collection('messages').doc(), {
        'type': 'system',
        'senderId': 'system',
        'text': text,
        'timestamp': FieldValue.serverTimestamp(),
      });
      return true;
    });
  }

  // -------------------------------------------------------------------------
  // MODERACIÓN (solo organizador)
  // -------------------------------------------------------------------------

  /// Saca al usuario de members y lo mete en bannedMembers (no puede volver).
  Future<bool> kickMember({
    required String planId,
    required String organizerId,
    required String targetId,
  }) {
    final planRef = _plans.doc(planId);
    final chatRef = _chatRef(planId);

    return _db.runTransaction<bool>((tx) async {
      final snap = await tx.get(planRef);
      if (!snap.exists) return false;
      final d = snap.data()!;
      if (d['creatorId'] != organizerId || targetId == organizerId) {
        return false;
      }
      final members = List<String>.from(d['members'] ?? const []);
      if (!members.contains(targetId)) return false;

      String targetName = 'Un miembro';
      final profiles = d['memberProfiles'];
      if (profiles is Map && profiles[targetId] is Map) {
        targetName = publicDisplayName(profiles[targetId]['n']?.toString());
      }

      final newCount = members.length - 1;
      final text = '⛔ $targetName fue expulsado del plan';

      tx.update(planRef, {
        'members': FieldValue.arrayRemove([targetId]),
        'bannedMembers': FieldValue.arrayUnion([targetId]),
        'membersCount': newCount,
        'memberProfiles.$targetId': FieldValue.delete(),
      });
      tx.set(
        chatRef,
        {
          'participants': FieldValue.arrayRemove([targetId]),
          'membersCount': newCount,
          'lastMessage': text,
          'lastMessageTime': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      tx.set(chatRef.collection('messages').doc(), {
        'type': 'system',
        'senderId': 'system',
        'text': text,
        'timestamp': FieldValue.serverTimestamp(),
      });
      return true;
    });
  }

  /// Fija (o quita, con null) un destino del catálogo en el chat y en el plan.
  Future<void> pinDestination({
    required String planId,
    required String? destinationId,
  }) async {
    try {
      final batch = _db.batch();
      batch.update(_plans.doc(planId), {'pinnedDestinationId': destinationId});
      batch.set(
        _chatRef(planId),
        {'pinnedDestinationId': destinationId},
        SetOptions(merge: true),
      );
      await batch.commit();
    } catch (e) {
      debugPrint('pinDestination error: $e');
      rethrow;
    }
  }
}
