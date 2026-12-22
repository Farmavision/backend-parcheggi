import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum VehicleLengthBand {
  xsMicro(1, 'XS_MICRO', 'XS · Micro', 'Fino a 3,5 m'),
  sCity(2, 'S_CITY', 'S · City', '3,5 – 4,0 m'),
  mCompact(3, 'M_COMPACT', 'M · Compact', '4,0 – 4,5 m'),
  lSedanSuv(4, 'L_SEDAN_SUV', 'L · Sedan / SUV', '4,5 – 5,0 m'),
  xlLarge(5, 'XL_LARGE', 'XL · Large / Van', 'Oltre 5,0 m');

  final int code;
  final String keyName;
  final String shortLabel;
  final String rangeLabel;
  const VehicleLengthBand(this.code, this.keyName, this.shortLabel, this.rangeLabel);

  String get fullLabel => '$shortLabel ($rangeLabel)';

  static VehicleLengthBand? fromCode(int? code) {
    if (code == null) return null;
    for (final b in values) {
      if (b.code == code) return b;
    }
    return null;
  }
}

String normalizeVehicleSearchText(String input) {
  if (input.isEmpty) return '';
  const map = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a',
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
    'š': 's', 'ç': 'c', 'ñ': 'n',
  };
  final lower = input.toLowerCase();
  final sb = StringBuffer();
  for (int i = 0; i < lower.length; i++) {
    final ch = lower[i];
    final repl = map[ch];
    if (repl != null) {
      sb.write(repl);
    } else if (RegExp(r'[a-z0-9#+]').hasMatch(ch)) {
      sb.write(ch);
    } else {
      sb.write(' ');
    }
  }
  return sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _brandAliases(String brand) {
  switch (brand.toLowerCase()) {
    case 'volkswagen':
      return 'vw volkswagen';
    case 'mercedes-benz':
      return 'mercedes benz mb';
    case 'alfa romeo':
      return 'alfa romeo alfaromeo';
    case 'citroën':
      return 'citroen';
    case 'škoda':
      return 'skoda';
    case 'land rover':
      return 'landrover range rover';
    case 'bmw':
      return 'bmw serie';
    default:
      return '';
  }
}

class VehicleCatalogEntry {
  final String id;
  final String brand;
  final String model;
  final double lengthMeters;
  final VehicleLengthBand defaultBand;
  final String keywords;

  const VehicleCatalogEntry({
    required this.id,
    required this.brand,
    required this.model,
    required this.lengthMeters,
    required this.defaultBand,
    this.keywords = '',
  });

  String get displayName => '$brand $model';

  String get normalizedIndex =>
      normalizeVehicleSearchText('$brand $model ${_brandAliases(brand)} $keywords');
}

