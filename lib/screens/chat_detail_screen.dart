import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // Para rootBundle y Clipboard
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:googleapis_auth/auth_io.dart'; // Para credenciales

import '../../../../services/chat_service.dart';
import '../services/current_user_profile.dart';
import '../services/profile_guard_middleware.dart';
import '../services/review_service.dart';
import '../services/social_service.dart';
import '../utils/profile_utils.dart';
import '../widgets/avatar_stack.dart';
import '../widgets/biqoe_ui.dart';
import 'catalog_picker_sheet.dart';
import 'profile/negative_review_modal.dart';
import 'supplier/provider_profile_screen.dart';

class ChatDetailScreen extends StatefulWidget {
  final String chatId;
  final String otherName;
  final String otherImage;
  final String currentUserId;

  const ChatDetailScreen({
    super.key,
    required this.chatId,
    required this.otherName,
    required this.otherImage,
    required this.currentUserId,
  });

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

class _ChatDetailScreenState extends State<ChatDetailScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ChatService _chatService = ChatService();
  final SocialService _social = SocialService();
  final Color primaryColor = const Color.fromRGBO(17, 48, 73, 1);

  // Streams creados UNA vez (antes se recreaban en cada build).
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _chatStream;
  late final Stream<QuerySnapshot> _messagesStream;

  Map<String, dynamic>? _replyingTo; // {msgId, text, senderName}
  String _myName = '';
  String _myImage = '';

