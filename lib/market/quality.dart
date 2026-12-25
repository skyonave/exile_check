import '../parser/item.dart';

/// Clipboard numbers are already rounded and include current quality.
/// These estimates are for display only, never for the Trade request.
class QualityPreview {
  QualityPreview(PoeItem item) : quality = item.quality ?? 0;
  final num quality;
  bool get available => quality >= 0 && quality < 20;
  int _project(num value) => (value * 120 / (100 + quality)).round();

  int? defence(Field field, num value) {
    if (!available ||
        !const {
          Field.armour,
          Field.evasion,
          Field.energyShield,
          Field.ward,
        }.contains(field)) {
      return null;
    }
    return _project(value);
  }

  Damage at20(Damage damage) {
    if (!available || damage.type != DamageType.physical) return damage;
    return (
      type: damage.type,
      min: _project(damage.min),
      max: _project(damage.max),
    );
  }
}
