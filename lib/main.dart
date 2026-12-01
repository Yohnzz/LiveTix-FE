import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_fonts/google_fonts.dart';
import 'core/app_colors.dart';
import 'screens/admin/admin_shell.dart';
import 'screens/gate_crew/gate_crew_main_screen.dart';
import 'screens/splash_screen.dart';
import 'services/app_update_service.dart';
import 'services/app_update_service_android.dart';
import 'services/data_service.dart';
import 'services/network_status_service.dart';
import 'services/notification_service.dart';
import 'services/supabase_service.dart';
import 'utils/local_storage.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Inisialisasi penyimpanan lokal persisten
  await LocalStorage.init();

  // Muat file environment (.env)
  try {
    await dotenv.load(fileName: '.env');
  } catch (e) {
    debugPrint('File .env tidak ditemukan atau gagal dimuat: $e');
  }

  // Inisialisasi Supabase Backend
  await SupabaseService.init();

  // Pantau koneksi ke server agar UI dapat menampilkan status offline
  NetworkStatusService().startMonitoring();

  // Pulihkan sesi aktif jika pengguna sebelumnya sudah login
  try {
    await DataService().restoreSupabaseSession();
  } catch (e) {
    debugPrint('Gagal memulihkan sesi Supabase: $e');
  }

  await NotificationService().initialize();

  // Siapkan kanal pemasangan APK untuk pembaruan dari GitHub Release.
  configureAppUpdateAndroidInstaller();
  unawaited(AppUpdateService().checkOnStart());

  // Tampilkan status bar atas dan navigasi sistem secara normal (edge-to-edge)
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.edgeToEdge,
  );

  runApp(const LiveTixApp());
}

class LiveTixApp extends StatelessWidget {
  const LiveTixApp({super.key});

  static Route<dynamic> _buildAppRoute(RouteSettings settings) {
    final name = (settings.name ?? '/').trim();
    final role = DataService().currentUser?.role.trim().toLowerCase() ?? '';
    if (name == AdminShell.routeName && role == 'admin') {
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: AdminShell.routeName),
        builder: (_) => const AdminShell(),
      );
    }
    if (name == GateCrewMainScreen.routeName &&
        (role == 'gatecrew' || role == 'crew')) {
      return MaterialPageRoute<void>(
        settings: const RouteSettings(name: GateCrewMainScreen.routeName),
        builder: (_) => const GateCrewMainScreen(),
      );
    }
    return MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/'),
      builder: (_) => const SplashScreen(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: DataService().isDarkModeNotifier,
      builder: (context, isDark, _) {
        final overlayStyle = SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor:
              isDark ? AppColors.darkSurface : Colors.white,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
          systemNavigationBarDividerColor: Colors.transparent,
        );

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: MaterialApp(
            navigatorKey: NotificationService.navigatorKey,
            title: 'LiveTix',
            debugShowCheckedModeBanner: false,
            themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
            theme: ThemeData(
              useMaterial3: true,
              brightness: Brightness.light,
              scaffoldBackgroundColor: Colors.white,
              cardColor: Colors.white,
              textTheme: GoogleFonts.poppinsTextTheme(),
              colorScheme: ColorScheme.fromSeed(
                seedColor: AppColors.primary,
                brightness: Brightness.light,
                surface: Colors.white,
              ),
              appBarTheme: const AppBarTheme(
                backgroundColor: Colors.white,
                foregroundColor: AppColors.textDark,
                elevation: 0,
                scrolledUnderElevation: 0,
                toolbarHeight: 64,
                systemOverlayStyle: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: Brightness.dark,
                  statusBarBrightness: Brightness.light,
                ),
              ),
            ),
            darkTheme: ThemeData(
              useMaterial3: true,
              brightness: Brightness.dark,
              scaffoldBackgroundColor: AppColors.darkBg,
              cardColor: AppColors.darkSurface,
              textTheme: GoogleFonts.poppinsTextTheme(
                ThemeData(brightness: Brightness.dark).textTheme,
              ),
              colorScheme: ColorScheme.fromSeed(
                seedColor: AppColors.primary,
                brightness: Brightness.dark,
                surface: AppColors.darkSurface,
              ),
              appBarTheme: const AppBarTheme(
                backgroundColor: AppColors.darkBg,
                foregroundColor: AppColors.darkText,
                elevation: 0,
                scrolledUnderElevation: 0,
                toolbarHeight: 64,
                systemOverlayStyle: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: Brightness.light,
                  statusBarBrightness: Brightness.dark,
                ),
              ),
            ),
            onGenerateInitialRoutes: (initialRoute) => [
              _buildAppRoute(RouteSettings(name: initialRoute)),
            ],
            onGenerateRoute: _buildAppRoute,
          ),
        );
      },
    );
  }
}