  @override
  void initState() {
    super.initState();
    _chatStream = _chatService.watchChat(widget.chatId);
    _messagesStream = _chatService.getMessages(widget.chatId);
    _loadMe();
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _loadMe() async {
    await CurrentUserProfile.ensureLoaded(widget.currentUserId);
    final d = CurrentUserProfile.data.value;
    if (!mounted) return;
    setState(() {
      _myName = userFullName(d) ?? '';
      _myImage = userPhoto(d);
    });
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  // ===========================================================================
  // ENVIAR
  // ===========================================================================
  Future<void> _sendMessage(bool isGroup) async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    if (isGroup) {
      // Fricción inteligente también al escribir en grupos.
      final ok = await ProfileGuardMiddleware.checkProfile(
          context, widget.currentUserId,
          action: ProfileAction.chat);
      if (!ok || !mounted) return;
    }

    final reply = _replyingTo;
    _messageController.clear();
    setState(() => _replyingTo = null);

    // 1. Enviar mensaje a Firestore (sin await: funciona offline, como antes)
    _chatService
        .sendMessage(
      chatId: widget.chatId,
      senderId: widget.currentUserId,
      text: text,
      isGroup: isGroup,
      senderName: isGroup ? publicDisplayName(_myName) : null,
      senderImage: isGroup ? _myImage : null,
      replyTo: reply,
    )
        .catchError((Object e) {
      debugPrint('Error enviando mensaje: $e');
      _snack('No se pudo enviar el mensaje.');
    });

    // 2. Notificación al receptor (solo chats 1 a 1; ver README para grupos)
    if (!isGroup) _handleNotificationLogic(text);
  }

  // ===========================================================================
  // --- LÓGICA DE NOTIFICACIÓN (1 a 1, SIN CAMBIOS) ---
  // ===========================================================================
  Future<void> _handleNotificationLogic(String messageText) async {
    try {
      debugPrint("--- Inicio Lógica Notificación ---");

      // A. Identificar al receptor
      final chatDoc = await FirebaseFirestore.instance
          .collection('chats')
          .doc(widget.chatId)
          .get();

      if (!chatDoc.exists) {
        debugPrint("❌ Error: Documento del chat no existe.");
        return;
      }

      final data = chatDoc.data();
      final List<dynamic> participants = data?['participants'] ?? [];

      // Buscamos el ID que NO es el mío
      // Usamos trim() para evitar errores por espacios en blanco invisibles
      String recipientId = participants
          .firstWhere(
            (id) => id.toString().trim() != widget.currentUserId.trim(),
            orElse: () => '',
          )
          .toString();

      // FALLBACK: Si participants falla o está vacío, intentamos deducir por los campos legacy
      if (recipientId.isEmpty) {
        final String pUserId = data?['userId'] ?? '';
        final String pSupplierId = data?['supplierId'] ?? '';

        if (pUserId == widget.currentUserId) {
          recipientId = pSupplierId;
        } else {
          recipientId = pUserId;
        }
      }

      if (recipientId.isEmpty) {
        debugPrint(
            "❌ Error CRÍTICO: No se pudo determinar el ID del receptor.");
        return;
      }

      // B. Obtener datos del receptor (Token y Rol)
      final userDoc = await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(recipientId)
          .get();

      if (!userDoc.exists) {
        debugPrint(
            "❌ Error: Usuario receptor no encontrado en colección 'usuarios'");
        return;
      }

      final userData = userDoc.data() as Map<String, dynamic>;
      // Buscamos ambos campos de token por compatibilidad
      final String? token = userData['fcmToken'] ?? userData['deviceToken'];
      final bool isSupplier = userData['isSupplier'] ?? false;

      if (token == null || token.isEmpty) {
        debugPrint(
            "⚠ Aviso: El receptor no tiene token FCM activo. No se envía notificación.");
        return;
      }

      // C. Definir a qué pantalla debe ir
      // Si el receptor es proveedor -> Dashboard
      // Si el receptor es usuario normal -> Chat List
      final String targetScreen = isSupplier ? 'dashboard' : 'chat_list';

      // D. Enviar
      await _sendHttpV1Notification(
        token: token,
        title: "Nuevo mensaje de ${widget.otherName}",
        body: messageText,
        screen: targetScreen,
        chatId: widget.chatId,
      );
    } catch (e) {
      debugPrint("❌ Excepción gestionando notificación de chat: $e");
    }
  }

  Future<void> _sendHttpV1Notification({
    required String token,
    required String title,
    required String body,
    required String screen,
    required String chatId,
  }) async {
    try {
      const String serviceAccountPath =
          'assets/biqoe-app-firebase-adminsdk-fbsvc-067c9b5471.json';
      const List<String> scopes = [
        'https://www.googleapis.com/auth/firebase.messaging'
      ];

      // Cargar credenciales
      final serviceAccount = ServiceAccountCredentials.fromJson(
          await rootBundle.loadString(serviceAccountPath));

      final client = await clientViaServiceAccount(serviceAccount, scopes);

      final notificationPayload = {
        'message': {
          'token': token,
          'notification': {
            'title': 'Nuevo mensaje 💬',
            'body': body,
          },
          'data': {
            'click_action': 'FLUTTER_NOTIFICATION_CLICK',
            'screen': screen, // 'dashboard' o 'chat_list'
            'chatId': chatId,
            'type': 'chat_message',
          },
          'android': {
            'priority': 'high',
            'notification': {
              'sound': 'default',
              'click_action': 'FLUTTER_NOTIFICATION_CLICK',
            }
          },
          'apns': {
            'payload': {
              'aps': {'sound': 'default', 'badge': 1}
            }
          }
        }
      };

      const String projectId = 'biqoe-app';
      final url = Uri.parse(
          'https://fcm.googleapis.com/v1/projects/$projectId/messages:send');

      final response = await client.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(notificationPayload),
      );

      if (response.statusCode != 200) {
        debugPrint("❌ Error FCM Chat: ${response.body}");
      } else {
        debugPrint("✅ Notificación de chat enviada OK");
      }
      client.close();
    } catch (e) {
      debugPrint("❌ Excepción FCM Chat: $e");
    }
  }

