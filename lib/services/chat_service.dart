import 'package:cloud_firestore/cloud_firestore.dart';

enum SuggestionResult { sent, limitReached, failed }

class ChatService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  /// Máximo de sugerencias de destino por usuario dentro de un chat grupal.
  static const int maxSuggestionsPerUser = 2;

  // 1. Obtener o Crear un Chat 1 a 1 (Para evitar duplicados)
  // Usamos un ID combinado: user_supplier para que sea único
  Future<String> getOrCreateChat({
    required String userId,
    required String supplierId,
    required Map<String, dynamic>
        userData, // Datos básicos del usuario (nombre, foto)
    required Map<String, dynamic> supplierData, // Datos básicos del proveedor
  }) async {
    final QuerySnapshot existingChat = await _firestore
        .collection('chats')
        .where('participants', arrayContains: userId)
        .get();

    // Filtramos manualmente para encontrar el chat con este proveedor específico
    // (Firestore no deja hacer dos 'arrayContains' en la misma query fácilmente en modo gratuito)
    for (var doc in existingChat.docs) {
      final data = doc.data() as Map<String, dynamic>;
      // NUEVO: ignoramos los chats grupales de planes (isGroup), si no un
      // proveedor que también esté en un plan podría "coincidir" por error.
      if (data['isGroup'] == true) continue;
      if ((data['participants'] as List).contains(supplierId)) {
        return doc.id;
      }
    }

    // Si no existe, lo creamos
    final docRef = _firestore.collection('chats').doc();
    await docRef.set({
      'participants': [userId, supplierId],
      'userId': userId,
      'supplierId': supplierId,
      'userName': userData['nombre'],
      'userImage': userData['imagen'],
      'supplierName': supplierData['nombre'],
      'supplierImage': supplierData['imagen'],
      'lastMessage': '',
      'lastMessageTime': FieldValue.serverTimestamp(),
      'readBySupplier': false,
      'readByUser': true,
    });

    return docRef.id;
  }

  // 2. Enviar Mensaje (compatible con el chat 1 a 1 de siempre)
  //
  // Para chats grupales pasa isGroup: true, senderName/senderImage y,
  // opcionalmente, replyTo = {msgId, text, senderName}.
  Future<void> sendMessage({
    required String chatId,
    required String senderId,
    required String text,
    bool isGroup = false,
    String? senderName,
    String? senderImage,
    Map<String, dynamic>? replyTo,
  }) async {
    final timestamp = FieldValue.serverTimestamp();
    final chatRef = _firestore.collection('chats').doc(chatId);
    final msgRef = chatRef.collection('messages').doc();

    final batch = _firestore.batch();

    // A. Guardar el mensaje en la subcolección
    batch.set(msgRef, {
      'senderId': senderId,
      'text': text,
      'timestamp': timestamp,
      if (isGroup) 'type': 'text',
      if (isGroup && senderName != null) 'senderName': senderName,
      if (isGroup && senderImage != null) 'senderImage': senderImage,
      if (replyTo != null) 'replyTo': replyTo,
    });

    // B. Actualizar el documento padre (Chat) para la lista de inbox
    // Esto ahorra lecturas masivas después
    if (isGroup) {
      batch.update(chatRef, {
        'lastMessage': text,
        'lastMessageTime': timestamp,
        'lastSenderId': senderId,
      });
    } else {
      batch.update(chatRef, {
        'lastMessage': text,
        'lastMessageTime': timestamp,
        // Si el que envía es el usuario, el proveedor no lo ha leído
        'readBySupplier': false,
        'readByUser': true, // Asumimos lógica inversa si envía proveedor
      });
    }

    await batch.commit();
  }

  // 2.b Sugerir un destino del catálogo en un chat grupal.
  // El límite (2 por usuario) se valida DENTRO de una transacción leyendo
  // chats/{id}.suggestionsCount.{uid}, así no se puede esquivar con dos
  // dispositivos a la vez.
  Future<SuggestionResult> sendSuggestion({
    required String chatId,
    required String senderId,
    required String senderName,
    required String senderImage,
    required String destinationId,
    required String destinationName,
    required String destinationImage,
    required double price,
    required String currency,
  }) async {
    final chatRef = _firestore.collection('chats').doc(chatId);
    final msgRef = chatRef.collection('messages').doc();

    try {
      return await _firestore.runTransaction<SuggestionResult>((tx) async {
        final chatSnap = await tx.get(chatRef);
        final counts = chatSnap.data()?['suggestionsCount'];
        final current = (counts is Map ? counts[senderId] : null) as num? ?? 0;

        if (current.toInt() >= maxSuggestionsPerUser) {
          return SuggestionResult.limitReached;
        }

        tx.set(
          chatRef,
          {
            'suggestionsCount': {senderId: current.toInt() + 1},
            'lastMessage': '📍 Sugerencia: $destinationName',
            'lastMessageTime': FieldValue.serverTimestamp(),
            'lastSenderId': senderId,
          },
          SetOptions(merge: true),
        );
        tx.set(msgRef, {
          'type': 'suggestion',
          'senderId': senderId,
          'senderName': senderName,
          'senderImage': senderImage,
          'text': '📍 $destinationName',
          'timestamp': FieldValue.serverTimestamp(),
          'suggestionData': {
            'destinoId': destinationId,
            'nombre': destinationName,
            'image': destinationImage,
            'price': price,
            'currency': currency,
            'votes': <String>[],
          },
        });
        return SuggestionResult.sent;
      });
    } catch (_) {
      return SuggestionResult.failed;
    }
  }

  // 2.c Votar (o quitar el voto) en una sugerencia.
  Future<void> toggleVote({
    required String chatId,
    required String messageId,
    required String userId,
    required bool alreadyVoted,
  }) {
    return _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .doc(messageId)
        .update({
      'suggestionData.votes': alreadyVoted
          ? FieldValue.arrayRemove([userId])
          : FieldValue.arrayUnion([userId]),
    });
  }

  // 3. Stream de la Lista de Chats (1 a 1 y grupales: ambos tienen participants)
  Stream<QuerySnapshot> getChats(String currentUserId) {
    return _firestore
        .collection('chats')
        .where('participants', arrayContains: currentUserId)
        .orderBy('lastMessageTime', descending: true)
        .snapshots();
  }

  // 3.b Stream del documento del chat (pin, expiración, miembros...)
  Stream<DocumentSnapshot<Map<String, dynamic>>> watchChat(String chatId) {
    return _firestore.collection('chats').doc(chatId).snapshots();
  }

  // 4. Stream de Mensajes de un Chat
  Stream<QuerySnapshot> getMessages(String chatId) {
    return _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .orderBy('timestamp',
            descending: true) // Los más nuevos abajo (en UI invertimos)
        .limit(30) // LÍMITE DE AHORRO: Solo carga los últimos 30
        .snapshots();
  }
}
