import 'app_helpers.dart';

/// Shared product spelling auto-corrector, canonicalizer, unit normalizer,
/// and note spell-checker used across invoices, OCR intake, unified checklists,
/// and two-way notes.
///
/// Guarantees that variations such as `potato`, `Potato`, `potatoes`, `potatos`,
/// `shangi potato`, and `waru` all resolve to the single canonical product
/// (`potatoes` / display `Potatoes`), preventing split entries in the
/// unified procurement checklist and reports.
class ProduceSpellCorrector {
  ProduceSpellCorrector._();

  /// Canonical key -> clean display label.
  static const Map<String, String> canonicalDisplayNames = {
    'tomatoes': 'Tomatoes',
    'cherry tomatoes': 'Cherry Tomatoes',
    'potatoes': 'Potatoes',
    'sweet potatoes': 'Sweet Potatoes',
    'capsicum': 'Capsicum',
    'coriander': 'Coriander',
    'sukuma wiki': 'Sukuma Wiki',
    'red onions': 'Red Onions',
    'white onions': 'White Onions',
    'spring onions': 'Spring Onions',
    'onions': 'Onions',
    'spinach': 'Spinach',
    'cucumbers': 'Cucumbers',
    'mushrooms': 'Mushrooms',
    'garlic': 'Garlic',
    'ginger': 'Ginger',
    'mint': 'Mint',
    'zucchini': 'Zucchini',
    'carrots': 'Carrots',
    'cabbage': 'Cabbage',
    'avocado': 'Avocado',
    'mangoes': 'Mangoes',
    'bananas': 'Bananas',
    'oranges': 'Oranges',
    'lemons': 'Lemons',
    'limes': 'Limes',
    'watermelons': 'Watermelons',
    'pineapples': 'Pineapples',
    'eggplant': 'Eggplant',
    'chilies': 'Chilies',
    'managu': 'Managu',
    'terere': 'Terere',
    'kunde': 'Kunde',
    'broccoli': 'Broccoli',
    'cauliflower': 'Cauliflower',
    'lettuce': 'Lettuce',
    'beetroot': 'Beetroot',
    'pumpkin': 'Pumpkin',
    'butternut': 'Butternut',
    'leeks': 'Leeks',
    'celery': 'Celery',
    'parsley': 'Parsley',
    'rosemary': 'Rosemary',
    'thyme': 'Thyme',
    'basil': 'Basil',
    'french beans': 'French Beans',
    'green beans': 'Green Beans',
    'peas': 'Peas',
    'snow peas': 'Snow Peas',
    'passion fruit': 'Passion Fruit',
    'pawpaw': 'Pawpaw',
    'apples': 'Apples',
    'grapes': 'Grapes',
    'strawberries': 'Strawberries',
    'maize': 'Maize',
    'sweet corn': 'Sweet Corn',
  };

