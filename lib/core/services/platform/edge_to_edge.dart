import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Transparent system bars whose icons contrast with the active theme.
SystemUiOverlayStyle edgeToEdgeOverlayStyle(Brightness brightness) {
  final icons = brightness == Brightness.dark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    statusBarIconBrightness: icons,
    systemNavigationBarIconBrightness: icons,
    statusBarBrightness: brightness,
    systemNavigationBarContrastEnforced: false,
  );
}
