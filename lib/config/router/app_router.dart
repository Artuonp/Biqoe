import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:async';

// PANTALLAS PRINCIPALES
import '../../main_screen.dart';
import '../../login_screen.dart';
import '../../register_screen.dart';
import '../../screens/supplier/destination_detail_screen.dart';
import '../../screens/search_screen.dart';
import '../../widgets/update_checker.dart';
import '../../guest_screen.dart';
import '../../password_reset_screen.dart';

// PANTALLAS DEL HOME
import '../../bookings_screen.dart';
import '../../saved_destinations_screen.dart';
import '../../settings_screen.dart';
import '../../search_results_screen.dart';
import '../../restaurants_screen.dart';
import '../../destinations_screen.dart';
import '../../filter_screen.dart';

// PANTALLAS DE CONFIGURACIÓN
import '../../account_screen.dart';
import '../../terms_conditions_screen.dart';
import '../../support_screen.dart';
import '../../biqoe_team_screen.dart';

// PANTALLAS DE CHAT
import '../../screens/chat_list_screen.dart';

// DASHBOARD DE PROVEEDOR
import '../../screens/supplier/supplier_dashboard_layout.dart';
import '../../screens/supplier/manifest_screen.dart';
import '../../screens/supplier/manual_booking_screen.dart';
import '../../screens/supplier/customer_detail_screen.dart';

// PERFIL PÚBLICO
import '../../screens/supplier/provider_profile_screen.dart';

// WIDGET RESPONSIVO
import '../../widgets/responsive_scaffold.dart';

// HUB SOCIAL, PERFIL PÚBLICO (nuevo)
import '../../screens/social/social_hub_screen.dart';
import '../../screens/social/plan_detail_screen.dart';
import '../../screens/profile/public_profile_screen.dart';
import '../../screens/profile/edit_profile_screen.dart';

// =====================================================================
// 🔥 EL BYPASS DEFINITIVO PARA SAFARI / APPLE 🔥
// Firebase Auth colapsa en Safari al pedir el 'currentUser' si el
// navegador bloquea las cookies. Esta función atrapa ese colapso letal.
// =====================================================================
User? get _safeCurrentUser {
  try {
    return FirebaseAuth.instance.currentUser;
  } catch (e) {
    return null;
  }
}

// ── Notifier seguro para authStateChanges (web + nativo, incluye Safari) ─────
class _SafeAuthNotifier extends ChangeNotifier {
  StreamSubscription<User?>? _sub;

