import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/current_user_profile.dart';
import '../../services/profile_guard_middleware.dart';
import '../../services/social_service.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/avatar_stack.dart';
import '../../widgets/biqoe_ui.dart';
import '../chat_detail_screen.dart';

/// Detalle de un plan/evento: info, asistentes y botón para unirse / abrir chat.
/// (El PDF no lo describe, pero es necesario: es donde ocurre el "unirse".)
class PlanDetailScreen extends StatefulWidget {
  final String planId;
  final String userId;
  const PlanDetailScreen(
      {super.key, required this.planId, required this.userId});

  @override
  State<PlanDetailScreen> createState() => _PlanDetailScreenState();
}

class _PlanDetailScreenState extends State<PlanDetailScreen> {
  final SocialService _service = SocialService();
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _stream;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _stream = _service.watchPlan(widget.planId);
    CurrentUserProfile.ensureLoaded(widget.userId);
  }

  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _join(Map<String, dynamic> plan) async {
    if (_busy) return;
    final ok = await ProfileGuardMiddleware.checkProfile(context, widget.userId,
        action: ProfileAction.joinPlan);
    if (!ok || !mounted) return;

    setState(() => _busy = true);
    try {
      await CurrentUserProfile.ensureLoaded(widget.userId);
      final me = CurrentUserProfile.data.value;
      final result = await _service.joinPlan(
        planId: widget.planId,
        userId: widget.userId,
        userName: userFullName(me) ?? 'Viajero',
        userImage: userPhoto(me),
      );
      if (!mounted) return;
      switch (result) {
        case JoinResult.joined:
          _snack('¡Te uniste al plan! 🎉');
          break;
        case JoinResult.alreadyMember:
          _snack('Ya eres parte de este plan.');
          break;
        case JoinResult.full:
          _snack('Este plan ya está completo.');
          break;
        case JoinResult.banned:
          _snack('No puedes unirte a este plan.');
          break;
        case JoinResult.closed:
          _snack('Este plan ya comenzó o finalizó.');
          break;
        case JoinResult.notFound:
          _snack('Este plan ya no existe.');
          break;
      }
    } catch (e) {
      debugPrint('join error: $e');
      if (mounted) _snack('No se pudo completar. Inténtalo de nuevo.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text('¿Salir del plan?',
            style: GoogleFonts.poppins(fontWeight: FontWeight.bold)),
        content: Text('Dejarás de ver el chat del grupo.',
            style: GoogleFonts.poppins(fontSize: 14)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Salir',
                  style: TextStyle(color: BiqoeColors.danger))),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final me = CurrentUserProfile.data.value;
      await _service.leavePlan(
          planId: widget.planId,
          userId: widget.userId,
          userName: userFullName(me) ?? 'Viajero');
    } catch (e) {
      if (mounted) _snack('No se pudo salir del plan.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openChat(Map<String, dynamic> plan) {
    final isEvent = plan['type'] == 'provider_event';
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => ChatDetailScreen(
          chatId: widget.planId,
          otherName: (plan['title'] ?? 'Plan').toString(),
          otherImage: isEvent ? (plan['coverImage'] ?? '').toString() : '',
          currentUserId: widget.userId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        Widget scaffold(Widget body) => Scaffold(
              backgroundColor: BiqoeColors.background,
              appBar: AppBar(
                backgroundColor: BiqoeColors.background,
                elevation: 0,
                scrolledUnderElevation: 0,
                leading: IconButton(
                  icon:
                      const Icon(Icons.arrow_back, color: BiqoeColors.primary),
                  onPressed: () =>
                      context.canPop() ? context.pop() : context.go('/'),
                ),
              ),
              body: body,
            );

        if (snap.hasError) {
          return scaffold(const EmptyState(
              emoji: '😕',
              title: 'No pudimos abrir este plan',
              subtitle: 'Puede que ya no exista o no tengas acceso.'));
        }
        if (!snap.hasData) {
          return scaffold(const Center(
              child: CircularProgressIndicator(color: BiqoeColors.primary)));
        }
        if (!snap.data!.exists) {
          return scaffold(const EmptyState(
              emoji: '🫥',
              title: 'Este plan ya no existe',
              subtitle: 'Explora otros planes y eventos en el mapa.'));
        }

        final plan = snap.data!.data()!;
        return scaffold(_buildContent(plan));
      },
    );
  }

  Widget _buildContent(Map<String, dynamic> plan) {
    final uid = widget.userId;
    final isEvent = plan['type'] == 'provider_event';
    final title = (plan['title'] ?? '').toString();
    final desc = (plan['description'] ?? '').toString();
    final emoji = (plan['emoji'] ?? '🎉').toString();
    final cover = (plan['coverImage'] ?? '').toString();
    final date = toDateTime(plan['date']);
    final max = (plan['maxAttendees'] as num?)?.toInt() ?? 0;
    final members = List<String>.from(plan['members'] ?? const []);
    final banned = List<String>.from(plan['bannedMembers'] ?? const []);
    final total = (plan['membersCount'] as num?)?.toInt() ?? members.length;
    final creatorId = (plan['creatorId'] ?? '').toString();
    final creatorName = (plan['creatorName'] ?? '').toString();
    final creatorImage = (plan['creatorImage'] ?? '').toString();
    final price = (plan['price'] as num?)?.toDouble() ?? 0;
    final profiles = plan['memberProfiles'] is Map
        ? Map<String, dynamic>.from(plan['memberProfiles'] as Map)
        : <String, dynamic>{};

    final isMember = members.contains(uid);
    final isCreator = creatorId == uid;
    final isBanned = banned.contains(uid);
    final full = max > 0 && total >= max;
    final started = date != null && DateTime.now().isAfter(date);

    Widget action;
    if (isMember) {
      action = Column(
        children: [
          GradientButton(
            label: 'Abrir chat del grupo',
            icon: Icons.chat_bubble_rounded,
            expand: true,
            onPressed: () => _openChat(plan),
          ),
          if (!isCreator) ...[
            const SizedBox(height: 10),
            SoftButton(
              label: 'Salir del plan',
              icon: Icons.logout_rounded,
              color: BiqoeColors.danger,
              onPressed: _busy ? null : _leave,
            ),
          ],
        ],
      );
    } else if (isBanned) {
      action = const _InfoBanner('No puedes unirte a este plan.');
    } else if (started) {
      action = const _InfoBanner('Este plan ya comenzó o finalizó.');
    } else if (full) {
      action = const _InfoBanner('Este plan ya está completo.');
    } else {
      action = GradientButton(
        label: isEvent && price > 0
            ? 'Unirme · \$${price.toStringAsFixed(price % 1 == 0 ? 0 : 2)}'
            : 'Unirme al plan',
        icon: Icons.group_add_rounded,
        expand: true,
        loading: _busy,
        onPressed: () => _join(plan),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
          children: [
            // Cabecera
            if (isEvent && cover.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: AspectRatio(
                  aspectRatio: 16 / 10,
                  child: CachedNetworkImage(
                    imageUrl: cover,
                    fit: BoxFit.cover,
                    errorWidget: (c, u, e) =>
                        Container(color: Colors.grey[200]),
                  ),
                ),
              )
            else
              Container(
                height: 150,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: kSoftShadow,
                ),
                child: Text(isEvent ? '🎟️' : emoji,
                    style: const TextStyle(fontSize: 76)),
              ),
            const SizedBox(height: 20),
            Text(title,
                style: GoogleFonts.poppins(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: BiqoeColors.primary,
                    height: 1.2)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _InfoChip(
                    icon: Icons.event_rounded,
                    text: date == null
                        ? 'Fecha por confirmar'
                        : formatPlanDate(date)),
                if (isEvent)
                  _InfoChip(
                      icon: Icons.sell_rounded,
                      text: price <= 0
                          ? 'Gratis'
                          : '\$${price.toStringAsFixed(price % 1 == 0 ? 0 : 2)}'),
                _InfoChip(
                    icon: Icons.group_rounded,
                    text: max > 0
                        ? '$total/$max asistente(s)'
                        : '$total asistente(s)'),
              ],
            ),
            const SizedBox(height: 22),

            // Organizador
            GestureDetector(
              onTap: isEvent || creatorId.isEmpty
                  ? null
                  : () => context.push('/profile/$creatorId'),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: kSoftShadow,
                ),
                child: Row(
                  children: [
                    BiqoeAvatar(
                        imageUrl: creatorImage,
                        name: creatorName,
                        size: 46,
                        borderColor: BiqoeColors.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Organiza',
                              style: GoogleFonts.poppins(
                                  fontSize: 11.5, color: Colors.grey[500])),
                          Text(
                              isEvent
                                  ? creatorName
                                  : publicDisplayName(creatorName),
                              style: GoogleFonts.poppins(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                  color: BiqoeColors.primary)),
                        ],
                      ),
                    ),
                    if (!isEvent)
                      Icon(Icons.chevron_right_rounded,
                          color: Colors.grey[400]),
                  ],
                ),
              ),
            ),

            if (desc.isNotEmpty) ...[
              const SizedBox(height: 22),
              Text('De qué va',
                  style: GoogleFonts.poppins(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: BiqoeColors.primary)),
              const SizedBox(height: 8),
              Text(desc,
                  style: GoogleFonts.poppins(
                      fontSize: 14, height: 1.6, color: Colors.grey[700])),
            ],

            // Asistentes
            const SizedBox(height: 26),
            Text('Asistentes',
                style: GoogleFonts.poppins(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: BiqoeColors.primary)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 14,
              children: [
                for (final m in members)
                  GestureDetector(
                    onTap: () => context.push('/profile/$m'),
                    child: SizedBox(
                      width: 68,
                      child: Column(
                        children: [
                          BiqoeAvatar(
                            imageUrl:
                                ((profiles[m] as Map?)?['i'] ?? '').toString(),
                            name:
                                ((profiles[m] as Map?)?['n'] ?? '').toString(),
                            size: 54,
                            borderColor: m == creatorId
                                ? BiqoeColors.accent
                                : Colors.white,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            publicDisplayName(
                                ((profiles[m] as Map?)?['n'] ?? '').toString()),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.poppins(
                                fontSize: 11.5, color: Colors.grey[700]),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 30),
            action,
          ],
        ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoChip({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: kSoftShadow,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: BiqoeColors.primary),
          const SizedBox(width: 6),
          Text(text,
              style: GoogleFonts.poppins(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: BiqoeColors.primary)),
        ],
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  final String text;
  const _InfoBanner(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.grey[200],
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(text,
          textAlign: TextAlign.center,
          style: GoogleFonts.poppins(color: Colors.grey[700], fontSize: 13.5)),
    );
  }
}
