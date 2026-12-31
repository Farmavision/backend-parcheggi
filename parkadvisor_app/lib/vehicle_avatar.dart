import 'package:flutter/material.dart';

enum VehicleBodyType { suv, citycar, sedan, wagon }

VehicleBodyType inferVehicleBodyType(String label, int slot) {
  final s = label.toLowerCase();
  const suvKeys = [
    'cr-v', 'crv', 'suv', 'rav4', 'qashqai', 'tucson', 'sportage', 'tiguan',
    'x1', 'x3', 'x5', 'q3', 'q5', 'stelvio', 'tonale', 'compass', 'renegade',
    'avenger', 'duster', 'captur', '2008', '3008', '5008', 'c-hr', 'chr',
    'cross', 't-roc', 't-cross', 'puma', 'kuga', 'formentor', 'ateca',
    'karoq', 'kodiaq', 'xc40', 'xc60', 'model y',
  ];
  for (final k in suvKeys) {
    if (s.contains(k)) return VehicleBodyType.suv;
  }
  const cityKeys = [
    't03', 'leapmotor', '500', 'panda', 'ypsilon', 'aygo', 'picanto', 'i10',
    'smart', 'twingo', 'ami', 'spring', 'c1', 'c3', 'ignis', 'swift', 'polo',
    'corsa', '208', 'clio', 'yaris', 'sandero', 'micra', 'mini', 'dolphin',
  ];
  for (final k in cityKeys) {
    if (s.contains(k)) return VehicleBodyType.citycar;
  }
  const wagonKeys = ['sw', 'wagon', 'touring', 'avant', 'variant', 'estate'];
  for (final k in wagonKeys) {
    if (s.contains(k)) return VehicleBodyType.wagon;
  }
  return slot == 2 ? VehicleBodyType.citycar : VehicleBodyType.suv;
}

class VehicleAvatarWidget extends StatelessWidget {
  final String label;
  final int slot;
  final double width;
  final double height;
  final bool isActive;

  const VehicleAvatarWidget({
    super.key,
    required this.label,
    required this.slot,
    this.width = 68,
    this.height = 38,
    this.isActive = false,
  });

  @override
  Widget build(BuildContext context) {
    final type = inferVehicleBodyType(label, slot);
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _VehicleSilhouettePainter(
          type: type,
          slot: slot,
          isActive: isActive,
        ),
      ),
    );
  }
}

class _VehicleSilhouettePainter extends CustomPainter {
  final VehicleBodyType type;
  final int slot;
  final bool isActive;

