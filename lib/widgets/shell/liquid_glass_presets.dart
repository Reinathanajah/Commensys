import 'package:flutter/material.dart';

import 'liquid_glass.dart';

LiquidGlassBox buildInnerLiquidGlassBox({
  Key? key,
  required Widget child,
  BorderRadius borderRadius = const BorderRadius.all(Radius.circular(12)),
  EdgeInsetsGeometry? padding,
  EdgeInsetsGeometry? margin,
  BoxBorder? border,
  double? width,
  double? height,
}) {
  return LiquidGlassBox(
    key: key,
    borderRadius: borderRadius,
    padding: padding,
    margin: margin,
    blur: 14.0,
    color: Colors.white.withValues(alpha: 0.05),
    border:
        border ??
        Border.all(color: Colors.white.withValues(alpha: 0.12), width: 1.0),
    boxShadow: [
      BoxShadow(
        color: Colors.white.withValues(alpha: 0.06),
        blurRadius: 1,
        offset: const Offset(0, 1),
      ),
    ],
    width: width,
    height: height,
    child: child,
  );
}

LiquidGlassBox buildVolunteerLiquidGlassBox({
  Key? key,
  required Widget child,
  BorderRadius borderRadius = BorderRadius.zero,
  EdgeInsetsGeometry? padding,
  EdgeInsetsGeometry? margin,
  BoxBorder? border,
  double? width,
  double? height,
}) {
  return LiquidGlassBox(
    key: key,
    borderRadius: borderRadius,
    padding: padding ?? EdgeInsets.zero,
    margin: margin,
    blur: 0.0,
    color: Colors.transparent,
    border: border ?? Border.all(color: Colors.transparent, width: 0),
    boxShadow: const [],
    width: width,
    height: height,
    child: child,
  );
}