/// Catalogo open-source esteso dei modelli più diffusi nel parco circolante italiano/europeo.
const List<VehicleCatalogEntry> kVehicleCatalog = [
  // ================= 1 - XS_MICRO (<= 3.50 m) =================
  VehicleCatalogEntry(id: 'citroen_ami', brand: 'Citroën', model: 'Ami', lengthMeters: 2.41, defaultBand: VehicleLengthBand.xsMicro, keywords: 'microcar quadriciclo'),
  VehicleCatalogEntry(id: 'fiat_topolino', brand: 'Fiat', model: 'Topolino', lengthMeters: 2.53, defaultBand: VehicleLengthBand.xsMicro, keywords: 'microcar quadriciclo'),
  VehicleCatalogEntry(id: 'xev_yoyo', brand: 'XEV', model: 'Yoyo', lengthMeters: 2.53, defaultBand: VehicleLengthBand.xsMicro, keywords: 'microcar elettrica'),
  VehicleCatalogEntry(id: 'microlino', brand: 'Micro', model: 'Microlino', lengthMeters: 2.52, defaultBand: VehicleLengthBand.xsMicro),
  VehicleCatalogEntry(id: 'smart_fortwo', brand: 'Smart', model: 'ForTwo / EQ ForTwo', lengthMeters: 2.70, defaultBand: VehicleLengthBand.xsMicro, keywords: 'smart 2 posti'),
  VehicleCatalogEntry(id: 'aixam_city', brand: 'Aixam', model: 'City / Coupé', lengthMeters: 2.78, defaultBand: VehicleLengthBand.xsMicro, keywords: 'minicar microcar'),
  VehicleCatalogEntry(id: 'ligier_js50', brand: 'Ligier', model: 'JS50 / Myli', lengthMeters: 2.95, defaultBand: VehicleLengthBand.xsMicro, keywords: 'minicar microcar'),
  VehicleCatalogEntry(id: 'toyota_iq', brand: 'Toyota', model: 'iQ', lengthMeters: 2.99, defaultBand: VehicleLengthBand.xsMicro),
  VehicleCatalogEntry(id: 'fiat_seicento', brand: 'Fiat', model: 'Seicento (1998-2010)', lengthMeters: 3.34, defaultBand: VehicleLengthBand.xsMicro),
  VehicleCatalogEntry(id: 'citroen_c1', brand: 'Citroën', model: 'C1', lengthMeters: 3.47, defaultBand: VehicleLengthBand.xsMicro),
  VehicleCatalogEntry(id: 'peugeot_107_108', brand: 'Peugeot', model: '107 / 108', lengthMeters: 3.48, defaultBand: VehicleLengthBand.xsMicro),
  VehicleCatalogEntry(id: 'toyota_aygo', brand: 'Toyota', model: 'Aygo (fino al 2021)', lengthMeters: 3.47, defaultBand: VehicleLengthBand.xsMicro),
  VehicleCatalogEntry(id: 'smart_forfour', brand: 'Smart', model: 'ForFour', lengthMeters: 3.49, defaultBand: VehicleLengthBand.xsMicro, keywords: 'smart 4 posti'),
  VehicleCatalogEntry(id: 'suzuki_celerio', brand: 'Suzuki', model: 'Alto / Celerio', lengthMeters: 3.50, defaultBand: VehicleLengthBand.xsMicro),

  // ================= 2 - S_CITY (3.50 - 4.00 m) =================
  VehicleCatalogEntry(id: 'fiat_500', brand: 'Fiat', model: '500 / 500e', lengthMeters: 3.57, defaultBand: VehicleLengthBand.sCity, keywords: 'cinquecento'),
  VehicleCatalogEntry(id: 'abarth_595', brand: 'Abarth', model: '500 / 595 / 695', lengthMeters: 3.66, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'fiat_panda', brand: 'Fiat', model: 'Panda / Pandina', lengthMeters: 3.65, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'fiat_grande_panda', brand: 'Fiat', model: 'Grande Panda', lengthMeters: 3.99, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'vw_up', brand: 'Volkswagen', model: 'up! / e-up!', lengthMeters: 3.60, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'skoda_citigo', brand: 'Škoda', model: 'Citigo', lengthMeters: 3.60, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'seat_mii', brand: 'SEAT', model: 'Mii', lengthMeters: 3.56, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'kia_picanto', brand: 'Kia', model: 'Picanto', lengthMeters: 3.60, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'hyundai_i10', brand: 'Hyundai', model: 'i10', lengthMeters: 3.67, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'hyundai_inster', brand: 'Hyundai', model: 'Inster', lengthMeters: 3.83, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'renault_twingo', brand: 'Renault', model: 'Twingo', lengthMeters: 3.61, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'leapmotor_t03', brand: 'Leapmotor', model: 'T03', lengthMeters: 3.62, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'dr_1_0', brand: 'DR', model: '1.0 EV', lengthMeters: 3.20, defaultBand: VehicleLengthBand.xsMicro),
  VehicleCatalogEntry(id: 'opel_karl_adam', brand: 'Opel', model: 'Karl / Adam / Agila', lengthMeters: 3.68, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'toyota_aygo_x', brand: 'Toyota', model: 'Aygo X', lengthMeters: 3.70, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'suzuki_ignis', brand: 'Suzuki', model: 'Ignis', lengthMeters: 3.70, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'suzuki_jimny', brand: 'Suzuki', model: 'Jimny', lengthMeters: 3.65, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'dacia_spring', brand: 'Dacia', model: 'Spring', lengthMeters: 3.73, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'mitsubishi_spacestar', brand: 'Mitsubishi', model: 'Space Star', lengthMeters: 3.85, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'lancia_ypsilon_classic', brand: 'Lancia', model: 'Ypsilon (fino al 2023)', lengthMeters: 3.84, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'suzuki_swift', brand: 'Suzuki', model: 'Swift', lengthMeters: 3.86, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'mini_cooper_3p', brand: 'MINI', model: 'Cooper 3 porte', lengthMeters: 3.88, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'mini_cooper_5p', brand: 'MINI', model: 'Cooper 5 porte', lengthMeters: 4.02, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'ford_ka', brand: 'Ford', model: 'Ka / Ka+', lengthMeters: 3.94, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'toyota_yaris', brand: 'Toyota', model: 'Yaris', lengthMeters: 3.94, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'mazda_2', brand: 'Mazda', model: 'Mazda2', lengthMeters: 3.94, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'renault_5', brand: 'Renault', model: '5 E-Tech', lengthMeters: 3.92, defaultBand: VehicleLengthBand.sCity, keywords: 'r5'),
  VehicleCatalogEntry(id: 'nissan_micra', brand: 'Nissan', model: 'Micra', lengthMeters: 4.00, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'citroen_c3', brand: 'Citroën', model: 'C3 / ë-C3', lengthMeters: 4.00, defaultBand: VehicleLengthBand.sCity),
  VehicleCatalogEntry(id: 'peugeot_206_207', brand: 'Peugeot', model: '206 / 207', lengthMeters: 3.99, defaultBand: VehicleLengthBand.sCity),

  // ================= 3 - M_COMPACT (4.00 - 4.50 m) =================
  VehicleCatalogEntry(id: 'audi_a1', brand: 'Audi', model: 'A1 Sportback', lengthMeters: 4.03, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'honda_jazz', brand: 'Honda', model: 'Jazz', lengthMeters: 4.04, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'hyundai_i20', brand: 'Hyundai', model: 'i20', lengthMeters: 4.04, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'renault_clio', brand: 'Renault', model: 'Clio', lengthMeters: 4.05, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'renault_zoe', brand: 'Renault', model: 'Zoe', lengthMeters: 4.09, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'mitsubishi_colt', brand: 'Mitsubishi', model: 'Colt', lengthMeters: 4.05, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'ford_fiesta', brand: 'Ford', model: 'Fiesta', lengthMeters: 4.05, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'fiat_punto', brand: 'Fiat', model: 'Punto / Grande Punto', lengthMeters: 4.06, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'alfa_mito', brand: 'Alfa Romeo', model: 'MiTo', lengthMeters: 4.06, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'peugeot_208', brand: 'Peugeot', model: '208 / e-208', lengthMeters: 4.06, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'opel_corsa', brand: 'Opel', model: 'Corsa', lengthMeters: 4.06, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'seat_ibiza', brand: 'SEAT', model: 'Ibiza', lengthMeters: 4.06, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'kia_rio', brand: 'Kia', model: 'Rio', lengthMeters: 4.07, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'vw_polo', brand: 'Volkswagen', model: 'Polo', lengthMeters: 4.07, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'lancia_ypsilon_2024', brand: 'Lancia', model: 'Nuova Ypsilon (2024+)', lengthMeters: 4.08, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'jeep_avenger', brand: 'Jeep', model: 'Avenger', lengthMeters: 4.08, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'dacia_sandero', brand: 'Dacia', model: 'Sandero Streetway / Stepway', lengthMeters: 4.09, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'skoda_fabia', brand: 'Škoda', model: 'Fabia', lengthMeters: 4.11, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'mg_3', brand: 'MG', model: 'MG3', lengthMeters: 4.11, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'vw_tcross', brand: 'Volkswagen', model: 'T-Cross', lengthMeters: 4.13, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'kia_stonic', brand: 'Kia', model: 'Stonic', lengthMeters: 4.14, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'seat_arona', brand: 'SEAT', model: 'Arona', lengthMeters: 4.15, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'opel_mokka', brand: 'Opel', model: 'Mokka', lengthMeters: 4.15, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'fiat_600', brand: 'Fiat', model: '600 / 600e', lengthMeters: 4.17, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'alfa_junior', brand: 'Alfa Romeo', model: 'Junior', lengthMeters: 4.17, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'suzuki_vitara', brand: 'Suzuki', model: 'Vitara', lengthMeters: 4.18, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'toyota_yaris_cross', brand: 'Toyota', model: 'Yaris Cross', lengthMeters: 4.18, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'hyundai_bayon', brand: 'Hyundai', model: 'Bayon', lengthMeters: 4.18, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'ford_puma', brand: 'Ford', model: 'Puma', lengthMeters: 4.19, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'audi_q2', brand: 'Audi', model: 'Q2', lengthMeters: 4.21, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'nissan_juke', brand: 'Nissan', model: 'Juke', lengthMeters: 4.21, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'renault_captur', brand: 'Renault', model: 'Captur', lengthMeters: 4.23, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'volvo_ex30', brand: 'Volvo', model: 'EX30', lengthMeters: 4.23, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'jeep_renegade', brand: 'Jeep', model: 'Renegade', lengthMeters: 4.24, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'vw_troc', brand: 'Volkswagen', model: 'T-Roc', lengthMeters: 4.24, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'fiat_500l', brand: 'Fiat', model: '500L', lengthMeters: 4.24, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'skoda_kamiq', brand: 'Škoda', model: 'Kamiq', lengthMeters: 4.24, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'fiat_500x', brand: 'Fiat', model: '500X', lengthMeters: 4.26, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'vw_taigo', brand: 'Volkswagen', model: 'Taigo', lengthMeters: 4.27, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'vw_id3', brand: 'Volkswagen', model: 'ID.3', lengthMeters: 4.26, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'smart_hashtag1', brand: 'Smart', model: '#1', lengthMeters: 4.27, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'vw_golf', brand: 'Volkswagen', model: 'Golf', lengthMeters: 4.28, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'mg_4', brand: 'MG', model: 'MG4', lengthMeters: 4.29, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'byd_dolphin', brand: 'BYD', model: 'Dolphin', lengthMeters: 4.29, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'peugeot_2008', brand: 'Peugeot', model: '2008 / e-2008', lengthMeters: 4.30, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'suzuki_scross', brand: 'Suzuki', model: 'S-Cross', lengthMeters: 4.30, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'mg_zs', brand: 'MG', model: 'ZS', lengthMeters: 4.32, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'cupra_born', brand: 'Cupra', model: 'Born', lengthMeters: 4.32, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'dacia_duster', brand: 'Dacia', model: 'Duster', lengthMeters: 4.34, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'hyundai_i30', brand: 'Hyundai', model: 'i30', lengthMeters: 4.34, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'hyundai_kona', brand: 'Hyundai', model: 'Kona', lengthMeters: 4.35, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'alfa_giulietta', brand: 'Alfa Romeo', model: 'Giulietta', lengthMeters: 4.35, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'audi_a3', brand: 'Audi', model: 'A3 Sportback', lengthMeters: 4.35, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'citroen_c4', brand: 'Citroën', model: 'C4 / ë-C4', lengthMeters: 4.36, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'citroen_c3_aircross', brand: 'Citroën', model: 'C3 Aircross', lengthMeters: 4.39, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'bmw_serie1', brand: 'BMW', model: 'Serie 1', lengthMeters: 4.36, defaultBand: VehicleLengthBand.mCompact, keywords: '116d 118d 120i'),
  VehicleCatalogEntry(id: 'peugeot_308', brand: 'Peugeot', model: '308', lengthMeters: 4.37, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'opel_astra', brand: 'Opel', model: 'Astra', lengthMeters: 4.37, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'toyota_chr', brand: 'Toyota', model: 'C-HR', lengthMeters: 4.36, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'toyota_corolla', brand: 'Toyota', model: 'Corolla 5 porte', lengthMeters: 4.37, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'fiat_tipo_5p', brand: 'Fiat', model: 'Tipo 5 porte', lengthMeters: 4.37, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'seat_leon', brand: 'SEAT', model: 'Leon', lengthMeters: 4.37, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'skoda_scala', brand: 'Škoda', model: 'Scala', lengthMeters: 4.36, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'skoda_karoq', brand: 'Škoda', model: 'Karoq', lengthMeters: 4.39, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'seat_ateca', brand: 'SEAT', model: 'Ateca', lengthMeters: 4.38, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'ford_focus', brand: 'Ford', model: 'Focus', lengthMeters: 4.38, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'mazda_cx30', brand: 'Mazda', model: 'CX-30', lengthMeters: 4.40, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'jeep_compass', brand: 'Jeep', model: 'Compass', lengthMeters: 4.40, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'smart_hashtag3', brand: 'Smart', model: '#3', lengthMeters: 4.40, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'omoda_5', brand: 'Omoda', model: 'Omoda 5', lengthMeters: 4.40, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'mercedes_classe_a', brand: 'Mercedes-Benz', model: 'Classe A', lengthMeters: 4.42, defaultBand: VehicleLengthBand.mCompact, keywords: 'a180 a200'),
  VehicleCatalogEntry(id: 'mercedes_gla', brand: 'Mercedes-Benz', model: 'GLA / Classe B', lengthMeters: 4.41, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'kia_niro_xceed', brand: 'Kia', model: 'Niro / Ceed / XCeed', lengthMeters: 4.42, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'volvo_xc40', brand: 'Volvo', model: 'XC40 / EX40', lengthMeters: 4.44, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'mini_countryman', brand: 'MINI', model: 'Countryman', lengthMeters: 4.44, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'nissan_qashqai', brand: 'Nissan', model: 'Qashqai', lengthMeters: 4.43, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'cupra_formentor', brand: 'Cupra', model: 'Formentor', lengthMeters: 4.45, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'byd_atto3', brand: 'BYD', model: 'Atto 3', lengthMeters: 4.46, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'audi_q3', brand: 'Audi', model: 'Q3 / Q3 Sportback', lengthMeters: 4.48, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'hyundai_tucson', brand: 'Hyundai', model: 'Tucson', lengthMeters: 4.50, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'bmw_x1', brand: 'BMW', model: 'X1 / iX1', lengthMeters: 4.50, defaultBand: VehicleLengthBand.mCompact),
  VehicleCatalogEntry(id: 'dr_4_5', brand: 'DR', model: '3.0 / 4.0 / 5.0', lengthMeters: 4.35, defaultBand: VehicleLengthBand.mCompact),

  // ================= 4 - L_SEDAN_SUV (4.50 - 5.00 m) =================
  VehicleCatalogEntry(id: 'kia_sportage', brand: 'Kia', model: 'Sportage', lengthMeters: 4.52, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'alfa_tonale', brand: 'Alfa Romeo', model: 'Tonale', lengthMeters: 4.53, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'peugeot_3008', brand: 'Peugeot', model: '3008', lengthMeters: 4.54, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'vw_tiguan', brand: 'Volkswagen', model: 'Tiguan', lengthMeters: 4.54, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'dacia_jogger', brand: 'Dacia', model: 'Jogger / Bigster', lengthMeters: 4.55, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'renault_austral_arkana', brand: 'Renault', model: 'Austral / Arkana', lengthMeters: 4.55, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'fiat_tipo_sw', brand: 'Fiat', model: 'Tipo Station Wagon', lengthMeters: 4.57, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'citroen_c5_aircross', brand: 'Citroën', model: 'C5 Aircross', lengthMeters: 4.50, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'mazda_cx5', brand: 'Mazda', model: 'CX-5', lengthMeters: 4.58, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'vw_id4', brand: 'Volkswagen', model: 'ID.4 / ID.5', lengthMeters: 4.58, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'audi_q4_etron', brand: 'Audi', model: 'Q4 e-tron', lengthMeters: 4.59, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'toyota_rav4', brand: 'Toyota', model: 'RAV4', lengthMeters: 4.60, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'ford_kuga', brand: 'Ford', model: 'Kuga', lengthMeters: 4.61, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'hyundai_ioniq5', brand: 'Hyundai', model: 'IONIQ 5', lengthMeters: 4.64, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'alfa_giulia', brand: 'Alfa Romeo', model: 'Giulia', lengthMeters: 4.64, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'opel_grandland', brand: 'Opel', model: 'Grandland', lengthMeters: 4.65, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'toyota_corolla_ts', brand: 'Toyota', model: 'Corolla Touring Sports', lengthMeters: 4.65, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'skoda_enyaq', brand: 'Škoda', model: 'Enyaq', lengthMeters: 4.65, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'mg_hs', brand: 'MG', model: 'HS / EHS', lengthMeters: 4.66, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'nissan_xtrail', brand: 'Nissan', model: 'X-Trail', lengthMeters: 4.68, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'audi_q5', brand: 'Audi', model: 'Q5 / Q5 Sportback', lengthMeters: 4.68, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'alfa_stelvio', brand: 'Alfa Romeo', model: 'Stelvio', lengthMeters: 4.69, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'skoda_octavia', brand: 'Škoda', model: 'Octavia / Octavia Wagon', lengthMeters: 4.70, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'honda_crv', brand: 'Honda', model: 'CR-V', lengthMeters: 4.71, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'bmw_serie3', brand: 'BMW', model: 'Serie 3 / Touring', lengthMeters: 4.71, defaultBand: VehicleLengthBand.lSedanSuv, keywords: '318d 320d 330i'),
  VehicleCatalogEntry(id: 'volvo_xc60', brand: 'Volvo', model: 'XC60 / V60', lengthMeters: 4.71, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'mercedes_glc', brand: 'Mercedes-Benz', model: 'GLC / CLA / GLB', lengthMeters: 4.72, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'tesla_model_3', brand: 'Tesla', model: 'Model 3', lengthMeters: 4.72, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'tesla_model_y', brand: 'Tesla', model: 'Model Y', lengthMeters: 4.75, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'bmw_x3', brand: 'BMW', model: 'X3 / X4 / i4', lengthMeters: 4.75, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'mercedes_classe_c', brand: 'Mercedes-Benz', model: 'Classe C / SW', lengthMeters: 4.75, defaultBand: VehicleLengthBand.lSedanSuv, keywords: 'c200 c220d'),
  VehicleCatalogEntry(id: 'skoda_kodiaq', brand: 'Škoda', model: 'Kodiaq', lengthMeters: 4.76, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'audi_a4_a5', brand: 'Audi', model: 'A4 / A5 / Avant', lengthMeters: 4.76, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'byd_seal', brand: 'BYD', model: 'Seal / Seal U', lengthMeters: 4.79, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'peugeot_5008', brand: 'Peugeot', model: '5008 / 508', lengthMeters: 4.79, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'porsche_macan', brand: 'Porsche', model: 'Macan', lengthMeters: 4.78, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'maserati_grecale', brand: 'Maserati', model: 'Grecale', lengthMeters: 4.85, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'range_rover_evoque_velar', brand: 'Land Rover', model: 'Range Rover Evoque / Velar', lengthMeters: 4.80, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'vw_passat', brand: 'Volkswagen', model: 'Passat', lengthMeters: 4.92, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'skoda_superb', brand: 'Škoda', model: 'Superb', lengthMeters: 4.91, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'audi_a6', brand: 'Audi', model: 'A6 / A6 Avant', lengthMeters: 4.94, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'mercedes_classe_e', brand: 'Mercedes-Benz', model: 'Classe E / GLE', lengthMeters: 4.95, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'volvo_xc90', brand: 'Volvo', model: 'XC90', lengthMeters: 4.95, defaultBand: VehicleLengthBand.lSedanSuv),
  VehicleCatalogEntry(id: 'bmw_x5', brand: 'BMW', model: 'X5 / X6', lengthMeters: 4.94, defaultBand: VehicleLengthBand.lSedanSuv),

  // ================= 5 - XL_LARGE (> 5.00 m) =================
  VehicleCatalogEntry(id: 'tesla_model_s_x', brand: 'Tesla', model: 'Model S / Model X', lengthMeters: 5.02, defaultBand: VehicleLengthBand.xlLarge),
  VehicleCatalogEntry(id: 'bmw_serie5', brand: 'BMW', model: 'Serie 5 / i5 (2024+)', lengthMeters: 5.06, defaultBand: VehicleLengthBand.xlLarge),
  VehicleCatalogEntry(id: 'audi_q7_q8', brand: 'Audi', model: 'Q7 / Q8', lengthMeters: 5.07, defaultBand: VehicleLengthBand.xlLarge),
  VehicleCatalogEntry(id: 'range_rover', brand: 'Land Rover', model: 'Range Rover / Defender 110', lengthMeters: 5.05, defaultBand: VehicleLengthBand.xlLarge),
  VehicleCatalogEntry(id: 'mercedes_vclass', brand: 'Mercedes-Benz', model: 'Classe V / Vito', lengthMeters: 5.14, defaultBand: VehicleLengthBand.xlLarge, keywords: 'van pulmino'),
  VehicleCatalogEntry(id: 'vw_multivan', brand: 'Volkswagen', model: 'Multivan / Transporter / Caravelle', lengthMeters: 5.17, defaultBand: VehicleLengthBand.xlLarge, keywords: 'van furgone'),
  VehicleCatalogEntry(id: 'ford_transit_custom', brand: 'Ford', model: 'Tourneo / Transit Custom', lengthMeters: 5.05, defaultBand: VehicleLengthBand.xlLarge, keywords: 'van furgone'),
  VehicleCatalogEntry(id: 'ford_ranger', brand: 'Ford', model: 'Ranger', lengthMeters: 5.37, defaultBand: VehicleLengthBand.xlLarge, keywords: 'pickup'),
  VehicleCatalogEntry(id: 'toyota_hilux', brand: 'Toyota', model: 'Hilux / Proace', lengthMeters: 5.33, defaultBand: VehicleLengthBand.xlLarge, keywords: 'pickup van'),
  VehicleCatalogEntry(id: 'renault_trafic', brand: 'Renault', model: 'Trafic / Master', lengthMeters: 5.08, defaultBand: VehicleLengthBand.xlLarge, keywords: 'furgone van'),
  VehicleCatalogEntry(id: 'fiat_ducato_scudo', brand: 'Fiat', model: 'Ducato / Scudo / Talento', lengthMeters: 5.31, defaultBand: VehicleLengthBand.xlLarge, keywords: 'furgone camper van'),
  VehicleCatalogEntry(id: 'iveco_daily', brand: 'Iveco', model: 'Daily', lengthMeters: 5.56, defaultBand: VehicleLengthBand.xlLarge, keywords: 'furgone'),
];

