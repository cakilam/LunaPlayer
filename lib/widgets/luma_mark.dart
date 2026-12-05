import 'package:material_ui/material_ui.dart';

import '../theme/luma_theme.dart';

class LumaMark extends StatelessWidget {
  const LumaMark({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.luma;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.mint,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.play_arrow_rounded, color: colors.ink, size: size * 0.72),
          Positioned(
            right: size * 0.14,
            top: size * 0.14,
            child: Container(
              width: size * 0.14,
              height: size * 0.14,
              decoration: BoxDecoration(
                color: colors.amber,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
