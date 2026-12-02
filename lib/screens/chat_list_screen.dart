import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import 'package:google_fonts/google_fonts.dart';

// --- IMPORTS ---
import '../../../../services/chat_service.dart';
import '../services/current_user_profile.dart';
import '../utils/profile_utils.dart';
import '../widgets/biqoe_ui.dart';
import '../widgets/global_app_bar.dart';
import 'chat_detail_screen.dart';
// Ajusta esta ruta según donde hayas guardado la pantalla de proveedores
import '../screens/supplier/providers_list_screen.dart';

/// Lista de conversaciones: chats grupales de planes (activos y finalizados)
/// + los chats 1 a 1 con proveedores de siempre.
class ChatListScreen extends StatelessWidget {
  final String currentUserId;
  final bool isSupplier; // Para saber qué foto/nombre mostrar

  /// true cuando se usa como TAB "Mensajería" (muestra la burbuja de perfil
  /// y no tiene botón de volver). En false se comporta como antes.
  final bool showProfileBubble;

  const ChatListScreen({
    super.key,
    required this.currentUserId,
    this.isSupplier = false, // Por defecto es usuario
    this.showProfileBubble = false,
  });

  @override
  Widget build(BuildContext context) {
    const Color primaryColor = Color.fromRGBO(17, 48, 73, 1);

    void goToProviders() {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) =>
              ProvidersListScreen(currentUserId: currentUserId),
        ),
      );
    }

    final bool isGuest =
        currentUserId.isEmpty || currentUserId == 'guest' || biqoeIsGuest();

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        automaticallyImplyLeading: !showProfileBubble,
        title: Text(
          "Mensajes",
          style: GoogleFonts.poppins(
            color: primaryColor,
            fontWeight: FontWeight.bold,
            fontSize: 22,
          ),
        ),
        actions: [
          // Botón para iniciar nueva conversación con un proveedor
          if (!isSupplier && !isGuest)
            IconButton(
              onPressed: goToProviders,
              icon: Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: Color(0xFFF3F7FE),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  HugeIcons.strokeRoundedMessageAdd01,
                  color: primaryColor,
                  size: 20,
                ),
              ),
              tooltip: "Escribir a un proveedor",
            ),
          if (showProfileBubble)
            const Padding(
              padding: EdgeInsets.only(right: 16, left: 4),
              child: Center(child: ProfileBubble()),
            )
          else
            const SizedBox(width: 8),
        ],
      ),
      body: isGuest
          ? EmptyState(
              emoji: '💬',
              title: 'Inicia sesión para chatear',
              subtitle:
                  'Tus grupos de planes y conversaciones aparecerán aquí.',
              actionLabel: 'Iniciar sesión',
              onAction: () => context.go('/login'),
            )
          : _buildList(context, goToProviders),
    );
  }

  Widget _buildList(BuildContext context, VoidCallback goToProviders) {
    final chatService = ChatService();

    return StreamBuilder<QuerySnapshot>(
      stream: chatService.getChats(currentUserId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center();
        }

        if (snapshot.hasError) {
          return const EmptyState(
            emoji: '😕',
            title: 'No pudimos cargar tus mensajes',
            subtitle: 'Revisa tu conexión e inténtalo de nuevo.',
          );
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return _buildEmptyState(context, goToProviders);
        }

        // Separamos activos y finalizados (planes con +15 días).
        final active = <QueryDocumentSnapshot>[];
        final finished = <QueryDocumentSnapshot>[];
        for (final doc in snapshot.data!.docs) {
          final data = doc.data() as Map<String, dynamic>;
          final expired = data['isGroup'] == true &&
              isPlanChatExpired(toDateTime(data['planDate']));
          (expired ? finished : active).add(doc);
        }

        final List<Widget> children = [];
        for (final doc in active) {
          children.add(_buildChatTile(context, doc, expired: false));
        }
        if (finished.isNotEmpty) {
          children.add(Padding(
            padding: const EdgeInsets.fromLTRB(4, 22, 4, 6),
            child: Text(
              'Finalizados · solo lectura',
              style: GoogleFonts.poppins(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey[500]),
            ),
          ));
          for (final doc in finished) {
            children.add(_buildChatTile(context, doc, expired: true));
          }
        }

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: children,
            ),
          ),
        );
      },
    );
  }

  Widget _buildChatTile(BuildContext context, QueryDocumentSnapshot doc,
      {required bool expired}) {
    const Color primaryColor = Color.fromRGBO(17, 48, 73, 1);
    final data = doc.data() as Map<String, dynamic>;
    final bool isGroup = data['isGroup'] == true;

    // Lógica para determinar qué nombre/foto mostrar
    String otherName;
    String otherImage;
    String emoji = '';
    if (isGroup) {
      otherName = (data['groupName'] ?? 'Plan').toString();
      otherImage = (data['groupImage'] ?? '').toString();
      emoji = (data['groupEmoji'] ?? '').toString();
    } else {
      otherName = isSupplier
          ? (data['userName'] ?? 'Usuario')
          : (data['supplierName'] ?? 'Proveedor');
      otherImage = isSupplier
          ? (data['userImage'] ?? '')
          : (data['supplierImage'] ?? '');
    }

    // Formato de hora (CORREGIDO: antes comparaba solo el día del mes)
    String time = '';
    final date = toDateTime(data['lastMessageTime']);
    if (date != null) {
      time = sameDay(date, DateTime.now())
          ? DateFormat('HH:mm').format(date)
          : DateFormat('dd/MM').format(date);
    }

    final String lastMessage = (data['lastMessage'] ?? '').toString();
    final memberCount = (data['membersCount'] as num?)?.toInt();

    return Opacity(
      opacity: expired ? 0.65 : 1,
      child: InkWell(
        onTap: () {
          // rootNavigator: true para tapar la BottomBar
          Navigator.of(context, rootNavigator: true).push(
            MaterialPageRoute(
              builder: (context) => ChatDetailScreen(
                chatId: doc.id,
                otherName: otherName,
                otherImage: otherImage,
                currentUserId: currentUserId,
              ),
            ),
          );
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12.0),
          child: Row(
            children: [
              // Avatar
              Container(
                width: 55,
                height: 55,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.grey.shade100),
                  color: isGroup ? const Color(0xFFF3F7FE) : Colors.grey[50],
                ),
                child: ClipOval(
                  child: emoji.isNotEmpty
                      ? Center(
                          child: Text(emoji, style: const TextStyle(fontSize: 28)))
                      : otherImage.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: otherImage,
                              fit: BoxFit.cover,
                              placeholder: (c, u) =>
                                  Container(color: Colors.grey[100]),
                              errorWidget: (c, u, e) => const Icon(Icons.person,
                                  color: Colors.grey),
                            )
                          : Center(
                              child: Text(
                                otherName.isNotEmpty
                                    ? otherName[0].toUpperCase()
                                    : '?',
                                style: GoogleFonts.poppins(
                                    color: primaryColor,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 20),
                              ),
                            ),
                ),
              ),

              const SizedBox(width: 15),

              // Info Textos
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            otherName,
                            style: GoogleFonts.poppins(
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                              color: Colors.black87,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          time,
                          style: GoogleFonts.poppins(
                            fontSize: 12,
                            color: Colors.grey[400],
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (isGroup)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: expired
                                  ? Colors.grey[200]
                                  : BiqoeColors.accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              expired
                                  ? 'Finalizado'
                                  : (memberCount != null
                                      ? 'Grupo · $memberCount'
                                      : 'Grupo'),
                              style: GoogleFonts.poppins(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: BiqoeColors.primary),
                            ),
                          ),
                        Expanded(
                          child: Text(
                            lastMessage.isEmpty
                                ? 'Inicia la conversación'
                                : lastMessage,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.poppins(
                              fontSize: 14,
                              color: Colors.grey[600],
                              height: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, VoidCallback onActionTap) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(25),
              decoration: const BoxDecoration(
                color: Color(0xFFF3F7FE),
                shape: BoxShape.circle,
              ),
              child: const Icon(HugeIcons.strokeRoundedMessage02,
                  size: 60, color: Color.fromRGBO(17, 48, 73, 0.4)),
            ),
            const SizedBox(height: 25),
            Text(
              "No tienes mensajes aún",
              style: GoogleFonts.poppins(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: const Color.fromRGBO(17, 48, 73, 1)),
            ),
            const SizedBox(height: 10),
            Text(
              showProfileBubble
                  ? "Únete a un plan y chatea con tu grupo"
                  : "Comienza una nueva conversación",
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(
                  color: Colors.grey[500], fontSize: 14, height: 1.5),
            ),
            const SizedBox(height: 30),
            if (showProfileBubble)
              GradientButton(
                label: 'Explorar planes',
                expand: true,
                onPressed: () => context.go('/'),
              )
            else if (!isSupplier)
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: onActionTap,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color.fromRGBO(17, 48, 73, 1),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15)),
                    elevation: 0,
                  ),
                  child: Text(
                    "Explorar",
                    style: GoogleFonts.poppins(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              )
          ],
        ),
      ),
    );
  }
}
