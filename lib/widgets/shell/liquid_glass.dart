import 'dart:ui';
import 'package:flutter/material.dart';

import 'liquid_glass_presets.dart';

/// Authentic Liquid Glass widget providing frosted blur, specular borders,
/// and translucency matching the Master Document and Demo design specs.
class LiquidGlassBox extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final BoxBorder? border;
  final Color? color;
  final Gradient? gradient;
  final double blur;
  final List<BoxShadow>? boxShadow;
  final double? width;
  final double? height;
  final Clip clipBehavior;

  const LiquidGlassBox({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.padding,
    this.margin,
    this.border,
    this.color,
    this.gradient,
    this.blur = 24.0,
    this.boxShadow,
    this.width,
    this.height,
    this.clipBehavior = Clip.antiAlias,
  });

  /// Factory for inner glass controls (`.glass-box-inner`)
  factory LiquidGlassBox.inner({
    Key? key,
    required Widget child,
    BorderRadius borderRadius = const BorderRadius.all(Radius.circular(12)),
    EdgeInsetsGeometry? padding,
    EdgeInsetsGeometry? margin,
    BoxBorder? border,
    double? width,
    double? height,
  }) => buildInnerLiquidGlassBox(
    key: key,
    child: child,
    borderRadius: borderRadius,
    padding: padding,
    margin: margin,
    border: border,
    width: width,
    height: height,
  );

  /// Factory for volunteer cards (.glass-card-volunteer) - Sparse, light, non-beveled
  factory LiquidGlassBox.volunteer({
    Key? key,
    required Widget child,
    BorderRadius borderRadius = BorderRadius.zero,
    EdgeInsetsGeometry? padding,
    EdgeInsetsGeometry? margin,
    BoxBorder? border,
    double? width,
    double? height,
  }) => buildVolunteerLiquidGlassBox(
    key: key,
    child: child,
    borderRadius: borderRadius,
    padding: padding,
    margin: margin,
    border: border,
    width: width,
    height: height,
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow:
            boxShadow ??
            [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        clipBehavior: clipBehavior,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: gradient == null
                  ? (color ?? const Color(0xFF0A101C).withValues(alpha: 0.42))
                  : null,
              gradient: gradient,
              borderRadius: borderRadius,
              border:
                  border ??
                  Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                    width: 1.0,
                  ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
