import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';

import '../../services/notification_bootstrap.dart';
import '../../services/profile_guard_middleware.dart';
import '../../services/social_service.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/biqoe_ui.dart';
import '../../widgets/global_app_bar.dart';
import 'create_plan_sheet.dart';
import 'plan_cards.dart';
import 'post_plan_review_dialog.dart';

typedef PlanMap = Map<String, dynamic>;

enum HubFilter { popular, plans, events }

// Función auxiliar para capitalizar primera letra (meses y días)
String _capitalize(String text) {
  if (text.isEmpty) return text;
  return text[0].toUpperCase() + text.substring(1).toLowerCase();
}

class SocialHubScreen extends StatefulWidget {
  final String userId;
  const SocialHubScreen({super.key, required this.userId});

  @override
  State<SocialHubScreen> createState() => _SocialHubScreenState();
}

class _SocialHubScreenState extends State<SocialHubScreen> {
  final SocialService _service = SocialService();

  HubFilter _filter = HubFilter.popular;
  DateTime? _selectedDay;
  late Stream<QuerySnapshot<PlanMap>> _stream;

  // Variable para ocultar el botón en la pestaña eventos
  bool _canCreateEvents = false;

  @override
  void initState() {
    super.initState();
    _stream = _service.upcomingPlansStream();

    // Verificamos permisos de creación de eventos en segundo plano
    _service.canCreateEvents(widget.userId).then((canCreate) {
      if (mounted) setState(() => _canCreateEvents = canCreate);
    });

    // Permisos + token FCM + revisión de calificaciones pendientes (+24h).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      NotificationBootstrap.init(widget.userId);
      checkAndShowPendingPlanReviews(context, widget.userId);
    });
  }

  // ---------------------------------------------------------------------
  // FILTROS
  // ---------------------------------------------------------------------
  int _rank(PlanMap d) =>
      (d['supportRank'] as num?)?.toInt() ?? kDefaultSupportRank;

  int _count(PlanMap d) =>
      (d['membersCount'] as num?)?.toInt() ??
      (d['members'] as List?)?.length ??
      0;

  List<QueryDocumentSnapshot<PlanMap>> _visible(
      List<QueryDocumentSnapshot<PlanMap>> docs) {
    return docs.where((d) {
      final banned = (d.data()['bannedMembers'] as List?) ?? const [];
      return !banned.contains(widget.userId);
    }).toList();
  }

  // ---------------------------------------------------------------------
  // ACCIONES
  // ---------------------------------------------------------------------
  Future<void> _pickDate() async {
    await initializeDateFormatting('es_ES');
    if (!mounted) return;
    final result = await showModalBottomSheet<_DatePick>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CalendarSheet(initial: _selectedDay),
    );
    if (result == null) return;
    setState(() {
      _selectedDay = result.day;
      _stream = _service.upcomingPlansStream(day: result.day);
    });
  }

  Future<void> _onCreate() async {
    final uid = widget.userId;
    if (!mounted) return;

    String type = 'user_plan';

    // Si tiene permiso, le preguntamos qué quiere crear
    if (_canCreateEvents) {
      final choice = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
        builder: (sheetCtx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SheetHandle(),
                Text('¿Qué quieres crear?',
                    style: GoogleFonts.poppins(
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                        color: BiqoeColors.primary)),
                const SizedBox(height: 16),
                _ChoiceTile(
                  emoji: '🎟️',
                  title: 'Evento comercial',
                  subtitle: 'Con portada, precio y cupos',
                  onTap: () => Navigator.pop(sheetCtx, 'provider_event'),
                ),
                const SizedBox(height: 10),
                _ChoiceTile(
                  emoji: '🎉',
                  title: 'Plan normal',
                  subtitle: 'Un plan social con emoji',
                  onTap: () => Navigator.pop(sheetCtx, 'user_plan'),
                ),
              ],
            ),
          ),
        ),
      );
      if (choice == null || !mounted) return;
      type = choice;
    }

    // Fricción inteligente: Solo exigimos perfil completo si es un plan de usuario
    if (type == 'user_plan') {
      final ok = await ProfileGuardMiddleware.checkProfile(context, uid,
          action: ProfileAction.createPlan);
      if (!ok || !mounted) return;
    }

    // Abrimos la hoja correspondiente
    final planId = await showCreatePlanSheet(context, userId: uid, type: type);
    if (planId != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(type == 'user_plan'
            ? '¡Plan creado! 🎉'
            : '¡Evento publicado! 🎟️'),
      ));
      context.push('/plan/$planId');
    }
  }

  // ---------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    // Solo mostramos el FAB si NO estamos en Eventos, O si estamos en Eventos y TENEMOS permiso.
    final bool showFab = !(_filter == HubFilter.events && !_canCreateEvents);

    return Scaffold(
      backgroundColor: BiqoeColors.background,
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: showFab
          ? ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: BiqoeColors.primary,
                foregroundColor: Colors.white,
                elevation: 4,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30)),
              ),
              onPressed: _onCreate,
              icon:
                  const Icon(Icons.add_rounded, size: 20, color: Colors.white),
              label: Text('Crear',
                  style: GoogleFonts.poppins(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14)),
            )
          : null,
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                _buildHeader(),
                _buildChips(),
                Expanded(child: _buildFeed()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: _pickDate,
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: kSoftShadow,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_month_rounded,
                        color: BiqoeColors.primary, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _selectedDay == null
                            ? 'Cualquier fecha'
                            : formatDayLong(_selectedDay!),
                        style: GoogleFonts.poppins(
                          fontWeight: FontWeight.w600,
                          fontSize: 14.5,
                          color: BiqoeColors.primary,
                        ),
                      ),
                    ),
                    if (_selectedDay != null)
                      GestureDetector(
                        onTap: () => setState(() {
                          _selectedDay = null;
                          _stream = _service.upcomingPlansStream();
                        }),
                        child: Icon(Icons.close_rounded,
                            size: 20, color: Colors.grey[500]),
                      )
                    else
                      Icon(Icons.keyboard_arrow_down_rounded,
                          color: Colors.grey[500]),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          const ProfileBubble(size: 46),
        ],
      ),
    );
  }

  Widget _buildChips() {
    Widget chip(HubFilter f, String emoji, String label) {
      final selected = _filter == f;
      return Padding(
        padding: const EdgeInsets.only(right: 10),
        child: GestureDetector(
          onTap: () => setState(() => _filter = f),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            decoration: BoxDecoration(
              color: selected ? BiqoeColors.primary : Colors.white,
              borderRadius: BorderRadius.circular(22),
              boxShadow: selected
                  ? [
                      BoxShadow(
                          color: BiqoeColors.primary.withValues(alpha: 0.22),
                          blurRadius: 12,
                          offset: const Offset(0, 5))
                    ]
                  : kSoftShadow,
            ),
            child: Row(
              children: [
                Text(emoji, style: const TextStyle(fontSize: 15)),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: GoogleFonts.poppins(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                    color: selected ? Colors.white : BiqoeColors.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 62,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 8, 10, 10),
        children: [
          chip(HubFilter.popular, '⭐', 'Populares'),
          chip(HubFilter.plans, '🕺', 'Planes'),
          chip(HubFilter.events, '🎟️', 'Eventos'),
        ],
      ),
    );
  }

  Widget _buildFeed() {
    return StreamBuilder<QuerySnapshot<PlanMap>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return const EmptyState(
            emoji: '😕',
            title: 'No pudimos cargar los planes',
            subtitle: 'Revisa tu conexión e inténtalo de nuevo.',
          );
        }
        if (!snap.hasData) {
          return const Center(
              child: CircularProgressIndicator(color: BiqoeColors.primary));
        }

        final all = _visible(snap.data!.docs);
        final List<Widget> children = [];
        int shown = 0;

        Widget cardFor(QueryDocumentSnapshot<PlanMap> doc) {
          final data = doc.data();
          final isEvent = data['type'] == 'provider_event';
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: isEvent
                ? EventCard(
                    data: data, onTap: () => context.push('/plan/${doc.id}'))
                : PlanCard(
                    data: data, onTap: () => context.push('/plan/${doc.id}')),
          );
        }

        if (_filter == HubFilter.popular) {
          // 1) Fijados por el Soporte (supportRank < 99999), por rank.
          final pinned = all
              .where((d) => _rank(d.data()) < kDefaultSupportRank)
              .toList()
            ..sort((a, b) => _rank(a.data()).compareTo(_rank(b.data())));

          // 2) Top 10 por asistentes (sin repetir los fijados).
          final rest = all
              .where((d) => _rank(d.data()) >= kDefaultSupportRank)
              .toList()
            ..sort((a, b) => _count(b.data()).compareTo(_count(a.data())));
          final top = rest.take(10).toList();

          if (pinned.isNotEmpty) {
            children.addAll(pinned.map(cardFor));
          }
          if (top.isNotEmpty) {
            children.addAll(top.map(cardFor));
          }
          shown = pinned.length + top.length;
        } else {
          final type =
              _filter == HubFilter.plans ? 'user_plan' : 'provider_event';
          final list = all.where((d) => d.data()['type'] == type).toList();
          children.addAll(list.map(cardFor));
          shown = list.length;
        }

        // MANEJO DE ESTADOS VACÍOS
        if (shown == 0) {
          if (_selectedDay != null) {
            return EmptyState(
              emoji: '📅',
              title: 'No hay actividades para esta fecha',
              subtitle: 'Prueba con otro día o mira todo lo que viene.',
              actionLabel: 'Cambiar fecha',
              onAction: _pickDate,
            );
          }
          return EmptyState(
            emoji: _filter == HubFilter.events ? '🎟️' : '🌎',
            title: _filter == HubFilter.events
                ? 'Aún no hay eventos'
                : 'Aún no hay planes',
            subtitle: _filter == HubFilter.events
                ? 'No hay eventos oficiales todavía'
                : 'No hay planes, sé el primero en crear uno',
          );
        }

        return ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 110),
          children: children,
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// WIDGETS AUXILIARES DE SELECCIÓN Y MODALES
// ---------------------------------------------------------------------------

class _ChoiceTile extends StatelessWidget {
  final String emoji;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ChoiceTile(
      {required this.emoji,
      required this.title,
      required this.subtitle,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: BiqoeColors.softBlue,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Text(emoji, style: const TextStyle(fontSize: 32)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: GoogleFonts.poppins(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                            color: BiqoeColors.primary)),
                    Text(subtitle,
                        style: GoogleFonts.poppins(
                            fontSize: 12.5, color: Colors.grey[600])),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: BiqoeColors.primary),
            ],
          ),
        ),
      ),
    );
  }
}