VehicleCatalogEntry? findCatalogEntryById(String? id) {
  if (id == null || id.trim().isEmpty) return null;
  final target = id.trim();
  for (final e in kVehicleCatalog) {
    if (e.id == target) return e;
  }
  return null;
}

List<VehicleCatalogEntry> searchVehicleCatalog(String rawQuery, {int? bandFilter}) {
  final tokens = normalizeVehicleSearchText(rawQuery)
      .split(' ')
      .where((t) => t.isNotEmpty)
      .toList();
  return kVehicleCatalog.where((entry) {
    if (bandFilter != null && entry.defaultBand.code != bandFilter) {
      return false;
    }
    if (tokens.isEmpty) return true;
    final idx = entry.normalizedIndex;
    for (final t in tokens) {
      if (!idx.contains(t)) return false;
    }
    return true;
  }).toList();
}

VehicleCatalogEntry? matchVehicleInCatalog(String? brand, String? model) {
  final b = (brand ?? '').trim();
  final m = (model ?? '').trim();
  if (m.isEmpty) return null;
  final matches = searchVehicleCatalog('$b $m');
  if (matches.length == 1) return matches.first;
  final normModel = normalizeVehicleSearchText(m);
  for (final item in matches) {
    if (normalizeVehicleSearchText(item.model) == normModel) return item;
  }
  return null;
}

