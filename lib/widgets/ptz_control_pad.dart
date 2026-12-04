import 'package:flutter/material.dart';
import '../protocol/v380_commands.dart';

class PtzControlPad extends StatefulWidget {
  final void Function(V380ControlCommand command) onCommand;
  final double size;

  const PtzControlPad({
    super.key,
    required this.onCommand,
    this.size = 164,
  });

  @override
  State<PtzControlPad> createState() => _PtzControlPadState();
}

class _PtzControlPadState extends State<PtzControlPad> {
  V380ControlCommand? _activeMove;

  void _startMove(V380ControlCommand cmd) {
    if (_activeMove == cmd) return;
    setState(() => _activeMove = cmd);
    widget.onCommand(cmd);
  }

  void _stopMove() {
    if (_activeMove == null) return;
    setState(() => _activeMove = null);
    widget.onCommand(V380ControlCommand.ptzStop);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Container(
      width: s,
      height: s,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF161B22),
        border: Border.all(color: const Color(0xFF30363D), width: 1.5),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: 8,
            child: _PtzDirectionButton(
              icon: Icons.keyboard_arrow_up_rounded,
              active: _activeMove == V380ControlCommand.ptzUp,
              onStart: () => _startMove(V380ControlCommand.ptzUp),
              onStop: _stopMove,
            ),
          ),
          Positioned(
            bottom: 8,
            child: _PtzDirectionButton(
              icon: Icons.keyboard_arrow_down_rounded,
              active: _activeMove == V380ControlCommand.ptzDown,
              onStart: () => _startMove(V380ControlCommand.ptzDown),
              onStop: _stopMove,
            ),
          ),
          Positioned(
            left: 8,
            child: _PtzDirectionButton(
              icon: Icons.keyboard_arrow_left_rounded,
              active: _activeMove == V380ControlCommand.ptzLeft,
              onStart: () => _startMove(V380ControlCommand.ptzLeft),
              onStop: _stopMove,
            ),
          ),
          Positioned(
            right: 8,
            child: _PtzDirectionButton(
              icon: Icons.keyboard_arrow_right_rounded,
              active: _activeMove == V380ControlCommand.ptzRight,
              onStart: () => _startMove(V380ControlCommand.ptzRight),
              onStop: _stopMove,
            ),
          ),
          GestureDetector(
            onTap: () => widget.onCommand(V380ControlCommand.ptzStop),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF21262D),
                border: Border.all(color: const Color(0xFF30363D)),
              ),
              child: const Icon(
                Icons.stop_rounded,
                size: 20,
                color: Color(0xFF8B949E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PtzDirectionButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final VoidCallback onStart;
  final VoidCallback onStop;

  const _PtzDirectionButton({
    required this.icon,
    required this.active,
    required this.onStart,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => onStart(),
      onTapUp: (_) => onStop(),
      onTapCancel: onStop,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? const Color(0xFF238636) : Colors.transparent,
        ),
        child: Icon(
          icon,
          size: 32,
          color: active ? Colors.white : const Color(0xFFC9D1D9),
        ),
      ),
    );
  }
}
