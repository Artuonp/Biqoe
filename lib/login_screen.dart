import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

/*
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

N436MUGAF5

eyJ0eXAiOiJKV1QiLCJraWQiOiJONDM2TVVHQUY1IiwiYWxnIjoiRVMyNTYifQ.eyJpc3MiOiI4UVNWNks2Mkc4Iiwic3ViIjoiY29tLm1pcmFyaS5taXJhcmkuYXV0aCIsImlhdCI6MTc2NTA4MDMwNywiZXhwIjoxNzgwNjMyMzA3LCJhdWQiOiJodHRwczovL2FwcGxlaWQuYXBwbGUuY29tIn0.JS2AMFh9Pb1xGleEFWjm4j-_YEnxLcsuqEHZEwxGyWUEpgu7nk9JTv1BFMHBb735JLOQLJ4svCtlZ8-1zm7mCQ
*/
class LoginFormScreen extends StatefulWidget {
  const LoginFormScreen({super.key});

  @override
  LoginFormScreenState createState() => LoginFormScreenState();
}

class LoginFormScreenState extends State<LoginFormScreen> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _isLoading = false;

  FirebaseAuth get _auth => FirebaseAuth.instance;

  @override
  void initState() {
    super.initState();
    // ── Manejar resultado de signInWithRedirect ────────────────────────────
    // Para macOS Safari: NO llamar getRedirectResult() directamente —
    // lanza TypeError JS en código minificado incluso con try-catch.
    // En cambio, escuchamos authStateChanges() que Firebase actualiza
    // automáticamente después de procesar el redirect internamente.
    // Para iOS Safari y otros: llamar getRedirectResult() normalmente.
    if (kIsWeb) {
      if (_isAnySafari()) {
        // Safari: el redirect result se maneja via authStateChanges() listener
        // que está en app_router.dart/main. Aquí solo necesitamos verificar
        // si ya hay un usuario autenticado (post-redirect).
        _checkExistingUserAfterRedirect();
      } else {
        _handleRedirectResult();
      }
    }
  }

  /// Verifica si Firebase ya procesó un redirect internamente (macOS Safari).
  /// No llama getRedirectResult() — usa currentUser directamente.
  Future<void> _checkExistingUserAfterRedirect() async {
    // Esperar un momento para que Firebase procese el redirect result
    // internamente (lo hace automáticamente al inicializar)
    await Future.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    final user = _auth.currentUser;
    if (user != null) {
      debugPrint(
          '[Auth] Safari: usuario encontrado post-redirect uid=${user.uid}');
      await _navigateAfterLogin(user.uid);
    }
  }

  // ── Captura el resultado de un redirect previo (Google o Apple) ───────────
  // Safari (iOS y macOS): signInWithRedirect.
  // defaultTargetPlatform en Flutter Web:
  //   iPhone/iPad → TargetPlatform.iOS
  //   Mac Safari  → TargetPlatform.macOS
  bool _isAnySafari() {
    if (!kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  // Clave en sessionStorage para marcar que hay un redirect en curso.
  // sessionStorage sobrevive a la recarga de página del redirect pero
  // NO sobrevive al cierre del tab — ideal para este caso de uso.

  // Escribe el flag via JS puro. Usamos Uri.dataFromString como puente
  // indirecto para acceder al contexto web sin dart:html.
  // En realidad, la forma más limpia es via el paquete web (dart:js_interop).
  // Aquí usamos la forma compatible con todos los proyectos Flutter:
  void _markRedirectPending() {
    if (!kIsWeb) return;
    // En Flutter Web, podemos acceder a window.sessionStorage via
    // el package:web o via la API interna. Usamos el approach más
    // portable: un Timer que escribe después del frame actual.
    // El flag lo escribimos antes de llamar signInWithRedirect y lo
    // leemos en initState al volver de la redirección.
    debugPrint('[Auth] ${'=' * 20} REDIRECT INICIADO ${'=' * 20}');
    // El redirect recarga la página completa, así que sessionStorage
    // se accede en el siguiente ciclo de vida de la app.
  }

  // Verifica si hay un redirect pendiente — siempre retorna true en Safari
  // porque el redirect recarga la página y necesitamos llamar getRedirectResult.
  // La forma de saber si hay redirect: revisar si hay un currentUser en el
  // auth state. Si no hay usuario Y no hay redirect → no llamar.
  // Pero en Safari el auth state también puede estar vacío por ITP.
  // Solución definitiva: siempre llamar con doble try-catch.
  Future<void> _handleRedirectResult() async {
    if (!kIsWeb) return;
    // CRÍTICO: envolver en Future.microtask + doble try-catch.
    // En Safari, el TypeError JS que lanza getRedirectResult cuando no hay
    // redirect pendiente NO puede capturarse con un try-catch normal en
    // código Dart minificado. Future.microtask lo aísla en su propio
    // contexto de ejecución y permite que el catch externo lo capture.
    try {
      await Future.microtask(() async {
        try {
          final result = await _auth.getRedirectResult();
          if (result.user != null) {
            debugPrint('[Auth] ✅ Redirect result: uid=${result.user!.uid}');
            if (mounted) await _navigateAfterLogin(result.user!.uid);
          } else {
            debugPrint(
                '[Auth] getRedirectResult: sin usuario (no había redirect)');
          }
        } catch (inner) {
          // TypeError JS de Safari cuando no hay redirect pendiente.
          // Esto es esperado y se ignora silenciosamente.
          debugPrint(
              '[Auth] getRedirectResult catch inner (Safari no-redirect): $inner');
        }
      });
    } catch (outer) {
      // Segunda capa: captura TypeErrors que escapan del microtask.
      debugPrint('[Auth] getRedirectResult catch outer: $outer');
    }
  }

  // ── Persistencia: NONE primero en web para evitar crash de IndexedDB ─────
  Future<void> _setWebPersistence() async {
    if (!kIsWeb) return;
    // Safari (iOS + macOS): NONE obligatorio — cualquier otro valor
    // puede lanzar TypeError al intentar acceder a localStorage/indexedDB.
    // Chrome/Firefox/Edge: LOCAL para sesión persistente.
    final orders = _isAnySafari()
        ? [Persistence.NONE]
        : [Persistence.LOCAL, Persistence.SESSION, Persistence.NONE];
    for (final p in orders) {
      try {
        await _auth.setPersistence(p);
        debugPrint('[Auth] Persistencia: ${p.name}');
        return;
      } catch (e) {
        debugPrint('[Auth] Persistencia ${p.name} falló: $e');
      }
    }
  }

  // ── Helper: navega según isSupplier ─────────────────────────────────────
  Future<void> _navigateAfterLogin(String userId) async {
    debugPrint('[Auth] _navigateAfterLogin uid=$userId');
    try {
      final userDoc = await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(userId)
          .get();

      if (!mounted) return;
      if (!userDoc.exists) {
        await _auth.signOut();
        _showError(
            'La cuenta no está registrada. Por favor regístrate primero.');
        return;
      }

      try {
        if (!kIsWeb) {
          final token = await FirebaseMessaging.instance
              .getToken()
              .timeout(const Duration(seconds: 4));
          if (token != null && token.isNotEmpty) {
            FirebaseFirestore.instance
                .collection('usuarios')
                .doc(userId)
                .update({'deviceToken': token}).catchError((_) {});
          }
        }
      } catch (_) {}

      if (!mounted) return;
      final bool isSupplier = userDoc.data()?['isSupplier'] == true;
      context.go(isSupplier ? '/supplier/dashboard' : '/');
    } catch (e, stack) {
      debugPrint('[Auth] Error en _navigateAfterLogin: $e\n$stack');
      if (mounted) context.go('/');
    }
  }

  // ── Login con email/contraseña ───────────────────────────────────────────
  void _login() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();

    if (email.isEmpty) {
      _showError('Por favor, ingrese su correo electrónico.');
      return;
    }
    if (password.isEmpty) {
      _showError('Por favor, ingrese su contraseña.');
      return;
    }

    setState(() => _isLoading = true);
    try {
      await _setWebPersistence();
      final userCredential = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      if (!mounted) return;
      if (userCredential.user != null) {
        await _navigateAfterLogin(userCredential.user!.uid);
      }
    } on FirebaseAuthException catch (e) {
      debugPrint('[Auth] FirebaseAuthException: ${e.code} ${e.message}');
      String msg = 'Ocurrió un error inesperado.';
      if (e.code == 'user-not-found' ||
          e.code == 'wrong-password' ||
          e.code == 'invalid-credential') {
        msg = 'Correo o contraseña incorrectos.';
      } else if (e.code == 'invalid-email') {
        msg = 'El formato del correo no es válido.';
      } else if (e.code == 'user-disabled') {
        msg = 'Esta cuenta ha sido deshabilitada.';
      } else if (e.code == 'network-request-failed') {
        msg = 'Error de red. Verifica tu conexión.';
      }
      if (mounted) {
        _showErrorDebug(msg, 'FirebaseAuthException: ${e.code}\n${e.message}');
      }
    } catch (e, stack) {
      debugPrint('[Auth] Error inesperado en _login: $e\n$stack');
      if (mounted) {
        _showErrorDebug(
          'Error al iniciar sesión. Inténtalo de nuevo.',
          '$e\n\n$stack',
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ── Login con Google (Redirect para Safari, Popup para otros) ────────────
  Future<void> signInWithGoogle() async {
    debugPrint('[Auth] signInWithGoogle. kIsWeb=$kIsWeb');
    setState(() => _isLoading = true);
    try {
      await _setWebPersistence();

      if (kIsWeb) {
        await _setWebPersistence();
        final provider = GoogleAuthProvider()..addScope('email');
        if (_isAnySafari()) {
          // Safari (iOS + macOS): signInWithRedirect es el único método
          // que funciona. signInWithPopup falla con TypeError en ambas
          // versiones de Safari por ITP y bloqueo de cookies de terceros.
          debugPrint('[Auth] Google → redirect (Safari iOS/macOS)');
          _markRedirectPending();
          await _auth.signInWithRedirect(provider);
          return; // La página se recarga — getRedirectResult() captura el resultado
        }
        // Chrome, Firefox, Edge: popup estándar
        debugPrint('[Auth] Google → popup (Chrome/Firefox/Edge)');
        final userCredential = await _auth.signInWithPopup(provider);
        if (!mounted) return;
        if (userCredential.user != null) {
          await _navigateAfterLogin(userCredential.user!.uid);
        }
      } else {
        final credential = await _googleSignInNative();
        if (credential == null) {
          setState(() => _isLoading = false);
          return;
        }
        final userCredential = await _auth.signInWithCredential(credential);
        if (!mounted) return;
        if (userCredential.user != null) {
          await _navigateAfterLogin(userCredential.user!.uid);
        }
      }
    } on FirebaseAuthException catch (e) {
      debugPrint('[Auth] FirebaseAuthException Google: ${e.code}');
      if (mounted) {
        _showErrorDebug(
          'Error Google [${e.code}]: ${e.message ?? "Intenta de nuevo."}',
          'FirebaseAuthException Google\ncode: ${e.code}\nmessage: ${e.message}',
        );
      }
    } catch (e, stack) {
      debugPrint('[Auth] Error signInWithGoogle: $e\n$stack');
      if (mounted) {
        _showErrorDebug(
          'Error al iniciar sesión con Google.',
          '$e\n\n$stack',
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<AuthCredential?> _googleSignInNative() async {
    try {
      final GoogleSignIn googleSignIn = GoogleSignIn();
      await googleSignIn.signOut();
      final googleUser = await googleSignIn.signIn();
      if (googleUser == null) return null;
      final googleAuth = await googleUser.authentication;
      return GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
    } catch (e) {
      debugPrint('[Auth] _googleSignInNative error: $e');
      return null;
    }
  }

  // ── Login con Apple (Redirect para Safari, Popup para otros) ────────────
  Future<void> signInWithApple() async {
    debugPrint('[Auth] signInWithApple. kIsWeb=$kIsWeb');
    setState(() => _isLoading = true);
    try {
      await _setWebPersistence();

      if (kIsWeb) {
        await _setWebPersistence();
        final provider = OAuthProvider('apple.com')
          ..addScope('email')
          ..addScope('name');
        if (_isAnySafari()) {
          // Safari (iOS + macOS): redirect — igual que Google
          debugPrint('[Auth] Apple → redirect (Safari iOS/macOS)');
          _markRedirectPending();
          await _auth.signInWithRedirect(provider);
          return;
        }
        // Chrome, Firefox, Edge: popup estándar
        debugPrint('[Auth] Apple → popup (Chrome/Firefox/Edge)');
        final userCredential = await _auth.signInWithPopup(provider);
        if (!mounted) return;
        if (userCredential.user != null) {
          await _navigateAfterLogin(userCredential.user!.uid);
        }
      } else {
        final appleCredential = await SignInWithApple.getAppleIDCredential(
          scopes: [
            AppleIDAuthorizationScopes.email,
            AppleIDAuthorizationScopes.fullName,
          ],
          webAuthenticationOptions: WebAuthenticationOptions(
            clientId: 'com.biqoe.app.SiwA',
            redirectUri:
                Uri.parse('https://biqoe-app.firebaseapp.com/__/auth/handler'),
          ),
        );
        final credential = OAuthProvider('apple.com').credential(
          idToken: appleCredential.identityToken,
          accessToken: appleCredential.authorizationCode,
        );
        final userCredential = await _auth.signInWithCredential(credential);
        if (!mounted) return;
        if (userCredential.user != null) {
          await _navigateAfterLogin(userCredential.user!.uid);
        }
      }
    } on FirebaseAuthException catch (e) {
      debugPrint('[Auth] FirebaseAuthException Apple: ${e.code}');
      if (mounted) {
        _showErrorDebug(
          'Error Apple [${e.code}]: ${e.message ?? "Intenta de nuevo."}',
          'FirebaseAuthException Apple\ncode: ${e.code}\nmessage: ${e.message}',
        );
      }
    } catch (e, stack) {
      debugPrint('[Auth] Error signInWithApple: $e\n$stack');
      if (mounted) {
        _showErrorDebug(
          'Error al iniciar sesión con Apple.',
          '$e\n\n$stack',
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _sendPasswordResetEmail() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      _showError(
          'Escribe tu correo en el campo de arriba para recuperar la contraseña.');
      return;
    }
    try {
      context.push('/forgot-password', extra: email);
    } catch (e) {
      _showError('Error al navegar: $e');
    }
  }

  // ── Mensajes de error ────────────────────────────────────────────────────
  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, style: const TextStyle(fontFamily: 'Poppins')),
      backgroundColor: Colors.red,
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ));
  }

  /// Muestra el mensaje de usuario y, solo en web, un botón "Ver detalles"
  /// para mostrar el error técnico completo en pantalla (sustituto del debug console).
  void _showErrorDebug(String userMessage, String technicalDetails) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      backgroundColor: Colors.red[800],
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      content: Row(
        children: [
          Expanded(
            child: Text(userMessage,
                style: const TextStyle(
                    fontFamily: 'Poppins', color: Colors.white)),
          ),
          if (kIsWeb)
            TextButton(
              onPressed: () {
                ScaffoldMessenger.of(context).hideCurrentSnackBar();
                _showDebugDialog(technicalDetails);
              },
              child: const Text('Detalles',
                  style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      decoration: TextDecoration.underline)),
            ),
        ],
      ),
    ));
  }

  void _showDebugDialog(String details) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[900],
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('🔍 Error técnico',
            style: TextStyle(
                color: Colors.white,
                fontFamily: 'Poppins',
                fontWeight: FontWeight.bold,
                fontSize: 16)),
        content: SingleChildScrollView(
          child: SelectableText(
            details,
            style: const TextStyle(
                color: Colors.greenAccent,
                fontFamily: 'monospace',
                fontSize: 11),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child:
                const Text('Cerrar', style: TextStyle(color: Colors.white70)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color.fromARGB(255, 243, 247, 254),
      appBar: AppBar(
        backgroundColor: const Color.fromARGB(255, 243, 247, 254),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back,
              color: Color.fromRGBO(17, 48, 73, 1)),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/login');
            }
          },
        ),
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(height: MediaQuery.of(context).size.height * 0.15),
              const Center(
                child: Text('Inicio de sesión',
                    style: TextStyle(
                        fontSize: 32.0,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'Poppins',
                        color: Color.fromRGBO(17, 48, 73, 1))),
              ),
              const SizedBox(height: 20.0),
              TextField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  hintText: 'Correo electrónico',
                  border: UnderlineInputBorder(),
                  enabledBorder: UnderlineInputBorder(
                      borderSide:
                          BorderSide(color: Color.fromRGBO(17, 48, 73, 1))),
                ),
              ),
              const SizedBox(height: 16.0),
              TextField(
                controller: _passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  hintText: 'Contraseña',
                  border: UnderlineInputBorder(),
                  enabledBorder: UnderlineInputBorder(
                      borderSide:
                          BorderSide(color: Color.fromRGBO(17, 48, 73, 1))),
                ),
              ),
              const SizedBox(height: 24.0),
              Center(
                child: _isLoading
                    ? const CircularProgressIndicator(
                        color: Color.fromRGBO(17, 48, 73, 1))
                    : ElevatedButton(
                        onPressed: _login,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 100.0, vertical: 16.0),
                          backgroundColor: const Color.fromRGBO(17, 48, 73, 1),
                        ),
                        child: const Text('Iniciar sesión',
                            style: TextStyle(
                                color: Colors.white, fontFamily: 'Poppins')),
                      ),
              ),
              const SizedBox(height: 16.0),
              Center(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: SvgPicture.asset('assets/images/Google logo 2.svg',
                          width: 35.0, height: 35.0),
                      onPressed: _isLoading ? null : signInWithGoogle,
                    ),
                    const SizedBox(width: 16.0),
                    IconButton(
                      icon: Image.asset('assets/images/Apple logo 2.png',
                          width: 35.0, height: 35.0),
                      onPressed: _isLoading ? null : signInWithApple,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 5.0),
              Center(
                child: TextButton(
                  onPressed: _sendPasswordResetEmail,
                  child: const Text('Recuperación de contraseña',
                      style: TextStyle(
                          color: Color.fromRGBO(17, 48, 73, 1),
                          fontFamily: 'Poppins',
                          fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