enum CompatibilityTone { green, yellow, orangeRed, unknown }

class ParkingCompatibilityConfig {
  static const String _prefsKey = 'parking_compatibility_texts_v1';

  static const String defaultCdsDisclaimer =
      'Le indicazioni di parcheggio sono fornite dalla community e vanno sempre verificate sul posto nel rispetto del Codice della Strada e della segnaletica vigente.';
  static const String defaultSizeWarningYellow =
      'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (spazio al limite).';
  static const String defaultSizeWarningRed =
      'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (stallo stretto per il tuo mezzo).';
  static const String defaultSizeWarning =
      'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto.';

  final String cdsDisclaimer;
  final String warningYellow;
  final String warningRed;
  final String warningFallback;

  const ParkingCompatibilityConfig({
    this.cdsDisclaimer = defaultCdsDisclaimer,
    this.warningYellow = defaultSizeWarningYellow,
    this.warningRed = defaultSizeWarningRed,
    this.warningFallback = defaultSizeWarning,
  });

  factory ParkingCompatibilityConfig.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const ParkingCompatibilityConfig();
    String pick(String k, String fb) {
      final v = m[k]?.toString().trim();
      return (v != null && v.isNotEmpty) ? v : fb;
    }

    final fallback = pick('parking_size_warning_text', defaultSizeWarning);
    return ParkingCompatibilityConfig(
      cdsDisclaimer: pick('parking_cds_disclaimer_text', defaultCdsDisclaimer),
      warningYellow: pick('parking_size_warning_yellow', fallback),
      warningRed: pick('parking_size_warning_red', fallback),
      warningFallback: fallback,
    );
  }

  Map<String, String> toMap() => {
        'parking_cds_disclaimer_text': cdsDisclaimer,
        'parking_size_warning_yellow': warningYellow,
        'parking_size_warning_red': warningRed,
        'parking_size_warning_text': warningFallback,
      };

  static Future<ParkingCompatibilityConfig> loadCached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = json.decode(raw);
        if (decoded is Map) {
          return ParkingCompatibilityConfig.fromMap(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
    return const ParkingCompatibilityConfig();
  }

  static Future<ParkingCompatibilityConfig> cacheFromMap(Map<String, dynamic>? m) async {
    final cfg = ParkingCompatibilityConfig.fromMap(m);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, json.encode(cfg.toMap()));
    } catch (_) {}
    return cfg;
  }
}

