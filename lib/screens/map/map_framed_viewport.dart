import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../theme/app_tokens.dart';
/// Shared page gradient backdrop with top nearby header, cropped (3.5/5) upfront borderless rounded map card,
/// bottom-right outside travel mode icons, & bottom/side carousel.
class MapFramedViewport extends StatelessWidget {
  static const double kMapHeightCropRatio = 3.5 / 5.0;
  final Widget? topHeader;
  final Widget mapLayer;
  final Widget? bottomLeftMapMeta;
  final Widget? bottomRightMapActions;
  final Widget bottomPanel;
  const MapFramedViewport({
    super.key,
    this.topHeader,
    required this.mapLayer,
    this.bottomLeftMapMeta,
    this.bottomRightMapActions,
    required this.bottomPanel,
  });

  Widget? _mapFooterRow() {
    if (bottomLeftMapMeta == null && bottomRightMapActions == null) return null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (bottomLeftMapMeta != null)
          Flexible(
            child: Align(
              alignment: Alignment.centerLeft,
              child: bottomLeftMapMeta!,
            ),
          )
        else
          const SizedBox.shrink(),
        if (bottomRightMapActions != null)
          Flexible(
            flex: 2,
            fit: FlexFit.loose,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: bottomRightMapActions!,
            ),
          ),
      ],
    );
  }
  Widget _upfrontMapCard({double? width, double? height}) {
    return Container(
      key: const Key('map_upfront_container'),
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppTokens.bgSurface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(color: Color(0x45030917), blurRadius: 22, offset: Offset(0, 10)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: mapLayer,
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: const Key('map_page_gradient_bg'),
      decoration: const BoxDecoration(gradient: AppTokens.brandCanvasGradient),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (_, c) {
            final isLandscapeWide = c.maxWidth >= 720 && c.maxWidth > c.maxHeight;
            if (isLandscapeWide) {
              final availH = math.max(220.0, c.maxHeight - 20);
              final mapW = math.min((c.maxWidth - 52) * 0.48, availH * 0.80).clamp(200.0, 480.0);
              final croppedH = availH * kMapHeightCropRatio;
              return Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: mapW,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (topHeader != null) topHeader!,
                          Flexible(
                            child: _upfrontMapCard(width: mapW, height: croppedH),
                          ),
                          if (_mapFooterRow() != null) _mapFooterRow()!,
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: SingleChildScrollView(child: bottomPanel),
                      ),
                    ),
                  ],
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (topHeader != null) topHeader!,
                  Expanded(
                    child: LayoutBuilder(
                      builder: (_, slot) {
                        final cardW = math.min(slot.maxWidth, (slot.maxHeight * 0.86).clamp(220.0, 480.0));
                        final croppedH = slot.maxHeight * kMapHeightCropRatio;
                        return Center(
                          child: SizedBox(
                            width: cardW,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: _upfrontMapCard(width: cardW, height: croppedH),
                                ),
                                if (_mapFooterRow() != null) _mapFooterRow()!,
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 4),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: bottomPanel,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
