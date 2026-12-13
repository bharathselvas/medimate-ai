import 'package:material_ui/material_ui.dart';

/// The MediMate "+" logo, the same mark as the web app and the launcher icon.
class AppLogo extends StatelessWidget {
  const AppLogo({this.size = 32, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/branding/logo.png',
    width: size,
    height: size,
    excludeFromSemantics: true,
  );
}