class ParkingCompatibilityResult {
  final CompatibilityTone tone;
  final int? delta;
  final Color color;
  final Color foregroundOnColor;

  const ParkingCompatibilityResult({
    required this.tone,
    required this.delta,
    required this.color,
    required this.foregroundOnColor,
  });

  bool get showSizeWarning =>
      tone == CompatibilityTone.yellow || tone == CompatibilityTone.orangeRed;

  String warningMessage(ParkingCompatibilityConfig cfg) {
    switch (tone) {
      case CompatibilityTone.yellow:
        return cfg.warningYellow;
      case CompatibilityTone.orangeRed:
        return cfg.warningRed;
      case CompatibilityTone.green:
      case CompatibilityTone.unknown:
        return '';
    }
  }
}

ParkingCompatibilityResult evaluateParkingCompatibility({
  required int? userLengthBand,
  required int? vacatedLengthBand,
}) {
  if (vacatedLengthBand == null || userLengthBand == null) {
    return const ParkingCompatibilityResult(
      tone: CompatibilityTone.unknown,
      delta: null,
      color: Color(0xFF9E9E9E),
      foregroundOnColor: Colors.white,
    );
  }
  final delta = userLengthBand - vacatedLengthBand;
  if (delta <= 0) {
    return ParkingCompatibilityResult(
      tone: CompatibilityTone.green,
      delta: delta,
      color: const Color(0xFF2E7D32),
      foregroundOnColor: Colors.white,
    );
  }
  if (delta == 1) {
    return ParkingCompatibilityResult(
      tone: CompatibilityTone.yellow,
      delta: delta,
      color: const Color(0xFFFBC02D),
      foregroundOnColor: const Color(0xFF1A1A1A),
    );
  }
  return ParkingCompatibilityResult(
    tone: CompatibilityTone.orangeRed,
    delta: delta,
    color: const Color(0xFFE65100), // Arancione deciso (evita effetto sirena col blu)
    foregroundOnColor: Colors.white,
  );
}

