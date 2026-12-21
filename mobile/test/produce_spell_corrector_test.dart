import 'package:flutter_test/flutter_test.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';

void main() {
  group('ProduceSpellCorrector', () {
    test('unifies potato, potatoes, potatos, shangi potato, and waru into Potatoes', () {
      const variants = [
        'potato',
        'Potato',
        'potatoes',
        'POTATOES',
        'potatos',
        'patato',
        'pottatoes',
        'shangi potato',
        'Potatoes (Shangi)',
        'waru',
        'warus',
      ];
      for (final v in variants) {
        expect(
          ProduceSpellCorrector.canonicalKey(v),
          'potatoes',
          reason: 'Expected "$v" -> canonicalKey "potatoes"',
        );
        expect(
          ProduceSpellCorrector.autoCorrectProductName(v),
          'Potatoes',
          reason: 'Expected "$v" -> display "Potatoes"',
        );
      }
    });

    test('preserves distinct varieties like Sweet Potatoes and Cherry Tomatoes', () {
      expect(
        ProduceSpellCorrector.autoCorrectProductName('sweet potato'),
        'Sweet Potatoes',
      );
      expect(
        ProduceSpellCorrector.autoCorrectProductName('cherry tomato'),
        'Cherry Tomatoes',
      );
      expect(
        ProduceSpellCorrector.autoCorrectProductName('red onion'),
        'Red Onions',
      );
      expect(
        ProduceSpellCorrector.autoCorrectProductName('white onion'),
        'White Onions',
      );
      expect(
        ProduceSpellCorrector.autoCorrectProductName('spring onion'),
        'Spring Onions',
      );
    });

    test('auto-corrects common produce typos and Kenyan aliases', () {
      expect(ProduceSpellCorrector.autoCorrectProductName('tomatos'), 'Tomatoes');
      expect(ProduceSpellCorrector.autoCorrectProductName('roma tomato'), 'Tomatoes');
      expect(ProduceSpellCorrector.autoCorrectProductName('cabage'), 'Cabbage');
      expect(ProduceSpellCorrector.autoCorrectProductName('carot'), 'Carrots');
      expect(ProduceSpellCorrector.autoCorrectProductName('spinch'), 'Spinach');
      expect(ProduceSpellCorrector.autoCorrectProductName('dania'), 'Coriander');
      expect(ProduceSpellCorrector.autoCorrectProductName('hoho'), 'Capsicum');
      expect(ProduceSpellCorrector.autoCorrectProductName('avacado'), 'Avocado');
      expect(ProduceSpellCorrector.autoCorrectProductName('banna'), 'Bananas');
      expect(ProduceSpellCorrector.autoCorrectProductName('onoin'), 'Onions');
      expect(ProduceSpellCorrector.autoCorrectProductName('brocoli'), 'Broccoli');
      expect(ProduceSpellCorrector.autoCorrectProductName('zuccini'), 'Zucchini');
    });

    test('suggestProductCorrection returns null for already canonical names', () {
      expect(ProduceSpellCorrector.suggestProductCorrection('Potatoes'), isNull);
      expect(ProduceSpellCorrector.suggestProductCorrection('Tomatoes'), isNull);
      expect(ProduceSpellCorrector.suggestProductCorrection('potato'), 'Potatoes');
      expect(ProduceSpellCorrector.suggestProductCorrection('potatos'), 'Potatoes');
    });

    test('canonicalUnit merges kg/kgs/kilogram and bag/bags/sack', () {
      expect(ProduceSpellCorrector.canonicalUnit('kg'), 'kgs');
      expect(ProduceSpellCorrector.canonicalUnit('KG'), 'kgs');
      expect(ProduceSpellCorrector.canonicalUnit('kilograms'), 'kgs');
      expect(ProduceSpellCorrector.canonicalUnit('bag'), 'bags');
      expect(ProduceSpellCorrector.canonicalUnit('sack'), 'bags');
      expect(ProduceSpellCorrector.canonicalUnit('pc'), 'pcs');
      expect(ProduceSpellCorrector.canonicalUnit('bunch'), 'bunches');
    });

    test('autoCorrectNoteText fixes typos in notes without mangling names', () {
      expect(
        ProduceSpellCorrector.autoCorrectNoteText(
          'Brian recieved 30 kgs of potatos and 10 crats of tomatos from wakulma, balnce tomorow.',
        ),
        'Brian received 30 kgs of potatoes and 10 crates of tomatoes from Wakulima, balance tomorrow.',
      );
      expect(
        ProduceSpellCorrector.autoCorrectNoteText(
          'Delivry at loding dock had a shortge of cabage.',
        ),
        'Delivery at loading dock had a shortage of cabbage.',
      );
    });
  });
}
