import 'package:flutter/foundation.dart'; // <--- IMPORTANTE PARA WEB
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  RegisterScreenState createState() => RegisterScreenState();
}

class RegisterScreenState extends State<RegisterScreen> {
  final TextEditingController nameController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      if (_isAnySafari()) {
        // macOS Safari: NO llamar getRedirectResult() — lanza TypeError JS
        // en código minificado. Verificamos currentUser post-redirect en su lugar.
        _checkExistingUserAfterRedirect();
      } else {
        _handleRedirectResult();
      }
    }
  }

  Future<void> _checkExistingUserAfterRedirect() async {
    await Future.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      debugPrint(
          '[Auth][Register] Safari: usuario post-redirect uid=${user.uid}');
      // Crear UserCredential mock no es posible, pero el router
      // detectará al usuario via authStateChanges y redirigirá automáticamente.
      // Solo necesitamos navegar al home.
      if (mounted) context.go('/');
    }
  }

  bool _isAnySafari() {
    if (!kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  Future<void> _handleRedirectResult() async {
    if (!kIsWeb) return;
    try {
      await Future.microtask(() async {
        try {
          final result = await FirebaseAuth.instance.getRedirectResult();
          if (result.user != null) {
            debugPrint('[Auth][Register] Redirect uid=${result.user!.uid}');
            if (mounted) await _finishSocialLogin(result);
          }
        } catch (e) {
          debugPrint('[Auth][Register] getRedirectResult (no pending): $e');
        }
      });
    } catch (e) {
      debugPrint('[Auth][Register] getRedirectResult outer: $e');
    }
  }

  Future<void> _setWebPersistence() async {
    if (!kIsWeb) return;
    final orders = _isAnySafari()
        ? [Persistence.NONE]
        : [Persistence.LOCAL, Persistence.SESSION, Persistence.NONE];
    for (final p in orders) {
      try {
        await FirebaseAuth.instance.setPersistence(p);
        debugPrint('[Auth][Register] Persistencia: ${p.name}');
        return;
      } catch (e) {
        debugPrint('[Auth][Register] Persistencia ${p.name} falló: $e');
      }
    }
  }

  /// Lógica común post-login social (Google o Apple)
  Future<void> _finishSocialLogin(UserCredential userCredential) async {
    if (!mounted) return;
    final email = userCredential.user?.email ?? '';
    final uid = userCredential.user!.uid;

    String? deviceToken;
    try {
      if (!kIsWeb) {
        deviceToken = await FirebaseMessaging.instance
            .getToken()
            .timeout(const Duration(seconds: 4));
      }
    } catch (_) {}

    final existing =
        await FirebaseFirestore.instance.collection('usuarios').doc(uid).get();

    if (!existing.exists) {
      await FirebaseFirestore.instance.collection('usuarios').doc(uid).set({
        'name': userCredential.user?.displayName ?? '',
        'isAdmin': false,
        'isSupplier': false,
        'email': email,
        'verified': true,
        'celular': '',
        'deviceToken': deviceToken ?? '',
      });
    }

    if (!mounted) return;
    final bool isSupplier = existing.data()?['isSupplier'] == true;
    context.go(isSupplier ? '/supplier/dashboard' : '/');
  }

  // Variable para el código de país (únicamente Venezuela en este caso)
  String selectedCountryCode = "+58";

  // Validar correo electrónico (solo Gmail, Outlook o Yahoo)
  bool isValidEmail(String email) {
    const allowedDomains = [
      'gmail.com',
      'outlook.com',
      'yahoo.com',
      'icloud.com',
      'hotmail.com'
    ];
    for (String domain in allowedDomains) {
      if (email.endsWith(domain)) return true;
    }
    return false;
  }

  // Validar contraseña (mínimo 7 caracteres, al menos una letra y un número)
  bool isValidPassword(String password) {
    bool hasLetter = password.contains(RegExp(r'[A-Za-z]'));
    bool hasNumber = password.contains(RegExp(r'[0-9]'));
    return password.length >= 7 && hasLetter && hasNumber;
  }

  // Validar número de celular según lo solicitado
  bool isValidPhone(String phone) {
    // Verificar que el celular contenga únicamente números
    if (!RegExp(r'^\d+$').hasMatch(phone)) return false;

    // Verificar que tenga 10 u 11 dígitos
    if (phone.length != 10 && phone.length != 11) return false;

    // Prefijos permitidos
    List<String> allowedPrefixes = [
      "0424",
      "424",
      "0426",
      "426",
      "0416",
      "416",
      "0414",
      "414",
      "0412",
      "412"
    ];
    bool validPrefix = false;
    for (String prefix in allowedPrefixes) {
      if (phone.startsWith(prefix)) {
        validPrefix = true;
        break;
      }
    }
    if (!validPrefix) return false;

    // Verificar que no se repita cinco o más dígitos consecutivos
    if (RegExp(r'(\d)\1{4,}').hasMatch(phone)) return false;

    // Verificar que no haya 5 dígitos consecutivos en secuencia ascendente
    for (int i = 0; i <= phone.length - 5; i++) {
      String substring = phone.substring(i, i + 5);
      bool isSequential = true;
      for (int j = 0; j < 4; j++) {
        int currentDigit = int.parse(substring[j]);
        int nextDigit = int.parse(substring[j + 1]);
        if (nextDigit - currentDigit != 1) {
          isSequential = false;
          break;
        }
      }
      if (isSequential) return false;
    }
    return true;
  }

  // Solicitar permisos de notificaciones
  Future<bool> requestNotificationPermissions() async {
    // En Web a veces necesitamos pedir permiso explícito, pero por ahora devolvemos true
    return true;
  }

  // Función para registrar un nuevo usuario
  Future<void> register() async {
    String name = nameController.text.trim();
    String email = emailController.text.trim();
    String password = passwordController.text.trim();
    String phone = phoneController.text.trim();

    // Validar los campos de entrada
    if (name.isEmpty) {
      _showErrorMessage('El nombre no puede estar vacío');
      return;
    }

    if (!isValidEmail(email)) {
      _showErrorMessage(
          'Únicamente se acepta Gmail, Outlook, Icloud, Hotmail o Yahoo');
      return;
    }

    if (!isValidPassword(password)) {
      _showErrorMessage(
          'La contraseña debe ser de 7 o más dígitos con mínimo una letra y un número');
      return;
    }

    // CORRECCIÓN PARA WEB: Validar teléfono si NO es App Nativa de iOS
    bool isNativeIOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

    if (!isNativeIOS && !isValidPhone(phone)) {
      _showErrorMessage('Ingrese un número de celular válido');
      return;
    }

    await requestNotificationPermissions();

    // Esperar APNS token SOLO en iOS Nativo
    if (isNativeIOS) {
      NotificationSettings settings =
          await FirebaseMessaging.instance.getNotificationSettings();
      debugPrint('Permiso de notificaciones: ${settings.authorizationStatus}');
      int retries = 0;
      String? apnsToken;
      do {
        apnsToken = await FirebaseMessaging.instance.getAPNSToken();
        debugPrint('Intento $retries, APNS token: $apnsToken');
        if (apnsToken == null) {
          await Future.delayed(const Duration(seconds: 2));
        }
        retries++;
      } while (apnsToken == null && retries < 5);
      if (apnsToken == null) {
        _showErrorMessage(
            'No se pudo obtener el token de notificaciones de Apple.\n');
        return;
      }
    }

    try {
      await _setWebPersistence();

      // Intentar crear el usuario con Firebase Authentication
      UserCredential userCredential =
          await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      String uid = userCredential.user!.uid;

      // 🔥 FIX 1: Enviar correo de verificación BLINDADO
      try {
        await FirebaseAuth.instance.setLanguageCode('es');
        if (userCredential.user != null &&
            !userCredential.user!.emailVerified) {
          await userCredential.user!.sendEmailVerification();
        }
      } catch (e) {
        debugPrint("Advertencia: No se pudo enviar correo de verificación: $e");
      }

      // 🔥 FIX 2: Obtener el token del dispositivo BLINDADO
      String? deviceToken;
      try {
        if (!kIsWeb) {
          deviceToken = await FirebaseMessaging.instance
              .getToken()
              .timeout(const Duration(seconds: 4));
        }
      } catch (e) {
        debugPrint("Advertencia: Fallo al obtener device token: $e");
      }

      // 🔥 FIX 3: Agregar el usuario a la colección de Firestore (Asegurado)
      await FirebaseFirestore.instance.collection('usuarios').doc(uid).set({
        'name': name,
        'isAdmin': false,
        'isSupplier': false,
        'email': email,
        'verified': false,
        'celular': phone,
        'deviceToken': deviceToken ?? '',
      });

      if (!mounted) return;

      context.go('/login');
      _showSuccessMessage(
          'Registro exitoso. Por favor, verifica tu correo electrónico.');
    } on FirebaseAuthException catch (e) {
      debugPrint(
          '[Auth][Register] FirebaseAuthException: ${e.code} ${e.message}');
      String msg;
      if (e.code == 'email-already-in-use') {
        msg = 'El correo ya está en uso. Intenta con otro.';
      } else if (e.code == 'weak-password') {
        msg = 'La contraseña es demasiado débil.';
      } else if (e.code == 'invalid-email') {
        msg = 'El correo electrónico no es válido.';
      } else if (e.code == 'operation-not-allowed') {
        msg = 'El registro con correo y contraseña no está habilitado.';
      } else if (e.code == 'network-request-failed') {
        msg = 'Error de red. Verifica tu conexión a internet.';
      } else {
        msg = 'Ocurrió un error durante el registro. Inténtalo de nuevo.';
      }
      if (mounted) {
        _showErrorDebug(msg,
            'FirebaseAuthException\ncode: ${e.code}\nmessage: ${e.message}');
      }
    } catch (e, stack) {
      debugPrint('[Auth][Register] Error inesperado: $e\n$stack');
      if (mounted) {
        _showErrorDebug(
          'Ocurrió un error inesperado. Por favor, inténtalo de nuevo.',
          '$e\n\n$stack',
        );
      }
    } finally {
      if (mounted) {}
    }
  }

  // Helper para comprobar en Firestore si un email ya está registrado
  Future<bool> emailYaRegistrado(String email) async {
    final snapshot = await FirebaseFirestore.instance
        .collection('usuarios')
        .where('email', isEqualTo: email)
        .limit(1)
        .get();
    return snapshot.docs.isNotEmpty;
  }

  Future<void> signInWithGoogle() async {
    debugPrint('[Auth][Register] signInWithGoogle. kIsWeb=$kIsWeb');
    try {
      await _setWebPersistence();

      if (kIsWeb) {
        await _setWebPersistence();
        final provider = GoogleAuthProvider()..addScope('email');
        if (_isAnySafari()) {
          debugPrint('[Auth][Register] Google → redirect (Safari iOS/macOS)');
          await FirebaseAuth.instance.signInWithRedirect(provider);
          return;
        }
        debugPrint('[Auth][Register] Google → popup (Chrome/Firefox/Edge)');
        final uc = await FirebaseAuth.instance.signInWithPopup(provider);
        if (!mounted) return;
        if (uc.user != null) await _finishSocialLogin(uc);
      } else {
        await GoogleSignIn().signOut();
        final googleUser = await GoogleSignIn().signIn();
        if (googleUser == null) {
          _showErrorMessage('Registro con Google cancelado.');
          return;
        }
        if (await emailYaRegistrado(googleUser.email)) {
          _showErrorMessage('Esta cuenta de Google ya está siendo utilizada');
          return;
        }
        final googleAuth = await googleUser.authentication;
        final credential = GoogleAuthProvider.credential(
          accessToken: googleAuth.accessToken,
          idToken: googleAuth.idToken,
        );
        final uc = await FirebaseAuth.instance.signInWithCredential(credential);
        await _finishSocialLogin(uc);
      }
    } on FirebaseAuthException catch (e) {
      debugPrint('[Auth][Register] FirebaseAuthException Google: ${e.code}');
      if (mounted) {
        _showErrorDebug(
            'Error Google [${e.code}]: ${e.message ?? "Intenta de nuevo."}',
            'code: ${e.code}\nmessage: ${e.message}');
      }
    } catch (e, stack) {
      debugPrint('[Auth][Register] Error Google: $e\n$stack');
      if (mounted) {
        _showErrorDebug(
            'Ocurrió un error al iniciar sesión con Google.', '$e\n\n$stack');
      }
    } finally {
      if (mounted) {}
    }
  }

  Future<void> signInWithApple() async {
    debugPrint('[Auth][Register] signInWithApple. kIsWeb=$kIsWeb');
    try {
      await _setWebPersistence();

      if (kIsWeb) {
        await _setWebPersistence();
        final provider = OAuthProvider('apple.com')
          ..addScope('email')
          ..addScope('name');
        if (_isAnySafari()) {
          debugPrint('[Auth][Register] Apple → redirect (Safari iOS/macOS)');
          await FirebaseAuth.instance.signInWithRedirect(provider);
          return;
        }
        debugPrint('[Auth][Register] Apple → popup (Chrome/Firefox/Edge)');
        final uc = await FirebaseAuth.instance.signInWithPopup(provider);
        if (!mounted) return;
        if (uc.user != null) await _finishSocialLogin(uc);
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
        final uc = await FirebaseAuth.instance.signInWithCredential(credential);
        await _finishSocialLogin(uc);
      }
    } on FirebaseAuthException catch (e) {
      debugPrint('[Auth][Register] FirebaseAuthException Apple: ${e.code}');
      if (mounted) {
        _showErrorDebug(
            'Error Apple [${e.code}]: ${e.message ?? "Intenta de nuevo."}',
            'code: ${e.code}\nmessage: ${e.message}');
      }
    } catch (e, stack) {
      debugPrint('[Auth][Register] Error Apple: $e\n$stack');
      if (mounted) {
        _showErrorDebug(
            'Ocurrió un error al iniciar sesión con Apple.', '$e\n\n$stack');
      }
    } finally {
      if (mounted) {}
    }
  }

  void _showErrorMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, style: const TextStyle(fontFamily: 'Poppins')),
      backgroundColor: Colors.red,
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.all(16.0),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10.0)),
    ));
  }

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

  void _showSuccessMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(fontFamily: 'Poppins')),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16.0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10.0),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;

    return Scaffold(
      backgroundColor: const Color.fromARGB(255, 243, 247, 254),
      appBar: AppBar(
        backgroundColor: const Color.fromARGB(255, 243, 247, 254),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back,
              color: Color.fromRGBO(17, 48, 73, 1)),
          onPressed: () {
            context.pop();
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
              SizedBox(height: screenHeight * 0.15),
              const Center(
                child: Column(
                  children: [
                    Text(
                      'Registro de cuenta',
                      style: TextStyle(
                        fontSize: 32.0,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'Poppins',
                        color: Color.fromRGBO(17, 48, 73, 1),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20.0),
              const SizedBox(height: 8.0),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  hintText: 'Nombre',
                  border: UnderlineInputBorder(),
                  hintStyle: TextStyle(
                    fontFamily: 'Poppins',
                    color: Color.fromRGBO(17, 48, 73, 1),
                  ),
                  enabledBorder: UnderlineInputBorder(
                    borderSide:
                        BorderSide(color: Color.fromRGBO(17, 48, 73, 1)),
                  ),
                ),
                style: const TextStyle(fontFamily: 'Poppins'),
              ),
              const SizedBox(height: 16.0),
              TextField(
                controller: emailController,
                decoration: const InputDecoration(
                  hintText: 'Correo electrónico',
                  border: UnderlineInputBorder(),
                  hintStyle: TextStyle(
                    fontFamily: 'Poppins',
                    color: Color.fromRGBO(17, 48, 73, 1),
                  ),
                  enabledBorder: UnderlineInputBorder(
                    borderSide:
                        BorderSide(color: Color.fromRGBO(17, 48, 73, 1)),
                  ),
                ),
                style: const TextStyle(fontFamily: 'Poppins'),
              ),
              const SizedBox(height: 16.0),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8.0, vertical: 4.0),
                    decoration: BoxDecoration(
                      color: const Color.fromARGB(255, 243, 247, 254),
                      border: Border.all(
                          color: const Color.fromARGB(255, 243, 247, 254)),
                      borderRadius: BorderRadius.circular(4.0),
                    ),
                    child: const Text(
                      "🇻🇪 +58",
                      style: TextStyle(fontFamily: 'Poppins', fontSize: 16),
                    ),
                  ),
                  const SizedBox(width: 8.0),
                  Expanded(
                    child: TextField(
                      controller: phoneController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        hintText: 'Celular',
                        border: UnderlineInputBorder(),
                        hintStyle: TextStyle(
                          fontFamily: 'Poppins',
                          color: Color.fromRGBO(17, 48, 73, 1),
                        ),
                        enabledBorder: UnderlineInputBorder(
                          borderSide:
                              BorderSide(color: Color.fromRGBO(17, 48, 73, 1)),
                        ),
                      ),
                      style: const TextStyle(fontFamily: 'Poppins'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16.0),
              TextField(
                controller: passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  hintText: 'Contraseña',
                  border: UnderlineInputBorder(),
                  hintStyle: TextStyle(
                    fontFamily: 'Poppins',
                    color: Color.fromRGBO(17, 48, 73, 1),
                  ),
                  enabledBorder: UnderlineInputBorder(
                    borderSide:
                        BorderSide(color: Color.fromRGBO(17, 48, 73, 1)),
                  ),
                ),
                style: const TextStyle(fontFamily: 'Poppins'),
              ),
              const SizedBox(height: 24.0),
              Center(
                child: ElevatedButton(
                  onPressed: register,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 100.0, vertical: 16.0),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30.0),
                    ),
                    backgroundColor: const Color.fromRGBO(17, 48, 73, 1),
                  ),
                  child: const Text('Crear cuenta',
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
                      icon: SvgPicture.asset(
                        'assets/images/Google logo 2.svg',
                        width: 35.0,
                        height: 35.0,
                      ),
                      onPressed: signInWithGoogle,
                    ),
                    const SizedBox(width: 16.0),
                    IconButton(
                      icon: Image.asset(
                        'assets/images/Apple logo 2.png',
                        width: 35.0,
                        height: 35.0,
                      ),
                      onPressed: signInWithApple,
                    ),
                  ],
                ),
              ),
              Center(
                child: TextButton(
                  onPressed: () {
                    context.go('/login');
                  },
                  child: const Text(
                    'Iniciar sesión',
                    style: TextStyle(
                        color: Color.fromRGBO(17, 48, 73, 1),
                        fontFamily: 'Poppins'),
                  ),
                ),
              ),
              SizedBox(height: screenHeight * 0.05),
            ],
          ),
        ),
      ),
    );
  }
}