enum ParkingPinPhase { incomingEta, justReleasedBlink, postReleaseQuestion }

/// PIN dinamico a 3 fasi pilotato dal tick condiviso a 1s della mappa (zero timer per-marker).
class DynamicParkingPin extends StatelessWidget {
  final ParkingPinPhase phase;
  final int? etaMinutes;
  final String? customSymbol;
  final bool showScheduleIcon;
  final bool blinkShowCompatEmpty;
  final ParkingCompatibilityResult compatibility;
  final double size;

  const DynamicParkingPin({
    super.key,
    required this.phase,
    required this.compatibility,
    this.etaMinutes,
    this.customSymbol,
    this.showScheduleIcon = false,
    this.blinkShowCompatEmpty = false,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context) {
    final comp = compatibility;
    final bool isPost = phase == ParkingPinPhase.postReleaseQuestion;
    final double targetOpacity = isPost ? 0.70 : 1.0;

    if (phase == ParkingPinPhase.justReleasedBlink) {
      const blueBg = Color(0xFF1565C0);
      final bg = blinkShowCompatEmpty ? comp.color : blueBg;
      return AnimatedContainer(
        duration: const Duration(milliseconds: 225),
        curve: Curves.easeInOut,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2),
          boxShadow: const [
            BoxShadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 2)),
          ],
        ),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 225),
          opacity: blinkShowCompatEmpty ? 0.0 : 1.0,
          child: const Text(
            'P',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 16,
              height: 1.0,
            ),
          ),
        ),
      );
    }

    Widget inner;
    if (phase == ParkingPinPhase.incomingEta && showScheduleIcon) {
      inner = Icon(Icons.schedule_rounded, color: comp.foregroundOnColor, size: 21);
    } else {
      final String text;
      if (phase == ParkingPinPhase.incomingEta) {
        if (customSymbol != null && customSymbol!.isNotEmpty) {
          text = customSymbol!;
        } else if (etaMinutes != null && etaMinutes! > 0) {
          text = '${etaMinutes}m';
        } else {
          text = 'P';
        }
      } else {
        text = '?';
      }
      inner = Text(
        text,
        style: TextStyle(
          color: comp.foregroundOnColor,
          fontWeight: FontWeight.w800,
          fontSize: text.length >= 3 ? 12 : (text == '?' ? 16 : 14),
          height: 1.0,
        ),
      );
    }

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 225),
      opacity: targetOpacity,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 225),
        curve: Curves.easeInOut,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: comp.color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2),
          boxShadow: const [
            BoxShadow(color: Color(0x38000000), blurRadius: 4, offset: Offset(0, 2)),
          ],
        ),
        child: inner,
      ),
    );
  }
}