  _SafeAuthNotifier() {
    try {
      _sub = FirebaseAuth.instance.authStateChanges().listen(
        (_) {
          try {
            notifyListeners();
          } catch (_) {}
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

// Instancia global — se crea una vez al iniciar la app
final _safeAuthNotifier = _SafeAuthNotifier();

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<NavigatorState> _shellNavigatorKey =
    GlobalKey<NavigatorState>();

final GoRouter appRouter = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: '/',
  refreshListenable: _safeAuthNotifier,
  redirect: (context, state) {
    final user = _safeCurrentUser;
    final bool isLoggedIn = user != null;
    final bool isAnon = user?.isAnonymous ?? false;
    final path = state.matchedLocation;

    // RUTAS PÚBLICAS ESTRICTAS
    final publicRoutes = [
      '/',
      '/login',
      '/login-form',
      '/register',
      '/guest',
      '/forgot-password'
    ];

    if (!isLoggedIn) {
      if (path == '/') return '/login';
      if (publicRoutes.contains(path)) return null;

      final isProtectedRoute = path.startsWith('/bookings') ||
          path.startsWith('/saved') ||
          path.startsWith('/settings') ||
          path.startsWith('/account') ||
          path.startsWith('/verify') ||
          path.startsWith('/supplier') ||
          path.startsWith('/chats') ||
          path == '/messages' ||
          path == '/profile' ||
          path.startsWith('/profile/') ||
          path.startsWith('/plan/') ||
          path.startsWith('/admin');

      if (isProtectedRoute) {
        return '/login';
      }

      return null;
    }

    if (isLoggedIn && !isAnon) {
      if (path == '/login' ||
          path == '/login-form' ||
          path == '/register' ||
          path == '/guest') {
        return '/';
      }
    }

    return null;
  },
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) {
        return ResponsiveScaffold(navigationShell: navigationShell);
      },
      // ORDEN = ORDEN DE LOS ÍCONOS DE LA BARRA INFERIOR (responsive_scaffold)
      branches: [
        // 0 · MAPA / PLANES (Hub Social) — pantalla de inicio
        StatefulShellBranch(
          navigatorKey: _shellNavigatorKey,
          routes: [
            GoRoute(
              path: '/',
              name: 'home',
              pageBuilder: (context, state) {
                final String safeUid = _safeCurrentUser?.uid ?? 'guest';
                return NoTransitionPage(
                  child: UpdateChecker(
                    child: SocialHubScreen(userId: safeUid),
                  ),
                );
              },
            ),
          ],
        ),
        // 1 · MENSAJERÍA
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/messages',
              name: 'messages',
              pageBuilder: (context, state) {
                final uid = _safeCurrentUser?.uid ?? '';
                return NoTransitionPage(
                  child: ChatListScreen(
                    currentUserId: uid,
                    isSupplier: false,
                    showProfileBubble: true,
                  ),
                );
              },
            ),
          ],
        ),
        // 2 · EXPLORAR (el marketplace de siempre + lista de destinos con la nueva barra)
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/explore',
              name: 'explore',
              pageBuilder: (context, state) {
                final String safeUid = _safeCurrentUser?.uid ?? 'guest';
                return NoTransitionPage(
                  child: SearchScreen(userId: safeUid, destinations: const []),
                );
              },
            ),
            GoRoute(
              path: '/destinations-list',
              name: 'destinations_list',
              builder: (context, state) {
                final args = (state.extra as Map<String, dynamic>?) ?? const {};
                final String safeUid = _safeCurrentUser?.uid ?? 'guest';
                return DestinationsScreen(
                  userId: (args['userId'] ?? safeUid).toString(),
                  destinations:
                      List<String>.from(args['destinations'] ?? const []),
                  initialCategories: List<String>.from(
                      args['initialCategories'] ?? const ['Todas']),
                  initialLocation:
                      (args['initialLocation'] ?? 'Todas').toString(),
                  sortOption: (args['sortOption'] as num?)?.toInt() ?? 0,
                  searchText: (args['searchText'] ?? '').toString(),
                );
              },
            ),
          ],
        ),
        // 3 · MIS RESERVAS
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/bookings',
              name: 'bookings',
              pageBuilder: (context, state) {
                final uid = _safeCurrentUser?.uid ?? '';
                return NoTransitionPage(
                  child: BookingsScreen(userId: uid),
                );
              },
            ),
          ],
        ),
      ],
    ),

    // --- PANTALLAS SECUNDARIAS QUE ANTES ERAN TABS (ahora sin barra inferior) ---
    GoRoute(
      path: '/settings',
      name: 'settings',
      builder: (context, state) => SettingsScreen(
          userId: _safeCurrentUser?.uid ?? '', savedDestinations: const []),
    ),
    GoRoute(
      path: '/saved',
      name: 'saved',
      builder: (context, state) =>
          SavedDestinationsScreen(userId: _safeCurrentUser?.uid ?? ''),
    ),

    // --- RUTAS EXTERNAS ---
    GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
    GoRoute(
        path: '/login-form',
        builder: (context, state) => const LoginFormScreen()),
    GoRoute(
        path: '/register', builder: (context, state) => const RegisterScreen()),
    GoRoute(path: '/guest', builder: (context, state) => const GuestScreen()),
    GoRoute(
      path: '/forgot-password',
      builder: (context, state) {
        final email = state.extra as String?;
        return PasswordResetScreen(email: email ?? '');
      },
    ),
    GoRoute(
      path: '/search-results',
      builder: (context, state) =>
          SearchResultsScreen(userId: _safeCurrentUser?.uid ?? ''),
    ),
    GoRoute(
      path: '/filter',
      builder: (context, state) {
        final args = state.extra as Map<String, dynamic>;
        return FilterScreen(
          userId: args['userId'],
          destinations: List<String>.from(args['destinations'] ?? []),
          selectedCategories:
              List<String>.from(args['selectedCategories'] ?? []),
          selectedLocation: args['selectedLocation'] ?? 'Todas',
          searchText: args['searchText'] ?? '',
        );
      },
    ),
    GoRoute(
      path: '/restaurants',
      builder: (context, state) =>
          RestaurantsScreen(userId: _safeCurrentUser?.uid ?? ''),
    ),
    GoRoute(
      path: '/d/:id',
      name: 'destination_detail',
      builder: (context, state) {
        final String? id = state.pathParameters['id'];
        final user = _safeCurrentUser;
        final String userId = user?.uid ?? 'guest';
        return DestinationDetailScreen(
          destinationId: id ?? '',
          userId: userId,
        );
      },
    ),
    // '/chats' se mantiene por compatibilidad (notificaciones, enlaces
    // antiguos): redirige al tab de Mensajería.
    GoRoute(path: '/chats', redirect: (context, state) => '/messages'),

    // --- PERFIL PÚBLICO Y PLANES ---
    // IMPORTANTE: deben ir ANTES de '/:providerSlug/:activitySlug' y '/:slug'.
    // '/profile/edit' va antes que '/profile/:uid'.
    GoRoute(
      path: '/profile/edit',
      builder: (context, state) =>
          EditProfileScreen(userId: _safeCurrentUser?.uid ?? ''),
    ),
    GoRoute(
      path: '/profile/:uid',
      builder: (context, state) {
        final myUid = _safeCurrentUser?.uid ?? '';
        final param = state.pathParameters['uid'] ?? '';
        final target = param == 'me' ? myUid : param;
        return PublicProfileScreen(userId: target, currentUserId: myUid);
      },
    ),
    GoRoute(
      path: '/plan/:id',
      builder: (context, state) => PlanDetailScreen(
        planId: state.pathParameters['id'] ?? '',
        userId: _safeCurrentUser?.uid ?? '',
      ),
    ),
    GoRoute(
        path: '/account',
        builder: (context, state) =>
            AccountScreen(userId: _safeCurrentUser?.uid ?? '')),
    GoRoute(
        path: '/terms',
        builder: (context, state) => const TermsConditionsScreen()),
    GoRoute(
        path: '/support', builder: (context, state) => const SupportScreen()),
    GoRoute(
        path: '/admin/team',
        builder: (context, state) =>
            BiqoeTeamScreen(userId: _safeCurrentUser?.uid ?? '')),
    GoRoute(
      path: '/supplier/dashboard',
      builder: (context, state) =>
          SupplierDashboardLayout(userId: _safeCurrentUser?.uid ?? ''),
    ),
    GoRoute(
      path: '/supplier/manifest',
      builder: (context, state) {
        final args = state.extra as Map<String, dynamic>;
        final String currentUserId = _safeCurrentUser?.uid ?? '';
        return ManifestScreen(
          supplierId: currentUserId,
          date: args['date'] as DateTime,
          tripName: args['tripName'] as String,
          tripId: args['tripId'] as String?,
        );
      },
    ),
    GoRoute(
      path: '/supplier/manual-booking',
      builder: (context, state) {
        final supplierIdFromExtra = state.extra as String?;
        final currentId = _safeCurrentUser?.uid ?? '';
        return ManualBookingScreen(
            supplierId: supplierIdFromExtra ?? currentId);
      },
    ),
    GoRoute(
      path: '/supplier/customer/detail',
      builder: (context, state) {
        final clientData = state.extra as Map<String, dynamic>;
        return CustomerDetailScreen(clientData: clientData);
      },
    ),

    // ==================================================
    // 🔥 RUTA DE ACTIVIDAD POR SLUG: /{proveedor}/{actividad} 🔥
    // ==================================================
    GoRoute(
      path: '/:providerSlug/:activitySlug',
      builder: (context, state) {
        final providerSlug = state.pathParameters['providerSlug'] ?? '';
        final activitySlug = state.pathParameters['activitySlug'] ?? '';
        final currentUserId = _safeCurrentUser?.uid ?? 'guest';

        return _ActivityBySlugScreen(
          providerSlug: providerSlug,
          activitySlug: activitySlug,
          currentUserId: currentUserId,
        );
      },
    ),

    // ==================================================
    // 🔥 RUTA DEL PERFIL DEL PROVEEDOR BLINDADA 🔥
    // ==================================================
    GoRoute(
      path: '/:slug',
      builder: (context, state) {
        final slug = state.pathParameters['slug'];
        final currentUserId = _safeCurrentUser?.uid ?? 'guest';

        if (slug == null || slug.isEmpty) {
          return const LoginScreen();
        }

        return ProviderProfileScreen(
          slug: slug,
          currentUserId: currentUserId,
        );
      },
    ),
  ],
);

