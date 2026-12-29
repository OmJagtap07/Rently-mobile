import 'package:flutter/material.dart';

class RentlyBrandMark extends StatelessWidget {
  const RentlyBrandMark({super.key, this.size = 40, this.borderRadius});

  final double size;
  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius ?? size * 0.25),
      child: Image.asset(
        'assets/branding/rently_app_icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        semanticLabel: 'Rently logo',
      ),
    );
  }
}