class ParkingDisclaimersBox extends StatelessWidget {
  final ParkingCompatibilityConfig config;
  final ParkingCompatibilityResult compatibility;
  final int? vacatedLengthBand;
  final int? userLengthBand;

  const ParkingDisclaimersBox({
    super.key,
    required this.config,
    required this.compatibility,
    this.vacatedLengthBand,
    this.userLengthBand,
  });

  @override
  Widget build(BuildContext context) {
    final vacatedBand = VehicleLengthBand.fromCode(vacatedLengthBand);
    final userBand = VehicleLengthBand.fromCode(userLengthBand);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (vacatedBand != null || userBand != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (vacatedBand != null)
                  Row(
                    children: [
                      Icon(Icons.straighten, size: 16, color: Colors.grey.shade700),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Auto uscente: ${vacatedBand.fullLabel}',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.grey.shade800),
                        ),
                      ),
                    ],
                  ),
                if (userBand != null) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(Icons.directions_car_outlined, size: 16, color: Colors.grey.shade700),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'La tua auto: ${userBand.fullLabel}',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        if (compatibility.showSizeWarning) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: compatibility.color.withAlpha(36),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: compatibility.color, width: 1.2),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: compatibility.tone == CompatibilityTone.yellow
                      ? const Color(0xFF8D6E00)
                      : compatibility.color,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    compatibility.warningMessage(config),
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1E1E1E)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 16, color: Colors.grey.shade700),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  config.cdsDisclaimer,
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade800, height: 1.3),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
