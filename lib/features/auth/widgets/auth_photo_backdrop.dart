import 'package:flutter/material.dart';

enum AuthBackdropPhoto {
  unladPier(
    'assets/images/cavite/unlad_pier.jpg',
    'https://thecaviterising.com/wp-content/uploads/2023/09/Photo-1-Article-180-091623.png',
    'The Cavite Rising',
  ),
  corregidor(
    'assets/images/cavite/corregidor_2025.jpg',
    'https://thecaviterising.com/wp-content/uploads/2025/06/Photo-8-Article-143-060625.jpg',
    'The Cavite Rising',
  ),
  regadaFoam(
    'assets/images/cavite/regada_foam_2025.jpg',
    'https://media.assettype.com/tribune%2F2025-07-20%2Fq9frrgh4%2FRevelers-enjoying-a-foam-party-Photo-by-Roel-Hoang-Manipon.jpg',
    'Roel Hoang Manipon / Daily Tribune',
  ),
  regada(
    'assets/images/cavite/regada_2025.jpg',
    'https://media.assettype.com/tribune%2F2025-07-20%2Fg6tgw5si%2FFirefighters-drenching-attendees-with-cool-water-Photo-by-Roel-Hoang-Manipon.jpg',
    'Roel Hoang Manipon / Daily Tribune',
  );

  const AuthBackdropPhoto(this.asset, this.url, this.credit);

  final String asset, url, credit;
}

class AuthPhotoBackdrop extends StatelessWidget {
  const AuthPhotoBackdrop({super.key, required this.photo});

  static const baseColor = Color(0xFF002818);
  static const slideInterval = Duration(seconds: 7);

  final AuthBackdropPhoto photo;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: baseColor),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 450),
          switchInCurve: Curves.easeInOut,
          switchOutCurve: Curves.easeInOut,
          layoutBuilder: (current, previous) =>
              Stack(fit: StackFit.expand, children: [...previous, ?current]),
          child: SizedBox.expand(
            key: ValueKey(photo),
            child: Image.asset(
              photo.asset,
              filterQuality: FilterQuality.high,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => Image.network(
                photo.url,
                filterQuality: FilterQuality.high,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const ColoredBox(color: baseColor),
              ),
            ),
          ),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xA6002115), Color(0x5500301B), Color(0xC6002818)],
            ),
          ),
        ),
      ],
    ),
  );
}
