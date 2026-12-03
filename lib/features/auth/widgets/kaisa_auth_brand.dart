import 'package:flutter/material.dart';

class KaisaAuthBrand extends StatelessWidget {
  const KaisaAuthBrand({super.key, this.showCityLabel = false});

  final bool showCityLabel;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 700;
    final logoSize = compact ? 40.0 : 48.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        Image.asset(
          'assets/images/kaisa_logo.png',
          width: logoSize,
          height: logoSize,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => Icon(
            Icons.groups_rounded,
            color: const Color(0xFFFDBC19),
            size: logoSize,
          ),
        ),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'KAISA',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: compact ? 23 : 27,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              if (showCityLabel && width >= 390)
                const Text(
                  'LUNGSOD NG CAVITE',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 9,
                    letterSpacing: 1,
                    color: Colors.white70,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
