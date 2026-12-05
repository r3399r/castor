import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../config/env.dart';
import '../theme/tokens.dart';

/// One of the webapp's public SVG icons.
///
/// The landing page's feature and highlight glyphs (`/bulb.svg`,
/// `/devices.svg`, …) are the webapp's assets, fetched like the guardian
/// artwork and for the same reason `Env.asset` gives: a second copy of them
/// here is a copy nothing keeps in step.
///
/// Material's icon set is deliberately **not** substituted for them. These
/// are drawn in the product's own line weight and the four sit in a 2x2 grid
/// where a mismatched one is obvious; a near-equivalent from another family
/// would be the kind of small infidelity that adds up.
///
/// Draws nothing while loading or on failure: they are decorative, sit
/// beside a heading that carries the meaning, and a placeholder box would be
/// more noticeable than their absence.
class RemoteSvg extends StatelessWidget {
  const RemoteSvg({super.key, required this.path, this.size = 32});

  final String path;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SvgPicture.network(
      Env.asset(path).toString(),
      width: size,
      height: size,
      placeholderBuilder: (_) => SizedBox(width: size, height: size),
      // A tint is not applied: these are drawn in the palette already,
      // and forcing `currentColor` on them would flatten artwork that
      // uses more than one of its greens.
    ),
  );
}

/// A raster image from the webapp's public assets, sized to its box.
class RemoteImage extends StatelessWidget {
  const RemoteImage({
    super.key,
    required this.path,
    required this.semanticLabel,
    this.maxWidth,
  });

  final String path;

  /// Empty for a decorative image, which is what the web's `alt=""` means.
  final String semanticLabel;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxWidth ?? double.infinity),
    child: Image.network(
      Env.asset(path).toString(),
      semanticLabel: semanticLabel.isEmpty ? null : semanticLabel,
      excludeFromSemantics: semanticLabel.isEmpty,
      fit: BoxFit.contain,
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : const _ImageSkeleton(),
      errorBuilder: (context, _, _) => const SizedBox.shrink(),
    ),
  );
}

class _ImageSkeleton extends StatelessWidget {
  const _ImageSkeleton();

  @override
  Widget build(BuildContext context) => Container(
    height: 180,
    decoration: BoxDecoration(
      color: SpiritColors.mist,
      borderRadius: BorderRadius.circular(SpiritRadius.image),
    ),
  );
}
