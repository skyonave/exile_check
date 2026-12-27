typedef Slot = (int, int, String?);

// The three columns share identical artwork. Their positions encode the tier.
// A null ID leaves the slot open to icon matching, including both free rows.
const currencyTiers = [
  ['transmute', 'greater-orb-of-transmutation', 'perfect-orb-of-transmutation'],
  ['aug', 'greater-orb-of-augmentation', 'perfect-orb-of-augmentation'],
  ['regal', 'greater-regal-orb', 'perfect-regal-orb'],
  ['exalted', 'greater-exalted-orb', 'perfect-exalted-orb'],
  ['chaos', 'greater-chaos-orb', 'perfect-chaos-orb'],
];

final slots = <Slot>[
  for (var y = 0; y < 5; y++)
    for (var x = 0; x < 3; x++)
      (66 + x * 65, 192 + y * 72, currencyTiers[y][x]),
  (283, 192, 'alch'),
  (355, 192, 'vaal'),
  (427, 192, 'annul'),
  (283, 264, 'chance'),
  (355, 264, 'fracturing-orb'),
  (427, 264, 'divine'),
  (513, 192, 'lesser-jewellers-orb'),
  (578, 192, 'greater-jewellers-orb'),
  (643, 192, 'perfect-jewellers-orb'),
  (643, 264, 'artificers'),
  (319, 336, 'mirror'),
  (391, 336, null),
  (499, 358, 'etcher'),
  (571, 358, 'scrap'),
  (643, 358, 'whetstone'),
  (571, 430, 'bauble'),
  (643, 430, 'gcp'),
  (643, 524, null),
  (246, 618, 'transmutation-shard'),
  (318, 618, 'regal-shard'),
  (391, 618, 'chance-shard'),
  (463, 618, 'artificers-shard'),
  for (final y in [697, 762])
    for (var i = 0; i < 7; i++) (160 + i * 65, y, null),
];

enum StashTab {
  currency('Валюта', 'Currency'),
  regular('Обычная 12×12', 'Regular 12×12', 12),
  quad('Quad 24×24', 'Quad 24×24', 24),
  vendor('Купить / продать', 'Buy / Sell', 12),
  favours('Дары ритуала', 'Ritual Favours', 12),
  breach('Разлом', 'Breach'),
  abyss('Бездна', 'Abyss'),
  expedition('Экспедиция', 'Expedition'),
  delirium('Делириум', 'Delirium'),
  essences('Сущности', 'Essences'),
  runes('Руны · I', 'Runes · I'),
  runes2('Руны · II', 'Runes · II'),
  cores('Руны · III', 'Runes · III'),
  idols('Руны · IV', 'Runes · IV'),
  runes5('Руны · V', 'Runes · V'),
  ritual('Ритуал', 'Ritual'),
  fragments('Фрагменты', 'Fragments');

  const StashTab(this.ru, this.en, [this.cells = 0]);
  final String ru, en;
  final int cells;
  bool get grid => cells != 0;
  int get size => this == essences ? 50 : 56;
  List<Slot> get sockets => _layouts[this] ?? const [];
  (int, int) dimensions(int index) {
    final (x, y, _) = sockets[index];
    if ((this == breach && y == 374) ||
        (this == expedition && y == 349) ||
        (this == fragments && (y == 344 || y == 473))) {
      return (112, 112);
    }
    if ((this == ritual && x == 356 && y == 192) ||
        (this == fragments && x == 190)) {
      return (112, 56);
    }
    return (size, size);
  }

  // Some placeholders share their art or have no exact catalogue match.
  // Keep the choice local to that group instead of suggesting unrelated gear.
  List<String>? alternatives(int slot) => switch ((this, slot)) {
    (idols, 8 || 9 || 10) => const ['stag-idol', 'fox-idol', 'rabbit-idol'],
    (runes2, 17 || 30) => const [
      'ancient-rune-of-extraction',
      'ancient-rune-of-splinters',
    ],
    (ritual, 13 || 14) => const [
      'omen-of-chaotic-rarity',
      'omen-of-chaotic-quantity',
    ],
    _ => null,
  };