class _DatePick {
  final DateTime? day; // null = "Cualquier fecha"
  const _DatePick(this.day);
}

class _CalendarSheet extends StatefulWidget {
  final DateTime? initial;
  const _CalendarSheet({this.initial});

  @override
  State<_CalendarSheet> createState() => _CalendarSheetState();
}

class _CalendarSheetState extends State<_CalendarSheet> {
  late DateTime _focused;

  @override
  void initState() {
    super.initState();
    _focused = widget.initial ?? DateTime.now();
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final first = DateTime(today.year, today.month, today.day);

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetHandle(),
              TableCalendar<dynamic>(
                locale: 'es_ES',
                firstDay: first,
                lastDay: first.add(const Duration(days: 730)),
                focusedDay: _focused.isBefore(first) ? first : _focused,
                startingDayOfWeek: StartingDayOfWeek.monday,
                calendarFormat: CalendarFormat.month,
                availableCalendarFormats: const {CalendarFormat.month: 'Mes'},
                selectedDayPredicate: (d) =>
                    widget.initial != null && isSameDay(widget.initial, d),
                onPageChanged: (f) => _focused = f,
                onDaySelected: (selected, focused) =>
                    Navigator.pop(context, _DatePick(selected)),
                headerStyle: HeaderStyle(
                  formatButtonVisible: false,
                  titleCentered: true,
                  titleTextFormatter: (date, locale) =>
                      _capitalize(DateFormat.yMMMM(locale).format(date)),
                  titleTextStyle: GoogleFonts.poppins(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: BiqoeColors.primary),
                  leftChevronIcon: const Icon(Icons.chevron_left,
                      color: BiqoeColors.primary),
                  rightChevronIcon: const Icon(Icons.chevron_right,
                      color: BiqoeColors.primary),
                ),
                calendarStyle: CalendarStyle(
                  selectedDecoration: const BoxDecoration(
                      color: BiqoeColors.primary, shape: BoxShape.circle),
                  todayDecoration: BoxDecoration(
                      color: BiqoeColors.accent.withValues(alpha: 0.35),
                      shape: BoxShape.circle),
                  todayTextStyle: const TextStyle(
                      color: BiqoeColors.primary, fontWeight: FontWeight.bold),
                ),
                daysOfWeekStyle: DaysOfWeekStyle(
                  dowTextFormatter: (date, locale) =>
                      _capitalize(DateFormat.E(locale).format(date)),
                ),
              ),
              const SizedBox(height: 8),
              SoftButton(
                label: 'Cualquier fecha',
                icon: Icons.all_inclusive_rounded,
                onPressed: () => Navigator.pop(context, const _DatePick(null)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
