import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class OnboardingStatus {
  /// Imposta a true se vuoi bloccare l'app finché l'email non è anche verificata via OTP.
  static const bool requireVerifiedEmail = false;

  final String email;
  final String phone;
  final bool emailVerified;
  final String carBrand;
  final String carModel;
  final String carCustomMakeModel;
  final String carPlate;
  final int? carLengthBand;

  const OnboardingStatus({
    this.email = '',
    this.phone = '',
    this.emailVerified = false,
    this.carBrand = '',
    this.carModel = '',
    this.carCustomMakeModel = '',
    this.carPlate = '',
    this.carLengthBand,
  });

  bool get hasValidEmail =>
      email.contains('@') && email.contains('.') && email.length >= 6;

  bool get hasValidPhone =>
      phone.replaceAll(RegExp(r'[^0-9]'), '').length >= 6;

  bool get isProfileComplete =>
      hasValidEmail && hasValidPhone && (!requireVerifiedEmail || emailVerified);

  bool get hasVehicleName =>
      carBrand.isNotEmpty || carModel.isNotEmpty || carCustomMakeModel.isNotEmpty;

  bool get hasValidPlate =>
      carPlate.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length >= 4;

  bool get hasValidLengthBand =>
      carLengthBand != null && carLengthBand! >= 1 && carLengthBand! <= 5;

  bool get isVehicleComplete =>
      hasVehicleName && hasValidPlate && hasValidLengthBand;

  bool get isComplete => isProfileComplete && isVehicleComplete;

  int get completedSteps =>
      (isProfileComplete ? 1 : 0) + (isVehicleComplete ? 1 : 0);

  List<String> get missingProfileFields {
    final missing = <String>[];
    if (!hasValidEmail) missing.add('Email');
    if (requireVerifiedEmail && hasValidEmail && !emailVerified) {
      missing.add('Verifica OTP Email');
    }
    if (!hasValidPhone) missing.add('Telefono');
    return missing;
  }

  List<String> get missingVehicleFields {
    final missing = <String>[];
    if (!hasVehicleName) missing.add('Marca/Modello');
    if (!hasValidPlate) missing.add('Targa');
    if (!hasValidLengthBand) missing.add('Fascia lunghezza');
    return missing;
  }

  String get vehicleSummary {
    final name = carCustomMakeModel.isNotEmpty
        ? carCustomMakeModel
        : '$carBrand $carModel'.trim();
    final parts = <String>[
      if (name.isNotEmpty) name,
      if (carPlate.isNotEmpty) carPlate,
      if (carLengthBand != null) 'Fascia $carLengthBand',
    ];
    return parts.join(' • ');
  }

  static Future<OnboardingStatus> fromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    return OnboardingStatus(
      email: (prefs.getString('user_email') ?? '').trim(),
      phone: (prefs.getString('user_phone') ?? '').trim(),
      emailVerified: prefs.getBool('email_verified') ?? false,
      carBrand: (prefs.getString('car_brand') ?? '').trim(),
      carModel: (prefs.getString('car_model') ?? '').trim(),
      carCustomMakeModel: (prefs.getString('car_custom_make_model') ?? '').trim(),
      carPlate: (prefs.getString('car_plate') ?? '').trim().toUpperCase(),
      carLengthBand: prefs.getInt('car_length_band'),
    );
  }
}

class MandatoryOnboardingScreen extends StatelessWidget {
  final OnboardingStatus status;
  final String userId;
  final String backendBaseUrl;
  final Future<void> Function() onOpenProfile;
  final Future<void> Function() onOpenVehicles;
  final Future<void> Function() onRecoverAccount;
  final Future<void> Function() onRetrySync;

  const MandatoryOnboardingScreen({
    super.key,
    required this.status,
    required this.userId,
    required this.backendBaseUrl,
    required this.onOpenProfile,
    required this.onOpenVehicles,
    required this.onRecoverAccount,
    required this.onRetrySync,
  });