  /// Explicit common misspellings & Kenyan wholesale aliases -> canonical key.
  /// Complements `AppHelpers.produceAliases`.
  static const Map<String, String> extraAliases = {
    'potatos': 'potatoes',
    'patato': 'potatoes',
    'patatoes': 'potatoes',
    'pottato': 'potatoes',
    'pottatoes': 'potatoes',
    'potatoe': 'potatoes',
    'tomatos': 'tomatoes',
    'tamato': 'tomatoes',
    'tamatoes': 'tomatoes',
    'tomatoe': 'tomatoes',
    'tommatoes': 'tomatoes',
    'onoin': 'onions',
    'onoins': 'onions',
    'onionz': 'onions',
    'red onoin': 'red onions',
    'red onoins': 'red onions',
    'white onoin': 'white onions',
    'spring onoin': 'spring onions',
    'cabage': 'cabbage',
    'cabages': 'cabbage',
    'cabbge': 'cabbage',
    'carot': 'carrots',
    'carots': 'carrots',
    'carrott': 'carrots',
    'carrotts': 'carrots',
    'spinch': 'spinach',
    'spinatch': 'spinach',
    'dania': 'coriander',
    'corriander': 'coriander',
    'corriandar': 'coriander',
    'coriandar': 'coriander',
    'capscum': 'capsicum',
    'capsicm': 'capsicum',
    'capcisum': 'capsicum',
    'avacado': 'avocado',
    'avacados': 'avocado',
    'avocad': 'avocado',
    'banna': 'bananas',
    'bannas': 'bananas',
    'banan': 'bananas',
    'pineaple': 'pineapples',
    'pineaples': 'pineapples',
    'pinapple': 'pineapples',
    'cucmber': 'cucumbers',
    'cucmbers': 'cucumbers',
    'cucuber': 'cucumbers',
    'brocoli': 'broccoli',
    'broccolli': 'broccoli',
    'cauliflour': 'cauliflower',
    'coliflower': 'cauliflower',
    'zuccini': 'zucchini',
    'zuchini': 'zucchini',
    'zucini': 'zucchini',
    'eggplnt': 'eggplant',
    'mushrom': 'mushrooms',
    'mushroms': 'mushrooms',
    'mushroon': 'mushrooms',
    'garlc': 'garlic',
    'galic': 'garlic',
    'gingr': 'ginger',
    'giner': 'ginger',
    'watrmelon': 'watermelons',
    'watermelom': 'watermelons',
    'sukuma wiki': 'sukuma wiki',
    'sukumawiki': 'sukuma wiki',
    'skuma': 'sukuma wiki',
    'skuma wiki': 'sukuma wiki',
    'letuce': 'lettuce',
    'lettuse': 'lettuce',
    'beetroots': 'beetroot',
    'betroot': 'beetroot',
    'buternut': 'butternut',
    'pumpkn': 'pumpkin',
    'pumkin': 'pumpkin',
    'leek': 'leeks',
    'celry': 'celery',
    'parsly': 'parsley',
    'rosemry': 'rosemary',
    'french bean': 'french beans',
    'green bean': 'green beans',
    'snow pea': 'snow peas',
    'passion': 'passion fruit',
    'passion fruits': 'passion fruit',
    'papaya': 'pawpaw',
    'apple': 'apples',
    'grape': 'grapes',
    'strawberry': 'strawberries',
    'mangos': 'mangoes',
  };

  /// Safe word-level typo corrections for free-text notes (produce typos +
  /// common operational/dispatch typos). Never alters valid words or names.
  static const Map<String, String> noteWordCorrections = {
    'potatos': 'potatoes',
    'patato': 'potato',
    'patatoes': 'potatoes',
    'pottato': 'potato',
    'pottatoes': 'potatoes',
    'potatoe': 'potato',
    'tomatos': 'tomatoes',
    'tamato': 'tomato',
    'tamatoes': 'tomatoes',
    'tomatoe': 'tomato',
    'tommatoes': 'tomatoes',
    'onoin': 'onion',
    'onoins': 'onions',
    'cabage': 'cabbage',
    'cabages': 'cabbages',
    'cabbge': 'cabbage',
    'carot': 'carrot',
    'carots': 'carrots',
    'spinch': 'spinach',
    'spinatch': 'spinach',
    'dania': 'dhania',
    'corriander': 'coriander',
    'coriandar': 'coriander',
    'capscum': 'capsicum',
    'avacado': 'avocado',
    'avacados': 'avocados',
    'banna': 'banana',
    'bannas': 'bananas',
    'pineaple': 'pineapple',
    'pinapple': 'pineapple',
    'cucmber': 'cucumber',
    'brocoli': 'broccoli',
    'cauliflour': 'cauliflower',
    'zuccini': 'zucchini',
    'zuchini': 'zucchini',
    'mushrom': 'mushroom',
    'mushroms': 'mushrooms',
    'garlc': 'garlic',
    'gingr': 'ginger',
    'watrmelon': 'watermelon',
    'letuce': 'lettuce',
    'lettuse': 'lettuce',
    'buternut': 'butternut',
    'pumkin': 'pumpkin',
    'celry': 'celery',
    'parsly': 'parsley',
    // Operational & dispatch note typos
    'delivry': 'delivery',
    'delivary': 'delivery',
    'delivred': 'delivered',
    'loding': 'loading',
    'lodng': 'loading',
    'loadng': 'loading',
    'repackd': 'repacked',
    'repackng': 'repacking',
    'shortge': 'shortage',
    'shortag': 'shortage',
    'receved': 'received',
    'recieved': 'received',
    'supplir': 'supplier',
    'suplier': 'supplier',
    'resturant': 'restaurant',
    'restuarant': 'restaurant',
    'restarant': 'restaurant',
    'invoce': 'invoice',
    'invoic': 'invoice',
    'chcklist': 'checklist',
    'cheklist': 'checklist',
    'mornng': 'morning',
    'tomorow': 'tomorrow',
    'tommorow': 'tomorrow',
    'balnce': 'balance',
    'amnt': 'amount',
    'quantty': 'quantity',
    'qnty': 'qty',
    'avaiable': 'available',
    'availble': 'available',
    'paymnt': 'payment',
    'trasport': 'transport',
    'transprt': 'transport',
    'marikt': 'Marikiti',
    'wakulma': 'Wakulima',
    'remainng': 'remaining',
    'remianing': 'remaining',
    'arrvng': 'arriving',
    'ariving': 'arriving',
    'missng': 'missing',
    'damagd': 'damaged',
    'brokn': 'broken',
    'crats': 'crates',
    'peices': 'pieces',
    'bages': 'bags',
  };