  bool get offers => this == vendor || this == favours;
  int get rows => switch (this) {
    vendor => 11,
    favours => 10,
    _ => cells,
  };
  int get capacity => grid ? cells * rows : sockets.length;
}

// Reference centres at 1152 px viewport height. Folder offsets apply to
// the whole layout. Leave gaps for controls and equipment crafting slots.

Iterable<Slot> _row(int x, int y, List<String?> ids, {int step = 72}) =>
    ids.indexed.map((entry) => (x + step * entry.$1, y, entry.$2));

Iterable<Slot> _essences(int x, int y, String name) => _row(x, y, [
  for (final tier in ['lesser-', '', 'greater-', 'perfect-'])
    '${tier}essence-of-$name',
], step: 58);

Iterable<Slot> _runes(int x, int y, String name) => _row(x, y, [
  'lesser-$name-rune',
  '$name-rune',
  'greater-$name-rune',
], step: 65);

final _layouts = <StashTab, List<Slot>>{
  StashTab.currency: slots,
  StashTab.breach: [
    ..._row(320, 273, ['breach-splinter', 'breachstone']),
    ..._row(176, 494, [
      'flesh-catalyst',
      'neural-catalyst',
      'adaptive-catalyst',
      'uul-netols-catalyst',
      'xophs-catalyst',
      'tuls-catalyst',
    ]),
    ..._row(140, 566, [
      'eshs-catalyst',
      'chayulas-catalyst',
      'carapace-catalyst',
      'reaver-catalyst',
      'sibilant-catalyst',
      'skittering-catalyst',
      'necrotic-catalyst',
    ]),
    ..._row(176, 660, [
      'refined-flesh-catalyst',
      'refined-neural-catalyst',
      'refined-adaptive-catalyst',
      'refined-uul-netols-catalyst',
      'refined-xophs-catalyst',
      'refined-tuls-catalyst',
    ]),
    ..._row(140, 732, [
      'refined-eshs-catalyst',
      'refined-chayulas-catalyst',
      'refined-carapace-catalyst',
      'refined-reaver-catalyst',
      'refined-sibilant-catalyst',
      'refined-skittering-catalyst',
      'refined-necrotic-catalyst',
    ]),
    (355, 374, 'breachlord-sac'),
  ],
  StashTab.abyss: [
    (355, 225, 'kulemaks-invitation'),
    (356, 331, 'preserved-cranium'),
    ..._row(285, 402, [
      'gnawed-jawbone',
      'preserved-jawbone',
      'ancient-jawbone',
    ], step: 71),
    ..._row(249, 473, ['gnawed-collarbone', 'preserved-collarbone'], step: 71),
    ..._row(392, 473, ['ancient-collarbone', 'altered-collarbone'], step: 71),
    ..._row(285, 544, ['gnawed-rib', 'preserved-rib', 'ancient-rib'], step: 71),
    (356, 615, 'preserved-vertebrae'),
    ..._row(107, 719, [
      'omen-of-abyssal-echoes',
      'omen-of-the-sovereign',
      'omen-of-the-liege',
      'omen-of-the-blackblooded',
    ], step: 71),
    ..._row(392, 719, [
      'omen-of-putrefaction',
      'omen-of-light',
      'omen-of-sinistral-necromancy',
      'omen-of-dextral-necromancy',
    ], step: 71),
  ],
  StashTab.expedition: [
    ..._row(212, 219, [
      'expedition-logbook',
      'medveds-saga',
      'voranas-saga',
      'uhtreds-saga',
      'olroths-saga',
    ]),
    ..._row(248, 457, ['verisium', 'exceptional-verisium']),
    (464, 457, 'liquid-verisium'),
    ..._row(248, 529, [
      'medveds-crest-of-the-circle',
      'voranas-crest-of-the-scythe',
      'uhtreds-crest-of-the-chalice',
      'olroths-crest-of-the-sun',
    ]),
    ..._row(140, 608, [
      'runic-alloy',
      'adaptive-alloy',
      'protective-alloy',
      'expansive-alloy',
      'swift-alloy',
      'cyclonic-alloy',
      'prismatic-alloy',
    ]),
    ..._row(176, 680, [
      'mystic-alloy',
      'sovereign-alloy',
      'celestial-alloy',
      'transcendent-alloy',
      'the-runebinders-alloy',
      'the-runefathers-alloy',
    ]),
    ..._row(248, 759, [
      'blazing-flux',
      'chilling-flux',
      'crackling-flux',
      'void-flux',
    ]),
    (292, 349, 'shattered-triskelion'),
    (420, 349, 'the-triskelion-reforged'),
  ],
  StashTab.delirium: [
    (314, 225, 'simulacrum-splinter'),
    (400, 225, 'simulacrum'),
    (356, 297, 'ravens-reflection'),
    ..._row(118, 376, [
      'diluted-liquid-ire',
      'diluted-liquid-guilt',
      'diluted-liquid-greed',
    ]),
    ..._row(450, 376, [
      'liquid-disgust',
      'liquid-despair',
      'concentrated-liquid-fear',
    ]),
    ..._row(154, 448, ['liquid-paranoia', 'liquid-envy']),
    ..._row(486, 448, [
      'concentrated-liquid-suffering',
      'concentrated-liquid-isolation',
    ]),
    ..._row(118, 537, [
      'ancient-diluted-liquid-ire',
      'ancient-diluted-liquid-guilt',
      'ancient-diluted-liquid-greed',
    ]),
    ..._row(450, 537, [
      'ancient-liquid-disgust',
      'ancient-liquid-despair',
      'ancient-concentrated-liquid-fear',
    ]),
    ..._row(154, 609, ['ancient-liquid-paranoia', 'ancient-liquid-envy']),
    ..._row(486, 609, [
      'ancient-concentrated-liquid-suffering',
      'ancient-concentrated-liquid-isolation',
    ]),
    (356, 414, null),
    (356, 486, null),
    (356, 558, null),
    ..._row(132, 703, ['potent-liquid-melancholy', 'potent-liquid-ferocity']),
    (280, 703, 'potent-liquid-contempt'),
    ..._row(428, 703, [
      'ancient-potent-liquid-melancholy',
      'ancient-potent-liquid-ferocity',
    ]),
    (576, 703, 'ancient-potent-liquid-contempt'),
  ],
  StashTab.essences: [
    ..._essences(75, 182, 'the-body'),
    ..._essences(460, 182, 'command'),
    ..._essences(75, 247, 'the-mind'),
    ..._essences(460, 247, 'abrasion'),
    ..._essences(75, 311, 'enhancement'),
    ..._essences(460, 311, 'sorcery'),
    ..._essences(75, 376, 'flames'),
    ..._essences(460, 376, 'haste'),
    ..._essences(75, 441, 'insulation'),
    ..._essences(460, 441, 'alacrity'),
    ..._row(326, 441, [null, null], step: 59),
    ..._essences(75, 506, 'ice'),
    ..._essences(460, 506, 'seeking'),
    ..._row(326, 506, [null, null], step: 59),
    ..._essences(75, 570, 'thawing'),
    ..._essences(460, 570, 'battle'),
    ..._row(326, 570, ['essence-of-hysteria', 'essence-of-horror'], step: 59),
    ..._essences(75, 635, 'electricity'),
    ..._essences(460, 635, 'the-infinite'),
    ..._row(326, 635, ['essence-of-delirium', 'essence-of-insanity'], step: 59),
    ..._essences(75, 700, 'grounding'),
    ..._essences(460, 700, 'opulence'),
    ..._row(326, 700, [
      'essence-of-the-abyss',
      'essence-of-the-breach',
    ], step: 59),
    ..._essences(75, 764, 'ruin'),
    ..._row(326, 764, [
      'essence-of-the-sanguar',
      'bloodbound-essence',
    ], step: 59),
  ],
  StashTab.runes: [
    ..._runes(68, 243, 'desert'),
    ..._runes(291, 243, 'glacial'),
    ..._runes(514, 243, 'storm'),
    ..._runes(68, 315, 'iron'),
    ..._runes(291, 315, 'body'),
    ..._runes(514, 315, 'mind'),
    ..._runes(68, 387, 'rebirth'),
    ..._runes(291, 387, 'inspiration'),
    ..._runes(514, 387, 'stone'),
    ..._runes(68, 459, 'robust'),
    ..._runes(291, 459, 'adept'),
    ..._runes(514, 459, 'resolve'),
    ..._runes(179, 531, 'ward'),
    ..._runes(402, 531, 'charging'),
    ..._row(68, 618, [
      'greater-rune-of-leadership',
      'greater-rune-of-tithing',
      'greater-rune-of-alacrity',
      'greater-rune-of-nobility',
    ]),
    ..._row(500, 618, [
      'farruls-rune-of-the-hunt',
      'thane-myrks-rune-of-summer',
      'lady-hestras-rune-of-winter',
    ]),
    ..._row(68, 690, [
      'thane-lelds-rune-of-spring',
      'fenumus-rune-of-agony',
      'thane-girts-rune-of-wildness',
      'hedgewitch-assandras-rune-of-wisdom',
      'saqawals-rune-of-the-sky',
      'the-greatwolfs-rune-of-willpower',
      'craiceanns-rune-of-recovery',
      'craiceanns-rune-of-warding',
      'countess-seskes-rune-of-archery',
    ]),
    ..._row(68, 762, [
      'saqawals-rune-of-erosion',
      'saqawals-rune-of-memory',
      'the-greatwolfs-rune-of-claws',
      'courtesan-mannans-rune-of-cruelty',
      'thane-grannells-rune-of-mastery',
      'fenumus-rune-of-spinning',
      'fenumus-rune-of-draining',
      'farruls-rune-of-grace',
      'farruls-rune-of-the-chase',
    ]),
  ],
  StashTab.runes2: [
    ..._row(68, 243, [
      'warding-rune-of-reinforcement',
      'warding-rune-of-protection',
      'warding-rune-of-disintegration',
      'warding-rune-of-symbiosis',
      'warding-rune-of-stability',
      'warding-rune-of-glancing',
      'warding-rune-of-armature',
      'warding-rune-of-obsession',
      'warding-rune-of-equinox',
    ]),
    ..._row(68, 315, [
      'warding-rune-of-desperation',
      'warding-rune-of-courage',
      'warding-rune-of-nourishment',
      'warding-rune-of-heart',
      'warding-rune-of-annihilation',
      'warding-rune-of-salvaging',
    ]),
    ..._row(536, 315, [
      'warding-rune-of-bodyguards',
      'warding-rune-of-hollowing',
    ]),
    ..._row(68, 394, [
      null,
      'ancient-rune-of-blades',
      'ancient-rune-of-the-titan',
      'ancient-rune-of-shattering',
      'ancient-rune-of-prowess',
      'ancient-rune-of-control',
      'ancient-rune-of-discovery',
      'ancient-rune-of-decay',
      'ancient-rune-of-witchcraft',
    ]),
    ..._row(68, 466, [
      'ancient-rune-of-the-horde',
      'ancient-rune-of-animosity',
      'ancient-rune-of-detonation',
      'ancient-rune-of-retaliation',
      null,
      'ancient-rune-of-dueling',
      'ancient-rune-of-mechanism',
    ]),
    ..._row(68, 538, [
      'rune-of-vitality',
      'rune-of-the-hunt',
      'rune-of-acrobatics',
      'rune-of-culmination',
      'rune-of-renown',
      'rune-of-accumulation',
      'rune-of-foundations',
      'rune-of-the-prism',
      'rune-of-the-blossom',
    ]),
    ..._row(68, 610, [
      'rune-of-consistency',
      'rune-of-reach',
      'rune-of-vital-flame',
      'rune-of-confrontation',
    ]),
    ..._row(140, 690, [
      'passion-of-aldur',
      'breath-of-aldur',
      'ire-of-aldur',
      'betrayal-of-aldur',
      'serles-triumph',
      'cadigans-epiphany',
      'astrids-creativity',
    ]),
    ..._row(68, 762, [
      'uhtreds-sidereus',
      'kolrs-hunt',
      'voranas-carnage',
      'thruds-might',
      'medveds-tending',
      'katlas-gloom',
      'masterwork-rune',
    ]),
    (644, 762, 'aldurs-legacy'),
  ],
  StashTab.cores: [
    ..._row(104, 254, [
      'soul-core-of-topotante',
      'soul-core-of-tacati',
      'soul-core-of-opiloti',
      'soul-core-of-jiquani',
      'soul-core-of-zalatl',
      'soul-core-of-citaqualotl',
      'soul-core-of-puhuarte',
      'soul-core-of-tzamoto',
    ]),
    ..._row(104, 326, [
      'soul-core-of-xopec',
      'soul-core-of-quipolatl',
      'soul-core-of-ticaba',
      'soul-core-of-atmohua',
      'soul-core-of-cholotl',
      'soul-core-of-zantipi',
      'soul-core-of-azcapa',
      null,
    ]),
    ..._row(104, 419, [
      'atmohuas-soul-core-of-retreat',
      'hayoxis-soul-core-of-heatproofing',
      'zalatls-soul-core-of-insulation',
      'topotantes-soul-core-of-dampening',
      'cholotls-soul-core-of-war',
      'quipolatls-soul-core-of-flow',
      'tzamotos-soul-core-of-ferocity',
      'uromotis-soul-core-of-attenuation',
    ]),
    ..._row(140, 491, [
      'opilotis-soul-core-of-assault',
      'guatelitzis-soul-core-of-endurance',
      'xopecs-soul-core-of-power',
      'estazuntis-soul-core-of-convalescence',
      'tacatis-soul-core-of-affliction',
      'xipocados-soul-core-of-dominion',
      'citaqualotls-soul-core-of-foulness',
    ]),
    ..._row(140, 585, [
      'jiquanis-soul-core-of-automation',
      'jiquanis-soul-core-of-malediction',
      'jiquanis-soul-core-of-targeting',
      'jiquanis-soul-core-of-rallying',
      'jiquanis-soul-core-of-radiance',
      'jiquanis-soul-core-of-severing',
      'jiquanis-soul-core-of-rippling',
    ]),
    ..._row(176, 657, [
      'jiquanis-soul-core-of-quaking',
      'jiquanis-soul-core-of-munitions',
      'jiquanis-soul-core-of-snares',
      'jiquanis-soul-core-of-abundance',
      'jiquanis-soul-core-of-squalls',
      'jiquanis-soul-core-of-thundering',
    ]),
    ..._row(248, 750, [
      'atziris-soul-core-of-devotion',
      'atziris-soul-core-of-vitality',
      'atziris-soul-core-of-alacrity',
      'atziris-soul-core-of-inoculation',
    ]),
  ],
  StashTab.idols: [
    ..._row(104, 269, [
      'snake-idol',
      'primate-idol',
      'owl-idol',
      'cat-idol',
      'wolf-idol',
      'boar-idol',
      'bear-idol',
      'ox-idol',
    ]),
    ..._row(140, 355, [
      null,
      null,
      null,
      'panther-idol',
      'stoat-idol',
      'hawk-idol',
      'bat-idol',
    ]),
    ..._row(140, 478, [
      'idol-of-sirrius',
      'idol-of-thruldana',
      'idol-of-grold',
      'idol-of-eeshta',
      'idol-of-egrin',
      'idol-of-maxarius',
      'idol-of-ralakesh',
    ]),
    ..._row(140, 600, [
      'idol-of-greust',
      'idol-of-yeena',
      'idol-of-eramir',
      'idol-of-oak',
      'idol-of-alira',
      'idol-of-kraityn',
      'idol-of-silk',
    ]),
    ..._row(284, 723, [
      'idol-of-the-sycophant',
      'idol-of-the-martyr',
      'idol-of-the-pharisee',
    ]),
  ],
  StashTab.runes5: [
    ..._row(248, 258, [
      'amanamus-gaze',
      'tecrods-gaze',
      'kurgals-gaze',
      'ulamans-gaze',
    ]),
    ..._row(248, 380, [
      'guatelitzis-thesis',
      'citaqualotls-thesis',
      'jiquanis-thesis',
      'quipolatls-thesis',
    ]),
    ..._row(248, 625, [
      'emergent-vigour',
      'emergent-possibility',
      'emergent-protection',
      'emergent-instinct',
    ]),
    ..._row(248, 748, [
      'carved-cunning',
      'carved-majesty',
      'carved-mischief',
      'carved-tenacity',
    ]),
    (356, 503, 'raven-touched-shard'),
  ],
  StashTab.ritual: [
    (248, 192, 'an-audience-with-the-king'),
    (464, 192, null),
    (248, 300, 'omen-of-homogenising-coronation'),
    ..._row(403, 300, ['omen-of-gambling', 'omen-of-bartering'], step: 65),
    ..._row(147, 394, [
      'omen-of-sinistral-exaltation',
      'omen-of-dextral-exaltation',
      'omen-of-greater-exaltation',
    ], step: 65),
    ..._row(370, 394, [
      'omen-of-sinistral-erasure',
      'omen-of-dextral-erasure',
      'omen-of-whittling',
    ], step: 65),
    ..._row(179, 459, [
      'omen-of-homogenising-exaltation',
      'omen-of-catalysing-exaltation',
    ], step: 65),
    ..._row(370, 459, [
      null,
      null,
      'omen-of-chaotic-monsters',
      'omen-of-chaotic-effectiveness',
    ], step: 65),
    ..._row(165, 552, [
      'omen-of-sinistral-annulment',
      'omen-of-dextral-annulment',
    ], step: 65),
    ..._row(323, 552, ['omen-of-chance', 'omen-of-the-ancients'], step: 65),
    ..._row(482, 552, [
      'omen-of-the-blessed',
      'omen-of-sanctification',
    ], step: 65),
    ..._row(165, 646, [
      'omen-of-dextral-crystallisation',
      'omen-of-sinistral-crystallisation',
    ], step: 65),
    ..._row(147, 754, [
      'omen-of-resurgence',
      'omen-of-amelioration',
      'omen-of-refreshment',
    ], step: 65),
    ..._row(370, 754, [
      'omen-of-the-hunt',
      'omen-of-answered-prayers',
      'omen-of-secret-compartments',
      'omen-of-reinforcements',
    ], step: 65),
    (356, 192, null),
  ],
  StashTab.fragments: [
    ..._row(291, 279, [
      'ancient-crisis-fragment',
      'weathered-crisis-fragment',
      'faded-crisis-fragment',
    ], step: 65),
    ..._row(119, 373, ['breach-splinter', 'breachstone']),
    (356, 373, 'origin-spark'),
    (90, 610, 'an-audience-with-the-king'),
    (290, 610, 'call-of-the-shadows'),
    ..._row(384, 610, [
      'simulacrum-splinter',
      'simulacrum',
      'ravens-reflection',
    ]),
    (622, 610, 'kulemaks-invitation'),
    ..._row(291, 718, [
      'deadly-fate',
      'cowardly-fate',
      'victorious-fate',
    ], step: 65),
    (556, 344, 'shattered-triskelion'),
    (155, 473, 'breachlord-sac'),
    (356, 473, 'origin-cradle'),
    (556, 473, 'the-triskelion-reforged'),
    (190, 610, 'head-of-the-king'),
  ],
};
