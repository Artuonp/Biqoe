import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Igual que `_safeCurrentUser` de tu router: Safari puede lanzar
/// excepciones al pedir currentUser.
User? biqoeSafeUser() {
  try {
    return FirebaseAuth.instance.currentUser;
  } catch (_) {
    return null;
  }
}

String biqoeSafeUid() => biqoeSafeUser()?.uid ?? '';

bool biqoeIsGuest() {
  final u = biqoeSafeUser();
  return u == null || u.isAnonymous;
}

/// Caché en memoria del documento usuarios/{uid} del usuario actual.
/// Evita que cada pantalla (burbuja de perfil, chat, crear plan...)
/// haga su propia lectura a Firestore.
class CurrentUserProfile {
  CurrentUserProfile._();

  static final ValueNotifier<Map<String, dynamic>?> data =
      ValueNotifier<Map<String, dynamic>?>(null);

  static String? _loadedUid;
  static Future<void>? _loading;

  static Future<void> ensureLoaded(String uid) {
    if (uid.isEmpty || uid == 'guest') {
      _loadedUid = null;
      _loading = null;
      if (data.value != null) data.value = null;
      return Future.value();
    }
    if (_loadedUid == uid && _loading != null) return _loading!;
    _loadedUid = uid;
    _loading = refresh(uid);
    return _loading!;
  }

  /// Fuerza una nueva lectura (llámalo tras editar el perfil).
  static Future<void> refresh(String uid) async {
    if (uid.isEmpty || uid == 'guest') return;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(uid)
          .get();
      if (_loadedUid == uid || _loadedUid == null) {
        _loadedUid = uid;
        data.value = doc.data();
      }
    } catch (e) {
      debugPrint('CurrentUserProfile.refresh error: $e');
      _loadedUid = null;
      _loading = null;
    }
  }

  static void clear() {
    _loadedUid = null;
    _loading = null;
    data.value = null;
  }
}