  /// Normalizes units so `kg`, `KG`, `kilogram`, `kgs` all merge identically.
  static String canonicalUnit(String? unit) {
    final clean = (unit ?? 'kgs').trim().toLowerCase();
    if (clean.isEmpty) return 'kgs';
    const unitMap = <String, String>{
      'kg': 'kgs',
      'kgs': 'kgs',
      'kilo': 'kgs',
      'kilos': 'kgs',
      'kilogram': 'kgs',
      'kilograms': 'kgs',
      'bag': 'bags',
      'bags': 'bags',
      'sack': 'bags',
      'sacks': 'bags',
      'crate': 'crates',
      'crates': 'crates',
      'bunch': 'bunches',
      'bunches': 'bunches',
      'pc': 'pcs',
      'pcs': 'pcs',
      'piece': 'pcs',
      'pieces': 'pcs',
      'head': 'heads',
      'heads': 'heads',
      'pnt': 'pnts',
      'pnts': 'pnts',
      'punnet': 'pnts',
      'punnets': 'pnts',
      'tray': 'trays',
      'trays': 'trays',
      'box': 'boxes',
      'boxes': 'boxes',
      'litre': 'litres',
      'litres': 'litres',
      'liter': 'litres',
      'liters': 'litres',
      'l': 'litres',
      'ltr': 'litres',
      'bundle': 'bundles',
      'bundles': 'bundles',
      'dozen': 'dozen',
      'doz': 'dozen',
    };
    return unitMap[clean] ?? clean;
  }

  /// Resolves any produce name (singular/plural, Kenyan alias, or typo) to a
  /// single canonical key suitable for grouping, deduplication, and checklists.
  static String canonicalKey(
    String? raw, {
    Iterable<String> extraKnownNames = const [],
  }) {
    if (raw == null || raw.trim().isEmpty) return '';
    final clean = raw
        .toLowerCase()
        .replaceAll(RegExp(r'\(.*?\)'), '')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty) return '';

    // 1. Exact alias hit (preserves specifics like "sweet potatoes" vs "potatoes").
    final exactExtra = extraAliases[clean];
    if (exactExtra != null) return exactExtra;
    final exactBase = AppHelpers.produceAliases[clean];
    if (exactBase != null) return exactBase;
    if (canonicalDisplayNames.containsKey(clean)) return clean;

    // 2. Deterministic stemming + alias check via AppHelpers.canonicalProduce.
    final stemmed = AppHelpers.canonicalProduce(clean);
    if (extraAliases.containsKey(stemmed)) return extraAliases[stemmed]!;
    if (canonicalDisplayNames.containsKey(stemmed)) return stemmed;

    // 3. Fuzzy Levenshtein match against known canonical keys and aliases.
    final fuzzyHit = _findFuzzyCanonicalKey(
      clean,
      extraKnownNames: extraKnownNames,
    );
    if (fuzzyHit != null) return fuzzyHit;