  // --- LÓGICA PARA IR AL PERFIL (1 a 1, SIN CAMBIOS) ---
  void _goToProviderProfile() async {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();

    try {
      final chatDoc = await FirebaseFirestore.instance
          .collection('chats')
          .doc(widget.chatId)
          .get();

      if (!chatDoc.exists) return;

      final data = chatDoc.data() as Map<String, dynamic>;
      final List<dynamic> participants = data['participants'] ?? [];

      // Búsqueda robusta del ID ajeno
      String otherId = participants
          .firstWhere(
              (id) => id.toString().trim() != widget.currentUserId.trim(),
              orElse: () => '')
          .toString();

      // Fallback
      if (otherId.isEmpty) {
        if (data['userId'] == widget.currentUserId) {
          otherId = data['supplierId'] ?? '';
        } else {
          otherId = data['userId'] ?? '';
        }
      }

      if (otherId.isEmpty) return;

      final userDoc = await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(otherId)
          .get();

      if (!userDoc.exists) return;

      final userData = userDoc.data() as Map<String, dynamic>;

      // Solo navegamos si es un proveedor real
      if (userData['isSupplier'] == true) {
        final slug = userData['slug'];
        if (slug != null && slug.toString().isNotEmpty) {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => ProviderProfileScreen(
                  slug: slug,
                  currentUserId: widget.currentUserId,
                ),
              ),
            );
          }
        }
      }
    } catch (e) {
      debugPrint("Error al navegar al perfil: $e");
    }
  }

  // ===========================================================================
  // GRUPOS: sugerencias, votos, pin, miembros, moderación, reseñas
  // ===========================================================================
  Future<void> _openCatalog(Map<String, dynamic> chat) async {
    final ok = await ProfileGuardMiddleware.checkProfile(
        context, widget.currentUserId,
        action: ProfileAction.chat);
    if (!ok || !mounted) return;

    // Pre-chequeo local (la transacción en ChatService es la validación real).
    final counts = chat['suggestionsCount'];
    final mine = (counts is Map ? counts[widget.currentUserId] : null) as num? ?? 0;
    if (mine.toInt() >= ChatService.maxSuggestionsPerUser) {
      _snack('Ya sugeriste ${ChatService.maxSuggestionsPerUser} destinos en este chat.');
      return;
    }

    final picked = await showCatalogPicker(context);
    if (picked == null || !mounted) return;

    final result = await _chatService.sendSuggestion(
      chatId: widget.chatId,
      senderId: widget.currentUserId,
      senderName: publicDisplayName(_myName),
      senderImage: _myImage,
      destinationId: picked.id,
      destinationName: picked.name,
      destinationImage: picked.image,
      price: picked.minPrice,
      currency: picked.currency,
    );
    switch (result) {
      case SuggestionResult.sent:
        break;
      case SuggestionResult.limitReached:
        _snack('Ya sugeriste ${ChatService.maxSuggestionsPerUser} destinos en este chat.');
        break;
      case SuggestionResult.failed:
        _snack('No se pudo enviar la sugerencia.');
        break;
    }
  }

  Future<void> _pin(String? destinationId) async {
    try {
      await _social.pinDestination(
          planId: widget.chatId, destinationId: destinationId);
      _snack(destinationId == null ? 'Destino desfijado' : '📌 Destino fijado en el chat');
    } catch (_) {
      _snack('No se pudo actualizar el destino fijado.');
    }
  }

  void _showMessageMenu({
    required String msgId,
    required Map<String, dynamic> msg,
    required bool isGroup,
    required bool isOrganizer,
    required bool canReply,
  }) {
    final type = (msg['type'] ?? 'text').toString();
    final text = (msg['text'] ?? '').toString();
    final suggestion = msg['suggestionData'];

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            const SheetHandle(),
            if (canReply)
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Responder'),
                onTap: () {
                  Navigator.pop(ctx);
                  _startReply(msgId, msg);
                },
              ),
            if (type == 'text')
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copiar'),
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: text));
                  _snack('Copiado');
                },
              ),
            if (type == 'suggestion' && isOrganizer && suggestion is Map)
              ListTile(
                leading: const Icon(Icons.push_pin_rounded),
                title: const Text('Fijar en el chat'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pin(suggestion['destinoId']?.toString());
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _startReply(String msgId, Map<String, dynamic> msg) {
    final type = (msg['type'] ?? 'text').toString();
    if (type == 'system') return;
    HapticFeedback.lightImpact();
    setState(() {
      _replyingTo = {
        'msgId': msgId,
        'text': (msg['text'] ?? '').toString(),
        'senderName': (msg['senderName'] ??
                (msg['senderId'] == widget.currentUserId ? 'Tú' : widget.otherName))
            .toString(),
      };
    });
  }

  Future<void> _showMembersSheet(Map<String, dynamic> chat) async {
    Map<String, dynamic>? plan;
    try {
      plan = await _social.getPlan(widget.chatId);
    } catch (_) {}
    if (!mounted || plan == null) return;

    final members = List<String>.from(plan['members'] ?? const []);
    final profiles = plan['memberProfiles'] is Map
        ? Map<String, dynamic>.from(plan['memberProfiles'] as Map)
        : <String, dynamic>{};
    final creatorId = (plan['creatorId'] ?? '').toString();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: BiqoeColors.background,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, scroll) => Column(
          children: [
            const SizedBox(height: 14),
            const SheetHandle(),
            Text('Miembros (${members.length})',
                style: GoogleFonts.poppins(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: BiqoeColors.primary)),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                itemCount: members.length,
                itemBuilder: (_, i) {
                  final uid = members[i];
                  final p = profiles[uid] is Map ? profiles[uid] as Map : {};
                  final name = (p['n'] ?? '').toString();
                  final img = (p['i'] ?? '').toString();
                  return ListTile(
                    leading: BiqoeAvatar(imageUrl: img, name: name, size: 44),
                    title: Text(publicDisplayName(name),
                        style: GoogleFonts.poppins(fontWeight: FontWeight.w600)),
                    subtitle: uid == creatorId
                        ? Text('Organizador',
                            style: GoogleFonts.poppins(
                                fontSize: 12, color: BiqoeColors.accent))
                        : null,
                    trailing: const Icon(Icons.more_horiz_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showMemberActions(
                          uid: uid, name: name, image: img, chat: chat);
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

  /// Tocar (o mantener) el avatar de un miembro: ver perfil, reseñar y,
  /// si eres el organizador, expulsar.
  Future<void> _showMemberActions({
    required String uid,
    required String name,
    required String image,
    required Map<String, dynamic> chat,
  }) async {
    if (uid.isEmpty || uid == 'system') return;
    final isMe = uid == widget.currentUserId;
    final iAmOrganizer = chat['creatorId'] == widget.currentUserId;
    final planDate = toDateTime(chat['planDate']);
    final planStarted = planDate != null && DateTime.now().isAfter(planDate);
    final expired = isPlanChatExpired(planDate);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            const SheetHandle(),
            BiqoeAvatar(imageUrl: image, name: name, size: 60),
            const SizedBox(height: 8),
            Text(publicDisplayName(name),
                style: GoogleFonts.poppins(
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                    color: BiqoeColors.primary)),
            const SizedBox(height: 6),
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: const Text('Ver perfil'),
              onTap: () {
                Navigator.pop(ctx);
                context.push('/profile/$uid');
              },
            ),
            if (!isMe && planStarted) ...[
              ListTile(
                leading: const Text('👍', style: TextStyle(fontSize: 22)),
                title: const Text('Calificar positivo'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final r = await ReviewService().submitPositive(
                      authorId: widget.currentUserId,
                      targetId: uid,
                      planId: widget.chatId);
                  _snack(r == ReviewResult.ok
                      ? '¡Gracias por tu calificación! 👍'
                      : 'Ya calificaste a esta persona en este plan.');
                },
              ),
              ListTile(
                leading: const Text('👎', style: TextStyle(fontSize: 22)),
                title: const Text('Reportar (calificación negativa)'),
                onTap: () {
                  Navigator.pop(ctx);
                  showNegativeReviewModal(
                    context,
                    authorId: widget.currentUserId,
                    targetId: uid,
                    targetName: name,
                    planId: widget.chatId,
                  );
                },
              ),
            ],
            if (!isMe && iAmOrganizer && !expired)
              ListTile(
                leading: const Icon(Icons.person_remove_alt_1_rounded,
                    color: BiqoeColors.danger),
                title: const Text('Expulsar del plan',
                    style: TextStyle(color: BiqoeColors.danger)),
                onTap: () {
                  Navigator.pop(ctx);
                  _confirmKick(uid, name);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmKick(String uid, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text('¿Expulsar a ${publicDisplayName(name)}?',
            style: GoogleFonts.poppins(fontWeight: FontWeight.bold)),
        content: Text(
            'Saldrá del plan y del chat, y no podrá volver a unirse.',
            style: GoogleFonts.poppins(fontSize: 14)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Expulsar',
                  style: TextStyle(color: BiqoeColors.danger))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final done = await _social.kickMember(
          planId: widget.chatId,
          organizerId: widget.currentUserId,
          targetId: uid);
      _snack(done ? 'Miembro expulsado' : 'No se pudo expulsar.');
    } catch (_) {
      _snack('No se pudo expulsar.');
    }
  }

  // ===========================================================================
  // BUILD
  // ===========================================================================
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _chatStream,
      builder: (context, chatSnap) {
        final chat = chatSnap.data?.data();
        final bool isGroup = chat?['isGroup'] == true;

        // Cargando el documento del chat por primera vez.
        if (!chatSnap.hasData && !chatSnap.hasError) {
          return Scaffold(
            backgroundColor: const Color(0xFFF5F7FA),
            appBar: AppBar(
              backgroundColor: Colors.white,
              elevation: 0,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.black),
                onPressed: () => Navigator.pop(context),
              ),
              title: Text(widget.otherName,
                  style: const TextStyle(
                      color: Colors.black, fontFamily: 'Poppins', fontSize: 16)),
            ),
            body: const Center(),
          );
        }

        // Grupo: si ya no soy participante (expulsado/salí) o no hay acceso.
        final participants = (chat?['participants'] as List?) ?? const [];
        final lostAccess = chatSnap.hasError ||
            (isGroup && !participants.contains(widget.currentUserId));
        if (lostAccess) {
          return Scaffold(
            backgroundColor: BiqoeColors.background,
            appBar: AppBar(
              backgroundColor: BiqoeColors.background,
              elevation: 0,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back, color: BiqoeColors.primary),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            body: EmptyState(
              emoji: '🚫',
              title: 'Ya no tienes acceso a este chat',
              subtitle: 'Saliste del plan o el organizador te quitó del grupo.',
              actionLabel: 'Volver',
              onAction: () => Navigator.pop(context),
            ),
          );
        }

        final planDate = toDateTime(chat?['planDate']);
        final bool isExpired = isGroup && isPlanChatExpired(planDate);
        final bool isOrganizer =
            isGroup && chat?['creatorId'] == widget.currentUserId;

        return Scaffold(
          backgroundColor: const Color(0xFFF5F7FA),
          appBar: _buildAppBar(isGroup, chat, isExpired),
          body: Column(
            children: [
              if (isGroup) _buildPinnedBanner(chat!, isOrganizer),
              Expanded(
                child: StreamBuilder<QuerySnapshot>(
                  stream: _messagesStream,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Center(child: Text("Error cargando mensajes"));
                    }
                    if (!snapshot.hasData) {
                      return const Center();
                    }

                    final docs = snapshot.data!.docs;

                    return ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 20),
                      itemCount: docs.length,
                      itemBuilder: (context, index) {
                        final doc = docs[index];
                        final data = doc.data() as Map<String, dynamic>;
                        return _buildMessageRow(
                          msgId: doc.id,
                          data: data,
                          isGroup: isGroup,
                          chat: chat,
                          isOrganizer: isOrganizer,
                          canInteract: !isExpired,
                        );
                      },
                    );
                  },
                ),
              ),
              _buildInputArea(isGroup, isExpired, chat),
            ],
          ),
        );
      },
    );
  }

  PreferredSizeWidget _buildAppBar(
      bool isGroup, Map<String, dynamic>? chat, bool isExpired) {
    if (isGroup && chat != null) {
      final emoji = (chat['groupEmoji'] ?? '').toString();
      final image = (chat['groupImage'] ?? '').toString();
      final count = (chat['membersCount'] as num?)?.toInt() ??
          (chat['participants'] as List?)?.length ??
          0;
      final title = (chat['groupName'] ?? widget.otherName).toString();

      return AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => Navigator.pop(context),
        ),
        title: GestureDetector(
          onTap: () => _showMembersSheet(chat),
          behavior: HitTestBehavior.opaque,
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                    color: BiqoeColors.softBlue, shape: BoxShape.circle),
                clipBehavior: Clip.antiAlias,
                child: emoji.isNotEmpty
                    ? Text(emoji, style: const TextStyle(fontSize: 21))
                    : image.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: image,
                            fit: BoxFit.cover,
                            width: 38,
                            height: 38)
                        : Text(initialOf(title),
                            style: TextStyle(color: primaryColor)),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.black,
                            fontFamily: 'Poppins',
                            fontSize: 16,
                            fontWeight: FontWeight.w600)),
                    Text(
                      isExpired
                          ? 'Finalizado · solo lectura'
                          : '$count miembros · toca para ver',
                      style: const TextStyle(
                          color: Colors.grey, fontFamily: 'Poppins', fontSize: 10),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    // --- AppBar 1 a 1 original ---
    return AppBar(
      backgroundColor: Colors.white,
      elevation: 0,
      titleSpacing: 0,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back, color: Colors.black),
        onPressed: () => Navigator.pop(context),
      ),
      title: GestureDetector(
        onTap: _goToProviderProfile,
        behavior: HitTestBehavior.opaque,
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Colors.grey[200],
              backgroundImage: widget.otherImage.isNotEmpty
                  ? CachedNetworkImageProvider(widget.otherImage)
                  : null,
              child: widget.otherImage.isEmpty
                  ? Text(
                      widget.otherName.isNotEmpty ? widget.otherName[0] : '?',
                      style: TextStyle(color: primaryColor),
                    )
                  : null,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.otherName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.black,
                      fontFamily: 'Poppins',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Text(
                    "Ver perfil",
                    style: TextStyle(
                      color: Colors.grey,
                      fontFamily: 'Poppins',
                      fontSize: 10,
                    ),
                  )
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- Banner del destino fijado por el organizador ---
  Widget _buildPinnedBanner(Map<String, dynamic> chat, bool isOrganizer) {
    final id = (chat['pinnedDestinationId'] ?? '').toString();
    if (id.isEmpty) return const SizedBox.shrink();

    return FutureBuilder<DestinationMini?>(
      future: DestinationMini.fetch(id),
      builder: (context, snap) {
        final d = snap.data;
        if (d == null) return const SizedBox.shrink();
        return Material(
          color: Colors.white,
          child: InkWell(
            onTap: () => context.push('/d/${d.id}'),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: Colors.grey.shade200)),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: 46,
                      height: 46,
                      child: d.image.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: d.image, fit: BoxFit.cover)
                          : Container(color: Colors.grey[200]),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('📌 Destino elegido',
                            style: GoogleFonts.poppins(
                                fontSize: 10.5,
                                color: BiqoeColors.accent,
                                fontWeight: FontWeight.w600)),
                        Text(d.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.poppins(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                                color: BiqoeColors.primary)),
                        Text(d.priceLabel,
                            style: GoogleFonts.poppins(
                                fontSize: 11.5, color: Colors.grey[600])),
                      ],
                    ),
                  ),
                  if (isOrganizer)
                    IconButton(
                      tooltip: 'Quitar destino fijado',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => _pin(null),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: Icon(Icons.chevron_right_rounded),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // --- Una fila de mensaje (texto / sugerencia / sistema) ---
  Widget _buildMessageRow({
    required String msgId,
    required Map<String, dynamic> data,
    required bool isGroup,
    required Map<String, dynamic>? chat,
    required bool isOrganizer,
    required bool canInteract,
  }) {
    final type = (data['type'] ?? 'text').toString();
    final bool isMe = data['senderId'] == widget.currentUserId;

    if (type == 'system') {
      return Center(
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.grey.shade200,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text((data['text'] ?? '').toString(),
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(fontSize: 11.5, color: Colors.grey[700])),
        ),
      );
    }

    final String senderName = (data['senderName'] ?? '').toString();
    final String senderImage = (data['senderImage'] ?? '').toString();
    final String senderId = (data['senderId'] ?? '').toString();

    final Widget content = type == 'suggestion'
        ? _buildSuggestionBubble(msgId, data, isMe, isOrganizer, canInteract)
        : _buildMessageBubble(data, isMe);

    Widget row;
    if (isGroup && !isMe) {
      row = Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          GestureDetector(
            onTap: chat == null
                ? null
                : () => _showMemberActions(
                    uid: senderId,
                    name: senderName,
                    image: senderImage,
                    chat: chat),
            onLongPress: chat == null
                ? null
                : () => _showMemberActions(
                    uid: senderId,
                    name: senderName,
                    image: senderImage,
                    chat: chat),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12, right: 8),
              child: BiqoeAvatar(
                  imageUrl: senderImage,
                  name: senderName,
                  size: 32,
                  borderWidth: 0),
            ),
          ),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (senderName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 6, bottom: 3),
                    child: Text(senderName,
                        style: GoogleFonts.poppins(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey[600])),
                  ),
                content,
              ],
            ),
          ),
        ],
      );
    } else {
      row = content;
    }

    return _SwipeToReply(
      enabled: canInteract,
      onReply: () => _startReply(msgId, data),
      onLongPress: () => _showMessageMenu(
        msgId: msgId,
        msg: data,
        isGroup: isGroup,
        isOrganizer: isOrganizer,
        canReply: canInteract,
      ),
      child: row,
    );
  }

  Widget _buildInputArea(
      bool isGroup, bool isExpired, Map<String, dynamic>? chat) {
    if (isExpired) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        color: Colors.grey[200],
        child: SafeArea(
          top: false,
          child: Text(
            'Este plan ha expirado. El chat está en modo lectura.',
            textAlign: TextAlign.center,
            style: GoogleFonts.poppins(color: Colors.grey[700], fontSize: 13),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFEEEEEE))),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_replyingTo != null)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(14),
                  border: const Border(
                      left: BorderSide(color: BiqoeColors.accent, width: 4)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Respondiendo a ${_replyingTo!['senderName']}',
                              style: GoogleFonts.poppins(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: BiqoeColors.primary)),
                          Text(_replyingTo!['text'].toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.poppins(
                                  fontSize: 12.5, color: Colors.grey[600])),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() => _replyingTo = null),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                if (isGroup && chat != null) ...[
                  GestureDetector(
                    onTap: () => _openCatalog(chat),
                    child: Container(
                      padding: const EdgeInsets.all(11),
                      decoration: const BoxDecoration(
                          color: Color(0xFFF3F4F6), shape: BoxShape.circle),
                      child: Icon(Icons.add_rounded, color: primaryColor, size: 22),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: TextField(
                      controller: _messageController,
                      textCapitalization: TextCapitalization.sentences,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: "Escribe un mensaje...",
                        hintStyle: TextStyle(
                            color: Colors.grey, fontFamily: 'Poppins'),
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 14),
                      ),
                      style: const TextStyle(fontFamily: 'Poppins'),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                GestureDetector(
                  onTap: () => _sendMessage(isGroup),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                        color: primaryColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: primaryColor.withValues(alpha: 0.3),
                            blurRadius: 8,
                            offset: const Offset(0, 4),
                          )
                        ]),
                    child: const Icon(HugeIcons.strokeRoundedSent,
                        color: Colors.white, size: 22),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageBubble(Map<String, dynamic> data, bool isMe) {
    final String text = (data['text'] ?? '').toString();
    final reply = data['replyTo'];

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
        decoration: BoxDecoration(
          color: isMe ? primaryColor : Colors.white,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft:
                isMe ? const Radius.circular(20) : const Radius.circular(2),
            bottomRight:
                isMe ? const Radius.circular(2) : const Radius.circular(20),
          ),
          boxShadow: [
            if (!isMe)
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 4,
                offset: const Offset(0, 2),
              )
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Mensaje citado (mini-burbuja pegada arriba)
            if (reply is Map)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                decoration: BoxDecoration(
                  color: isMe
                      ? Colors.white.withValues(alpha: 0.14)
                      : const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(10),
                  border: const Border(
                      left: BorderSide(color: BiqoeColors.accent, width: 3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text((reply['senderName'] ?? '').toString(),
                        style: GoogleFonts.poppins(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isMe ? Colors.white70 : primaryColor)),
                    Text((reply['text'] ?? '').toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.poppins(
                            fontSize: 12,
                            color: isMe ? Colors.white70 : Colors.grey[700])),
                  ],
                ),
              ),
            Text(
              text,
              style: TextStyle(
                color: isMe ? Colors.white : const Color(0xFF333333),
                fontFamily: 'Poppins',
                fontSize: 15,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- Burbuja interactiva de sugerencia (mini-card del catálogo) ---
  Widget _buildSuggestionBubble(String msgId, Map<String, dynamic> data,
      bool isMe, bool isOrganizer, bool canInteract) {
    final s = data['suggestionData'] is Map
        ? Map<String, dynamic>.from(data['suggestionData'] as Map)
        : <String, dynamic>{};
    final destId = (s['destinoId'] ?? '').toString();
    final name = (s['nombre'] ?? '').toString();
    final image = (s['image'] ?? '').toString();
    final price = (s['price'] as num?)?.toDouble() ?? 0;
    final currency = (s['currency'] ?? '\$').toString();
    final votes = List<String>.from(s['votes'] ?? const []);
    final voted = votes.contains(widget.currentUserId);

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        width: 270,
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          boxShadow: kSoftShadow,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                SizedBox(
                  height: 130,
                  width: double.infinity,
                  child: image.isNotEmpty
                      ? CachedNetworkImage(imageUrl: image, fit: BoxFit.cover)
                      : Container(color: Colors.grey[200]),
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text('📍 Sugerencia',
                        style: GoogleFonts.poppins(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600)),
                  ),
                ),
                if (isOrganizer && canInteract)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_rounded,
                          color: Colors.white),
                      onSelected: (v) {
                        if (v == 'pin') _pin(destId);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                            value: 'pin', child: Text('Fijar en el chat')),
                      ],
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.poppins(
                          fontWeight: FontWeight.w600,
                          fontSize: 14.5,
                          color: BiqoeColors.primary)),
                  const SizedBox(height: 2),
                  Text(
                    price <= 0
                        ? 'Consultar precio'
                        : 'Desde $currency${price.toStringAsFixed(price % 1 == 0 ? 0 : 2)}',
                    style: GoogleFonts.poppins(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: BiqoeColors.accent),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: !canInteract
                          ? null
                          : () => _chatService.toggleVote(
                                chatId: widget.chatId,
                                messageId: msgId,
                                userId: widget.currentUserId,
                                alreadyVoted: voted,
                              ),
                      child: Container(
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          gradient: voted ? kBiqoeGradient : null,
                          color: voted ? null : BiqoeColors.softBlue,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          voted ? '✓ Votado (${votes.length})' : 'Votar (${votes.length})',
                          style: GoogleFonts.poppins(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: voted ? Colors.white : BiqoeColors.primary),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GestureDetector(
                      onTap: destId.isEmpty ? null : () => context.push('/d/$destId'),
                      child: Container(
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                              color: BiqoeColors.primary.withValues(alpha: 0.3)),
                        ),
                        child: Text('Ver detalles',
                            style: GoogleFonts.poppins(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: BiqoeColors.primary)),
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
}

/// Desliza un mensaje hacia la derecha para responderle (y mantén pulsado
/// para el menú: responder / copiar / fijar).
class _SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  final VoidCallback onLongPress;
  final bool enabled;

  const _SwipeToReply({
    required this.child,
    required this.onReply,
    required this.onLongPress,
    required this.enabled,
  });

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  static const double _trigger = 56;
  double _dx = 0;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: widget.onLongPress,
      onHorizontalDragStart:
          widget.enabled ? (_) => setState(() => _dragging = true) : null,
      onHorizontalDragUpdate: widget.enabled
          ? (d) => setState(() => _dx = (_dx + d.delta.dx).clamp(0.0, 72.0))
          : null,
      onHorizontalDragEnd: widget.enabled
          ? (_) {
              final trigger = _dx >= _trigger;
              setState(() {
                _dx = 0;
                _dragging = false;
              });
              if (trigger) widget.onReply();
            }
          : null,
      onHorizontalDragCancel: widget.enabled
          ? () => setState(() {
                _dx = 0;
                _dragging = false;
              })
          : null,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Opacity(
            opacity: (_dx / _trigger).clamp(0.0, 1.0),
            child: Container(
              margin: const EdgeInsets.only(left: 6, bottom: 12),
              padding: const EdgeInsets.all(6),
              decoration: const BoxDecoration(
                  color: Color(0xFFE5E7EB), shape: BoxShape.circle),
              child: const Icon(Icons.reply_rounded, size: 18),
            ),
          ),
          AnimatedContainer(
            duration: _dragging ? Duration.zero : const Duration(milliseconds: 180),
            transform: Matrix4.translationValues(_dx, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
