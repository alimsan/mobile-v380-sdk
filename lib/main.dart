import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'config/env_config.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EnvConfig.load();
  MediaKit.ensureInitialized();
  runApp(const Cctv380App());
}

class Cctv380App extends StatelessWidget {
  const Cctv380App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CCTV380 Local',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0D1117),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF3FB950),
          secondary: Color(0xFF58A6FF),
          surface: Color(0xFF161B22),
          error: Color(0xFFF85149),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          isDense: true,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