    return stemmed.isNotEmpty ? stemmed : clean;
  }

  /// Returns the clean, consistently spelled & capitalized display name for a
  /// product. Leaves unknown custom products intact with tidy whitespace.
  static String autoCorrectProductName(
    String raw, {
    Iterable<String> extraKnownNames = const [],
  }) {
    final trimmed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (trimmed.isEmpty) return '';

    // Keep parenthetical notes like "(Grade A)" when preserving custom labels,
    // but unify spelling for known produce matches.
    final key = canonicalKey(trimmed, extraKnownNames: extraKnownNames);
    final knownDisplay = canonicalDisplayNames[key];
    if (knownDisplay != null) {
      return knownDisplay;
    }

    // If an extra user catalog name matched via fuzzy/stemming, return it.
    for (final candidate in extraKnownNames) {
      final cClean = candidate.trim();
      if (cClean.isEmpty) continue;
      final cKey = AppHelpers.canonicalProduce(cClean);
      if (cKey.isNotEmpty && cKey == key) {
        return cClean;
      }
    }

    return _toTitleCase(trimmed);
  }

  /// Returns a suggested spelling correction if [raw] differs from its
  /// canonical form (case-insensitively), or `null` when already canonical.
  static String? suggestProductCorrection(
    String raw, {
    Iterable<String> extraKnownNames = const [],
  }) {
    final trimmed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (trimmed.length < 3) return null;
    final corrected = autoCorrectProductName(
      trimmed,
      extraKnownNames: extraKnownNames,
    );
    if (corrected.isEmpty) return null;
    if (corrected.toLowerCase() == trimmed.toLowerCase()) return null;
    return corrected;
  }

  /// Auto-corrects known produce & operational typos inside free-text notes
  /// while preserving punctuation, numbers, casing style, and proper names.
  static String autoCorrectNoteText(String text) {
    if (text.trim().isEmpty) return text;
    return text.replaceAllMapped(RegExp(r'\b[A-Za-z]{4,}\b'), (match) {
      final word = match.group(0)!;
      final lower = word.toLowerCase();
      final fix = noteWordCorrections[lower];
      if (fix == null) return word;
      if (word == word.toUpperCase() && word.length > 1) {
        return fix.toUpperCase();
      }
      if (word[0] == word[0].toUpperCase() && fix[0] == fix[0].toLowerCase()) {
        return '${fix[0].toUpperCase()}${fix.substring(1)}';
      }
      return fix;
    });
  }

  static String? _findFuzzyCanonicalKey(
    String cleanInput, {
    Iterable<String> extraKnownNames = const [],
  }) {
    if (cleanInput.length < 4) return null;
    final maxAllowed = cleanInput.length <= 6 ? 1 : 2;
    String? bestKey;
    var bestDist = maxAllowed + 1;

    void consider(String candidatePhrase, String mappedKey) {
      if ((candidatePhrase.length - cleanInput.length).abs() > maxAllowed) {
        return;
      }
      final dist = _levenshtein(cleanInput, candidatePhrase);
      if (dist <= maxAllowed && dist < bestDist) {
        bestDist = dist;
        bestKey = mappedKey;
      }
    }

    for (final key in canonicalDisplayNames.keys) {
      consider(key, key);
    }
    for (final entry in extraAliases.entries) {
      consider(entry.key, entry.value);
    }
    for (final entry in AppHelpers.produceAliases.entries) {
      consider(entry.key, entry.value);
    }
    for (final rawExtra in extraKnownNames) {
      final cleanExtra = rawExtra
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (cleanExtra.isNotEmpty) {
        consider(cleanExtra, AppHelpers.canonicalProduce(cleanExtra));
      }
    }

    return bestKey;
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    final prev = List<int>.generate(b.length + 1, (i) => i);
    final curr = List<int>.filled(b.length + 1, 0);

    for (var i = 0; i < a.length; i++) {
      curr[0] = i + 1;
      for (var j = 0; j < b.length; j++) {
        final cost = a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1;
        final del = prev[j + 1] + 1;
        final ins = curr[j] + 1;
        final sub = prev[j] + cost;
        curr[j + 1] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
      }
      for (var j = 0; j <= b.length; j++) {
        prev[j] = curr[j];
      }
    }
    return prev[b.length];
  }

  static String _toTitleCase(String input) {
    return input
        .split(' ')
        .map((w) {
          if (w.isEmpty) return w;
          if (w.length > 1 && w == w.toUpperCase()) return w;
          return '${w[0].toUpperCase()}${w.substring(1)}';
        })
        .join(' ');
  }
}
