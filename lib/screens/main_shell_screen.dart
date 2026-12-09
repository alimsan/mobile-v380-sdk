import 'dart:async';

import 'package:flutter/material.dart';

import '../smart_socket/controllers/socket_controller.dart';
import '../smart_socket/screens/smart_socket_screen.dart';
import '../smart_socket/services/cozylife_client.dart';
import '../smart_socket/services/cozylife_env_service.dart';
import '../smart_socket/services/lan_scanner_service.dart';
import '../smart_socket/services/socket_storage_service.dart';
import 'home_screen.dart';

/// Shell navigasi utama yang menggabungkan pemantauan CCTV V380 dan kontrol CozyLife Smart Socket.
class MainShellScreen extends StatefulWidget {
  const MainShellScreen({
    super.key,
    this.socketController,
    this.initialIndex = 0,
  });

  final SocketController? socketController;
  final int initialIndex;

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen> {
  late int _selectedIndex;
  late final SocketController _socketController;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialIndex.clamp(0, 1);
    if (widget.socketController != null) {
      _socketController = widget.socketController!;
      _ownsController = false;
    } else {
      final client = CozyLifeTcpClient();
      _socketController = SocketController(
        client: client,
        scanner: LanScannerService(client: client),
        storage: SocketStorageService(),
        envService: CozyLifeEnvConfigService(),
      );
      _ownsController = true;
      unawaited(_socketController.initialize());
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _socketController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          const HomeScreen(),
          SmartSocketScreen(controller: _socketController),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF161B22),
        indicatorColor: const Color(0xFF3FB950).withValues(alpha: 0.2),
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          if (_selectedIndex == index) return;
          setState(() => _selectedIndex = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.videocam_outlined),
            selectedIcon: Icon(Icons.videocam_rounded, color: Color(0xFF3FB950)),
            label: 'CCTV',
          ),
          NavigationDestination(
            icon: Icon(Icons.power_outlined),
            selectedIcon: Icon(Icons.power_rounded, color: Color(0xFF3FB950)),
            label: 'Smart Socket',
          ),
        ],
      ),
    );
  }
}
