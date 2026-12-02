import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Registro de permisos y token FCM.
///
/// ANTES esta lógica vivía en SearchScreen porque era la pantalla de inicio.
/// Ahora la pantalla de inicio es el Hub Social y SearchScreen es el 3er tab
/// (go_router crea las ramas de forma perezosa), así que movimos la lógica
/// aquí para que se ejecute siempre al abrir la app, sin duplicarse.
class NotificationBootstrap {
  NotificationBootstrap._();

  static String? _startedFor;
  static StreamSubscription<String>? _refreshSub;

  static Future<void> init(String userId) async {
    if (kIsWeb) return; // mismo comportamiento que antes: solo móvil
    if (userId.isEmpty) return;
    if (_startedFor == userId) return;
    _startedFor = userId;

    await _requestPermission(userId);

    await _refreshSub?.cancel();
    _refreshSub = FirebaseMessaging.instance.onTokenRefresh.listen((token) {
      debugPrint('Token actualizado: $token');
      _saveToken(userId, token);
    }, onError: (_) {});
  }

  static Future<void> _requestPermission(String userId) async {
    try {
      final messaging = FirebaseMessaging.instance;
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await messaging.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.authorized) {
        await _registerToken(userId);
      }
    } catch (e) {
      debugPrint('Error en permisos: $e');
    }
  }

  static Future<void> _registerToken(String userId) async {
    try {
      final messaging = FirebaseMessaging.instance;
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _apnsWithRetry();
      }
      final token = await messaging.getToken();
      if (token != null) await _saveToken(userId, token);
    } catch (e) {
      debugPrint('Error registrando token: $e');
    }
  }

  static Future<String?> _apnsWithRetry({int attempts = 8}) async {
    try {
      final apns = await FirebaseMessaging.instance.getAPNSToken();
      if (apns == null && attempts > 0) {
        await Future.delayed(const Duration(seconds: 2));
        return _apnsWithRetry(attempts: attempts - 1);
      }
      return apns;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _saveToken(String userId, String token) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous || user.uid != userId) return;
    try {
      await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(userId)
          .update({
        'deviceToken': token,
        'tokenActualizado': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('Error guardando token: $e');
    }
  }
}