  Widget _buildStepCard({
    required int stepNumber,
    required String title,
    required String subtitle,
    required bool completed,
    required List<String> missingFields,
    required String completedSummary,
    required IconData icon,
    required String actionLabel,
    required VoidCallback onPressed,
  }) {
    final Color borderColor = completed
        ? const Color(0xFF0F9D73)
        : const Color(0xFF1D63ED);
    final Color badgeBg = completed
        ? const Color(0xFFE6F7F1)
        : const Color(0xFFFFF3E0);
    final Color badgeFg = completed
        ? const Color(0xFF0F9D73)
        : const Color(0xFFC2410C);

    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: borderColor, width: completed ? 1.4 : 1.8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: completed
                      ? const Color(0xFF0F9D73)
                      : const Color(0xFF1D63ED),
                  foregroundColor: Colors.white,
                  child: Icon(completed ? Icons.check : icon, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Step $stepNumber • $title',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15.5,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    completed ? 'Completata' : 'Obbligatoria',
                    style: TextStyle(
                      color: badgeFg,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (completed)
              Text(
                completedSummary,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF0F766E),
                  fontWeight: FontWeight.w600,
                ),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFED7AA)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, size: 16, color: Color(0xFFC2410C)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Campi mancanti: ${missingFields.join(', ')}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF9A3412),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: completed
                    ? const Color(0xFFF1F5F9)
                    : const Color(0xFF1D63ED),
                foregroundColor: completed
                    ? const Color(0xFF0F172A)
                    : Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: onPressed,
              child: Text(
                completed ? 'Modifica $title' : actionLabel,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = status.completedSteps / 2.0;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFFF4F7FB),
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: const Color(0xFF1D63ED),
          foregroundColor: Colors.white,
          elevation: 0,
          title: const Text(
            'Configurazione iniziale ParkNow!',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFDDE3EC)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.lock_outline, color: Color(0xFF1D63ED), size: 22),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Completa i dati obbligatori per iniziare',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Text(
                          '${status.completedSteps}/2',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1D63ED),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Per utilizzare ParkNow! è necessario compilare sia la Scheda Utente sia la Scheda Veicolo principale (P1). Al termine l\'app si sbloccherà automaticamente.',
                      style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
                    ),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 8,
                        backgroundColor: const Color(0xFFE2E8F0),
                        valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF0F9D73)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _buildStepCard(
                stepNumber: 1,
                title: 'Scheda Utente',
                subtitle: 'Email, telefono e preferenze account',
                completed: status.isProfileComplete,
                missingFields: status.missingProfileFields,
                completedSummary: '${status.email} • ${status.phone}',
                icon: Icons.person_outline,
                actionLabel: 'Compila Scheda Utente',
                onPressed: () {
                  onOpenProfile();
                },
              ),
              const SizedBox(height: 12),
              _buildStepCard(
                stepNumber: 2,
                title: 'Scheda Veicolo (P1)',
                subtitle: 'Marca/Modello, targa e fascia di lunghezza',
                completed: status.isVehicleComplete,
                missingFields: status.missingVehicleFields,
                completedSummary: status.vehicleSummary,
                icon: Icons.directions_car_outlined,
                actionLabel: 'Compila Scheda Veicolo (P1)',
                onPressed: () {
                  onOpenVehicles();
                },
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1D63ED),
                  side: const BorderSide(color: Color(0xFFBFDBFE)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  onRecoverAccount();
                },
                icon: const Icon(Icons.mail_lock_outlined, size: 18),
                label: const Text('Hai già un account? Recupera via Email'),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () {
                  onRetrySync();
                },
                icon: const Icon(Icons.refresh, size: 17),
                label: const Text('Ho già salvato i dati, verifica ora'),
              ),
              const SizedBox(height: 6),
              Text(
                'ID dispositivo: $userId',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