// ===========================================================================
// Widget que resuelve /{providerSlug}/{activitySlug} → DestinationDetailScreen
// ===========================================================================
class _ActivityBySlugScreen extends StatefulWidget {
  final String providerSlug;
  final String activitySlug;
  final String currentUserId;

  const _ActivityBySlugScreen({
    required this.providerSlug,
    required this.activitySlug,
    required this.currentUserId,
  });

  @override
  State<_ActivityBySlugScreen> createState() => _ActivityBySlugScreenState();
}

class _ActivityBySlugScreenState extends State<_ActivityBySlugScreen> {
  String? _destinationId;
  bool _loading = true;
  bool _notFound = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  /// Normaliza un string igual que la función _toSlug en destination_detail_screen.
  String _normalize(String text) {
    const Map<String, String> accents = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'à': 'a',
      'è': 'e',
      'ì': 'i',
      'ò': 'o',
      'ù': 'u',
      'ä': 'a',
      'ë': 'e',
      'ï': 'i',
      'ö': 'o',
      'ü': 'u',
      'â': 'a',
      'ê': 'e',
      'î': 'i',
      'ô': 'o',
      'û': 'u',
      'ã': 'a',
      'õ': 'o',
      'ñ': 'n',
      'Á': 'a',
      'É': 'e',
      'Í': 'i',
      'Ó': 'o',
      'Ú': 'u',
      'À': 'a',
      'È': 'e',
      'Ì': 'i',
      'Ò': 'o',
      'Ù': 'u',
      'Ä': 'a',
      'Ë': 'e',
      'Ï': 'i',
      'Ö': 'o',
      'Ü': 'u',
      'Â': 'a',
      'Ê': 'e',
      'Î': 'i',
      'Ô': 'o',
      'Û': 'u',
      'Ã': 'a',
      'Õ': 'o',
      'Ñ': 'n',
    };
    String result = text;
    accents.forEach((k, v) => result = result.replaceAll(k, v));
    return result
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  Future<void> _resolve() async {
    try {
      final slugsDoc = await FirebaseFirestore.instance
          .collection('metadata')
          .doc('slugs')
          .get();

      if (!slugsDoc.exists) {
        if (mounted) {
          setState(() {
            _loading = false;
            _notFound = true;
          });
        }
        return;
      }

      final mapping =
          Map<String, dynamic>.from(slugsDoc.data()?['mapping'] ?? {});
      final supplierId = mapping[widget.providerSlug]?.toString();

      if (supplierId == null || supplierId.isEmpty) {
        if (mounted) {
          setState(() {
            _loading = false;
            _notFound = true;
          });
        }
        return;
      }

      final snap = await FirebaseFirestore.instance
          .collection('destinos')
          .where('supplierId', isEqualTo: supplierId)
          .get();

      String? foundId;
      for (final doc in snap.docs) {
        final nombre = doc.data()['nombre']?.toString() ?? '';
        if (_normalize(nombre) == widget.activitySlug) {
          foundId = doc.id;
          break;
        }
      }

      if (mounted) {
        setState(() {
          _destinationId = foundId;
          _loading = false;
          _notFound = foundId == null;
        });
      }
    } catch (e) {
      debugPrint('Error resolviendo link de actividad: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _notFound = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: Color(0xFFF8F9FD),
        body: Center(
          child:
              CircularProgressIndicator(color: Color.fromRGBO(17, 48, 73, 1)),
        ),
      );
    }

    if (_notFound || _destinationId == null) {
      return Scaffold(
        backgroundColor: const Color(0xFFF8F9FD),
        appBar: AppBar(
            backgroundColor: Colors.white,
            elevation: 0,
            leading: BackButton(
                color: const Color.fromRGBO(17, 48, 73, 1),
                onPressed: () => context.go('/'))),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.explore_off, size: 60, color: Colors.grey),
              const SizedBox(height: 16),
              Text(
                'Actividad no encontrada',
                style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey[700]),
              ),
              const SizedBox(height: 8),
              Text(
                'El link puede haber cambiado o la actividad ya no está disponible.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 13,
                    color: Colors.grey[500]),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color.fromRGBO(17, 48, 73, 1),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12))),
                onPressed: () => context.go('/'),
                child: const Text('Ir al inicio',
                    style:
                        TextStyle(fontFamily: 'Poppins', color: Colors.white)),
              ),
            ],
          ),
        ),
      );
    }

    return DestinationDetailScreen(
      destinationId: _destinationId!,
      userId: widget.currentUserId,
    );
  }
}

class GoRouterRefreshStream extends ChangeNotifier {
  GoRouterRefreshStream(Stream<dynamic> stream) {
    notifyListeners();
    _subscription = stream.asBroadcastStream().listen((_) => notifyListeners());
  }
  late final StreamSubscription<dynamic> _subscription;
  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}