  const _VehicleSilhouettePainter({
    required this.type,
    required this.slot,
    required this.isActive,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final shadowPaint = Paint()..color = const Color(0x220F172A);
    canvas.drawOval(
      Rect.fromLTWH(w * 0.08, h * 0.78, w * 0.84, h * 0.16),
      shadowPaint,
    );

    final topColor = slot == 2
        ? const Color(0xFFBAC8D6)
        : (isActive ? const Color(0xFF7D8A99) : const Color(0xFF94A3B8));
    final bottomColor = slot == 2
        ? const Color(0xFF7A8B9C)
        : (isActive ? const Color(0xFF3E4A59) : const Color(0xFF556272));

    final bodyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [topColor, bottomColor],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    final glassPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF334155), Color(0xFF0F172A)],
      ).createShader(Rect.fromLTWH(0, h * 0.15, w, h * 0.45));

    final outlinePaint = Paint()
      ..color = const Color(0x330F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final body = Path();
    final glass = Path();

    if (type == VehicleBodyType.citycar) {
      body.moveTo(w * 0.14, h * 0.72);
      body.quadraticBezierTo(w * 0.13, h * 0.46, w * 0.24, h * 0.41);
      body.lineTo(w * 0.34, h * 0.20);
      body.quadraticBezierTo(w * 0.41, h * 0.14, w * 0.56, h * 0.15);
      body.lineTo(w * 0.72, h * 0.18);
      body.quadraticBezierTo(w * 0.83, h * 0.22, w * 0.87, h * 0.48);
      body.quadraticBezierTo(w * 0.90, h * 0.58, w * 0.87, h * 0.72);
      body.close();

      glass.moveTo(w * 0.36, h * 0.23);
      glass.lineTo(w * 0.70, h * 0.24);
      glass.quadraticBezierTo(w * 0.78, h * 0.27, w * 0.80, h * 0.43);
      glass.lineTo(w * 0.28, h * 0.43);
      glass.close();
    } else if (type == VehicleBodyType.suv || type == VehicleBodyType.wagon) {
      final rearDrop = type == VehicleBodyType.wagon ? 0.18 : 0.16;
      body.moveTo(w * 0.06, h * 0.72);
      body.quadraticBezierTo(w * 0.07, h * 0.47, w * 0.20, h * 0.43);
      body.lineTo(w * 0.31, h * 0.18);
      body.quadraticBezierTo(w * 0.36, h * 0.13, w * 0.45, h * 0.13);
      body.lineTo(w * 0.78, h * rearDrop);
      body.quadraticBezierTo(w * 0.88, h * 0.18, w * 0.92, h * 0.44);
      body.quadraticBezierTo(w * 0.95, h * 0.54, w * 0.93, h * 0.72);
      body.close();

      glass.moveTo(w * 0.34, h * 0.21);
      glass.lineTo(w * 0.77, h * (rearDrop + 0.06));
      glass.lineTo(w * 0.85, h * 0.42);
      glass.lineTo(w * 0.25, h * 0.42);
      glass.close();
    } else {
      body.moveTo(w * 0.06, h * 0.72);
      body.quadraticBezierTo(w * 0.08, h * 0.49, w * 0.22, h * 0.45);
      body.lineTo(w * 0.36, h * 0.22);
      body.quadraticBezierTo(w * 0.43, h * 0.17, w * 0.58, h * 0.17);
      body.lineTo(w * 0.76, h * 0.36);
      body.lineTo(w * 0.91, h * 0.43);
      body.quadraticBezierTo(w * 0.95, h * 0.52, w * 0.93, h * 0.72);
      body.close();

      glass.moveTo(w * 0.38, h * 0.24);
      glass.lineTo(w * 0.58, h * 0.24);
      glass.lineTo(w * 0.72, h * 0.42);
      glass.lineTo(w * 0.27, h * 0.42);
      glass.close();
    }

    canvas.drawPath(body, bodyPaint);
    canvas.drawPath(body, outlinePaint);
    canvas.drawPath(glass, glassPaint);

    // Montante centrale finestrino
    canvas.drawLine(
      Offset(w * 0.53, h * 0.21),
      Offset(w * 0.51, h * 0.43),
      Paint()
        ..color = bottomColor
        ..strokeWidth = 2.0,
    );

    // Faro anteriore e posteriore
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.08, h * 0.50, w * 0.08, h * 0.08),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xFFE0F2FE),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.85, h * 0.48, w * 0.06, h * 0.09),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xFFEF4444),
    );

    // Ruote + cerchi in lega
    final wheelRadius = type == VehicleBodyType.citycar ? h * 0.165 : h * 0.18;
    final wheelX = type == VehicleBodyType.citycar
        ? [w * 0.29, w * 0.72]
        : [w * 0.25, w * 0.76];
    final tirePaint = Paint()..color = const Color(0xFF1E293B);
    final rimPaint = Paint()..color = const Color(0xFFE2E8F0);
    final hubPaint = Paint()..color = const Color(0xFF64748B);

    for (final cx in wheelX) {
      final center = Offset(cx, h * 0.72);
      canvas.drawCircle(center, wheelRadius, tirePaint);
      canvas.drawCircle(center, wheelRadius * 0.56, rimPaint);
      canvas.drawCircle(center, wheelRadius * 0.22, hubPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _VehicleSilhouettePainter old) {
    return old.type != type || old.slot != slot || old.isActive != isActive;
  }
}
