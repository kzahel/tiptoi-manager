(() => {
  "use strict";

  const STORAGE_KEY = "penLibraryM2FeedbackV1";

  /* ========================================================================
     1. Localization Preview Strings (EN / DE / FR / IT)
     ======================================================================== */
  const I18N = {
    en: {
      tabPen: "Pen",
      tabLibrary: "Library",
      tabMore: "More",
      myPen: "My Pen",
      library: "Library",
      more: "More",
      connected: "Connected via USB",
      disconnected: "Disconnected · Saved snapshot",
      rename: "Rename",
      freeSpace: "free",
      titlesFit: (n) => `~${n} more titles fit`,
      installedTitles: "On this pen",
      putOnPen: "Put on pen",
      queueForPen: "Queue for next connect",
      queuedForPen: "Queued for pen",
      installedBadge: "On pen",
      queuedBadge: "Queued",
      backupBadge: "Backup",
      removeFromPen: "Remove from pen…",
      restoreToPen: "Restore to pen",
      installAll: (n) => `Install ${n} waiting ${n === 1 ? "title" : "titles"}`,
      searchCatalog: "Search books, games, age…",
      searchInstalled: "Filter installed titles…",
      connectPlugTitle: "Connect your tiptoi pen",
      connectAllowTitle: "Allow access to the pen folder",
      connectReadyTitle: "Orange Pen is ready!",
      allowOneLiner: "On Android’s next screen, don’t open any folders — just tap Allow at the bottom.",
      openFolderPicker: "Open Android picker",
      tapCardTitle: "Child tapped a missing title!",
      tapCardSub: "Detected from system/download.log (ID 209)",
      autoTapCheck: "Always download & install tapped titles for this pen",
      fileDetails: "File details",
      phoneCopies: "Phone copy",
      cancel: "Cancel",
      allPens: "All pens",
    },
    de: {
      tabPen: "Stift",
      tabLibrary: "Bibliothek",
      tabMore: "Mehr",
      myPen: "Mein Stift",
      library: "Bibliothek",
      more: "Mehr",
      connected: "Per USB verbunden",
      disconnected: "Getrennt · Letzter Stand",
      rename: "Umbenennen",
      freeSpace: "frei",
      titlesFit: (n) => `Platz für ca. ${n} Titel`,
      installedTitles: "Auf diesem Stift",
      putOnPen: "Auf den Stift laden",
      queueForPen: "Für nächsten Anschluss merken",
      queuedForPen: "Vorgemerkt",
      installedBadge: "Auf Stift",
      queuedBadge: "Vorgemerkt",
      backupBadge: "Backup",
      removeFromPen: "Vom Stift entfernen…",
      restoreToPen: "Wiederherstellen",
      installAll: (n) => `${n} wartende ${n === 1 ? "Titel" : "Titel"} laden`,
      searchCatalog: "Bücher, Spiele, Alter suchen…",
      searchInstalled: "Installierte Titel filtern…",
      connectPlugTitle: "tiptoi Stift anschließen",
      connectAllowTitle: "Zugriff auf Stift-Ordner erlauben",
      connectReadyTitle: "Oranger Stift ist bereit!",
      allowOneLiner: "Auf dem nächsten Bildschirm nichts öffnen – einfach unten auf „Zulassen“ tippen.",
      openFolderPicker: "Android-Auswahl öffnen",
      tapCardTitle: "Kind hat fehlenden Titel angetippt!",
      tapCardSub: "Erkannt aus system/download.log (ID 209)",
      autoTapCheck: "Angetippte Titel für diesen Stift immer direkt laden",
      fileDetails: "Dateidetails",
      phoneCopies: "Handy-Kopie",
      cancel: "Abbrechen",
      allPens: "Alle Stifte",
    },
    fr: {
      tabPen: "Lecteur",
      tabLibrary: "Catalogue",
      tabMore: "Plus",
      myPen: "Mon lecteur",
      library: "Catalogue",
      more: "Plus",
      connected: "Connecté en USB",
      disconnected: "Déconnecté · Dernier aperçu",
      rename: "Renommer",
      freeSpace: "libres",
      titlesFit: (n) => `~${n} titres encore possibles`,
      installedTitles: "Sur ce lecteur",
      putOnPen: "Mettre sur le lecteur",
      queueForPen: "Préparer pour la connexion",
      queuedForPen: "En attente",
      installedBadge: "Installé",
      queuedBadge: "En attente",
      backupBadge: "Sauvegarde",
      removeFromPen: "Retirer du lecteur…",
      restoreToPen: "Restaurer hors ligne",
      installAll: (n) => `Installer ${n} ${n === 1 ? "titre" : "titres"} en attente`,
      searchCatalog: "Rechercher livres, jeux, âge…",
      searchInstalled: "Filtrer les titres installés…",
      connectPlugTitle: "Branchez votre lecteur tiptoi",
      connectAllowTitle: "Autoriser l’accès au dossier",
      connectReadyTitle: "Lecteur Orange prêt !",
      allowOneLiner: "Sur l’écran suivant, n’ouvrez aucun dossier : touchez simplement Autoriser en bas.",
      openFolderPicker: "Ouvrir le sélecteur Android",
      tapCardTitle: "Votre enfant a touché un nouveau titre !",
      tapCardSub: "Détecté dans system/download.log (ID 209)",
      autoTapCheck: "Toujours installer les titres touchés sur ce lecteur",
      fileDetails: "Détails du fichier",
      phoneCopies: "Copie locale",
      cancel: "Annuler",
      allPens: "Tous les lecteurs",
    },
    it: {
      tabPen: "Penna",
      tabLibrary: "Libreria",
      tabMore: "Altro",
      myPen: "La mia penna",
      library: "Libreria",
      more: "Altro",
      connected: "Collegata via USB",
      disconnected: "Scollegata · Ultimo stato",
      rename: "Rinomina",
      freeSpace: "liberi",
      titlesFit: (n) => `Spazio per ~${n} titoli`,
      installedTitles: "Su questa penna",
      putOnPen: "Metti sulla penna",
      queueForPen: "Prepara per il collegamento",
      queuedForPen: "In coda",
      installedBadge: "Installato",
      queuedBadge: "In coda",
      backupBadge: "Backup",
      removeFromPen: "Rimuovi dalla penna…",
      restoreToPen: "Ripristina offline",
      installAll: (n) => `Installa ${n} ${n === 1 ? "titolo" : "titoli"} in attesa`,
      searchCatalog: "Cerca libri, giochi, età…",
      searchInstalled: "Filtra titoli installati…",
      connectPlugTitle: "Collega la tua penna tiptoi",
      connectAllowTitle: "Consenti l’accesso alla cartella",
      connectReadyTitle: "Penna Arancione pronta!",
      allowOneLiner: "Nella schermata successiva non aprire cartelle: tocca solo Consenti in basso.",
      openFolderPicker: "Apri selettore Android",
      tapCardTitle: "Il bambino ha toccato un nuovo titolo!",
      tapCardSub: "Rilevato da system/download.log (ID 209)",
      autoTapCheck: "Scarica e installa sempre i titoli toccati per questa penna",
      fileDetails: "Dettagli file",
      phoneCopies: "Copia telefono",
      cancel: "Annulla",
      allPens: "Tutte le penne",
    },
  };

  /* ========================================================================
     2. Original Vector Cover Art & Farm USB Pen Avatar (Zero Copyrighted Art)
     ======================================================================== */
  function penAvatarSvg(color = "#E87A35", bg = "#174E3F") {
    return `
      <svg viewBox="0 0 64 64" width="44" height="44" aria-hidden="true">
        <rect width="64" height="64" rx="16" fill="${bg}"/>
        <circle cx="24" cy="24" r="14" fill="rgba(255,243,217,0.14)"/>
        <path d="M18 46 L40 16 L49 23 L27 52 L16 55 Z" fill="${color}" stroke="#FFF3D9" stroke-width="2" stroke-linejoin="round"/>
        <path d="M36 21 L45 28" stroke="#FFF3D9" stroke-width="2.2" stroke-linecap="round"/>
        <circle cx="46" cy="46" r="12" fill="#006B5E" stroke="#FFF3D9" stroke-width="2.2"/>
        <path d="M46 39v14M46 43l-4 3M46 45l4 3" stroke="#FFF3D9" stroke-width="2" stroke-linecap="round" fill="none"/>
      </svg>`;
  }

  function coverArtSvg(motif, palette) {
    const [c1, c2, c3, ink] = palette;
    const shapes = {
      farm: `
        <rect width="200" height="150" fill="${c1}"/>
        <circle cx="158" cy="34" r="22" fill="${c3}"/>
        <path d="M0 102 Q60 80 120 100 T200 95 L200 150 L0 150 Z" fill="${c2}"/>
        <rect x="46" y="66" width="58" height="46" rx="4" fill="#C94A2A"/>
        <polygon points="38,68 75,38 112,68" fill="#8C2B14"/>
        <rect x="67" y="84" width="16" height="28" rx="2" fill="#FFF3D9"/>
        <circle cx="144" cy="108" r="14" fill="#FFF"/>
        <circle cx="136" cy="104" r="5" fill="#222"/>`,
      forest: `
        <rect width="200" height="150" fill="${c1}"/>
        <circle cx="100" cy="44" r="24" fill="${c3}" opacity="0.9"/>
        <polygon points="40,126 68,56 96,126" fill="${c2}"/>
        <polygon points="94,132 132,44 170,132" fill="#174E3F"/>
        <circle cx="100" cy="96" r="12" fill="#F29E38"/>
        <path d="M90 106 L100 84 L110 106 Z" fill="#3C2366"/>`,
      advent: `
        <rect width="200" height="150" fill="${c1}"/>
        <polygon points="100,24 146,118 54,118" fill="${c2}"/>
        <polygon points="100,14 106,28 120,28 109,36 113,50 100,42 87,50 91,36 80,28 94,28" fill="${c3}"/>
        <circle cx="88" cy="76" r="6" fill="#E84F3C"/>
        <circle cx="114" cy="94" r="6" fill="#FFF3D9"/>
        <circle cx="100" cy="60" r="5" fill="${c3}"/>
        <rect x="30" y="114" width="26" height="22" rx="3" fill="#E84F3C"/>
        <rect x="144" y="110" width="26" height="26" rx="3" fill="#2A7A68"/>`,
      space: `
        <rect width="200" height="150" fill="${c1}"/>
        <circle cx="42" cy="34" r="2.5" fill="#FFF"/><circle cx="164" cy="28" r="2" fill="#FFF"/><circle cx="150" cy="112" r="2.5" fill="#FFF"/>
        <circle cx="132" cy="64" r="26" fill="${c2}"/>
        <ellipse cx="132" cy="64" rx="44" ry="10" fill="none" stroke="${c3}" stroke-width="5" transform="rotate(-18 132 64)"/>
        <path d="M52 108 L76 62 L92 78 L66 118 Z" fill="#FFF3D9"/>
        <polygon points="76,62 94,54 92,78" fill="#E87A35"/>`,
      dino: `
        <rect width="200" height="150" fill="${c1}"/>
        <path d="M0 112 Q80 96 200 115 L200 150 L0 150 Z" fill="${c2}"/>
        <path d="M58 118 Q62 72 96 64 Q122 58 134 42 Q146 34 156 44 Q154 58 140 66 Q132 96 140 122 L120 122 L116 102 L86 102 L80 122 Z" fill="${c3}"/>
        <circle cx="147" cy="45" r="2.5" fill="#142620"/>`,
      music: `
        <rect width="200" height="150" fill="${c1}"/>
        <circle cx="64" cy="84" r="34" fill="${c2}"/>
        <circle cx="144" cy="66" r="26" fill="${c3}" opacity="0.85"/>
        <path d="M92 98 V46 L142 36 V88" fill="none" stroke="${ink}" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"/>
        <circle cx="82" cy="98" r="12" fill="${ink}"/>
        <circle cx="132" cy="88" r="12" fill="${ink}"/>`,
      detective: `
        <rect width="200" height="150" fill="${c1}"/>
        <rect x="24" y="24" width="152" height="102" rx="14" fill="${c2}" opacity="0.28"/>
        <circle cx="94" cy="70" r="30" fill="#FFF3D9" stroke="${ink}" stroke-width="7"/>
        <line x1="116" y1="92" x2="148" y2="124" stroke="${ink}" stroke-width="10" stroke-linecap="round"/>
        <text x="86" y="79" font-size="28" font-weight="800" fill="${c3}">?</text>`,
      moon: `
        <rect width="200" height="150" fill="${c1}"/>
        <circle cx="100" cy="84" r="46" fill="${c2}"/>
        <circle cx="82" cy="72" r="9" fill="${c1}" opacity="0.25"/>
        <circle cx="118" cy="94" r="13" fill="${c1}" opacity="0.22"/>
        <rect x="74" y="32" width="52" height="18" rx="9" fill="${c3}"/>
        <text x="100" y="45" text-anchor="middle" font-size="10" font-weight="800" fill="#142620">CUSTOM</text>`,
      photoCustom: `
        <rect width="200" height="150" fill="#23483F"/>
        <rect x="26" y="20" width="148" height="110" rx="14" fill="#FFF3D9"/>
        <circle cx="72" cy="58" r="16" fill="#F29E38"/>
        <path d="M36 118 L86 70 L120 100 L144 80 L166 118 Z" fill="#2E8A74"/>
        <rect x="64" y="102" width="72" height="18" rx="9" fill="#174E3F"/>
        <text x="100" y="114" text-anchor="middle" font-size="9.5" font-weight="700" fill="#FFF">MY PHOTO</text>`,
      frenchFarm: `
        <rect width="200" height="150" fill="${c1}"/>
        <circle cx="52" cy="40" r="20" fill="${c3}"/>
        <path d="M0 98 Q100 72 200 98 L200 150 L0 150 Z" fill="${c2}"/>
        <rect x="86" y="62" width="54" height="48" rx="6" fill="#FFF3D9"/>
        <polygon points="80,64 113,38 146,64" fill="#2F59A7"/>
        <text x="166" y="34" font-size="13" font-weight="800" fill="#142620">FR</text>`,
      italianWoods: `
        <rect width="200" height="150" fill="${c1}"/>
        <path d="M0 104 Q70 78 140 102 T200 96 L200 150 L0 150 Z" fill="${c2}"/>
        <circle cx="62" cy="68" r="24" fill="#2A7A58"/>
        <circle cx="116" cy="58" r="28" fill="#1D5C42"/>
        <rect x="58" y="88" width="8" height="24" fill="#7C4A22"/>
        <rect x="112" y="82" width="8" height="28" fill="#7C4A22"/>
        <text x="166" y="34" font-size="13" font-weight="800" fill="#142620">IT</text>`,
    };
    return `<svg viewBox="0 0 200 150" preserveAspectRatio="xMidYMid slice" aria-hidden="true">${shapes[motif] || shapes.farm}</svg>`;
  }

  /* ========================================================================
     3. Demo Catalog & Household Pens
     ======================================================================== */
  const CATALOG = [
    {
      id: "bauernhof",
      title: "Entdecke den Bauernhof",
      type: "Book",
      age: "4–7 yrs",
      ageBucket: "4-7",
      sizeMb: 44,
      audioId: 248,
      filename: "Entdecke_den_Bauernhof.gme",
      version: "2.4",
      article: "49230",
      isbn: "978-3-473-49230-5",
      lang: "DE",
      fileDate: "2025-10-14",
      editions: ["2024 Revised Edition (Art. 49230)", "2019 Classic Edition (Art. 32786)"],
      desc: "Explore tractors, barns, animals, and harvest seasons with interactive sounds, mini-games, and songs.",
      motif: "farm",
      palette: ["#D8F0E5", "#6BB36B", "#FFD166", "#142620"],
    },
    {
      id: "hexenwald",
      title: "Wettstreit im Hexenwald",
      type: "Board Game",
      age: "4–7 yrs",
      ageBucket: "4-7",
      sizeMb: 58,
      audioId: 312,
      filename: "Wettstreit_im_Hexenwald.gme",
      version: "1.3",
      article: "00118",
      isbn: "No ISBN (Board Game)",
      lang: "DE",
      fileDate: "2026-02-02",
      editions: ["Board Game Edition (Art. 00118)"],
      desc: "A cooperative board game through the enchanted forest — notice how product type says Board Game instead of Book.",
      motif: "forest",
      palette: ["#2A244F", "#2D6A56", "#F7C873", "#FFF3D9"],
    },
    {
      id: "advent",
      title: "Mein großer Adventskalender",
      type: "Book",
      age: "4–7 yrs",
      ageBucket: "4-7",
      sizeMb: 62,
      audioId: 209,
      filename: "Mein_grosser_Adventskalender.gme",
      version: "1.1",
      article: "49232",
      isbn: "978-3-473-49232-9",
      lang: "DE",
      fileDate: "2026-12-04",
      editions: ["2022 Mini-Book Edition (Art. 49232)"],
      desc: "24 festive mini-stories and songs. Matches real hardware audio ID 209 (d1 00) observed in system/download.log.",
      motif: "advent",
      palette: ["#1E3654", "#1F6E4F", "#FFD166", "#FFF3D9"],
    },
    {
      id: "weltall",
      title: "Expedition Weltall",
      type: "Book",
      age: "4–7 yrs",
      ageBucket: "4-7",
      sizeMb: 51,
      audioId: 274,
      filename: "Expedition_Weltall.gme",
      version: "2.0",
      article: "49241",
      isbn: "978-3-473-49241-1",
      lang: "DE",
      fileDate: "2025-11-21",
      editions: ["Hardcover Edition (Art. 49241)"],
      desc: "Journey across planets, rockets, and space stations with quizzes for curious astronauts.",
      motif: "space",
      palette: ["#16223A", "#3A8F85", "#F2A541", "#FFF3D9"],
    },
    {
      id: "lieder",
      title: "Meine schönsten Kinderlieder",
      type: "Book",
      age: "2–4 yrs",
      ageBucket: "2-4",
      sizeMb: 36,
      audioId: 185,
      filename: "Meine_schoensten_Kinderlieder.gme",
      version: "3.1",
      article: "49212",
      isbn: "978-3-473-49212-1",
      lang: "DE",
      fileDate: "2025-07-09",
      editions: ["Toddler Board Book (Art. 49212)"],
      desc: "Sing-along nursery songs designed for younger toddlers with simple tap targets.",
      motif: "music",
      palette: ["#FFE7C7", "#F28A3E", "#57B8A8", "#173C33"],
    },
    {
      id: "dinos",
      title: "Dinosaurier-Lexikon",
      type: "Book",
      age: "4–7 yrs",
      ageBucket: "4-7",
      sizeMb: 67,
      audioId: 299,
      filename: "Dinosaurier_Lexikon.gme",
      version: "1.8",
      article: "49255",
      isbn: "978-3-473-49255-8",
      lang: "DE",
      fileDate: "2025-04-12",
      editions: ["Illustrated Edition (Art. 49255)"],
      desc: "Meet T-Rex, Triceratops, and Stegosaurus with prehistoric soundscapes and discovery quizzes.",
      motif: "dino",
      palette: ["#FCECC9", "#A8C686", "#2B7A62", "#142620"],
    },
    {
      id: "detektei",
      title: "Die englische Detektei",
      type: "Board Game",
      age: "4–7 yrs",
      ageBucket: "4-7",
      sizeMb: 49,
      audioId: 331,
      filename: "Die_englische_Detektei.gme",
      version: "1.2",
      article: "00142",
      isbn: "No ISBN (Board Game)",
      lang: "DE",
      fileDate: "2026-01-19",
      editions: ["Family Game Box (Art. 00142)"],
      desc: "Solve mysteries across London while picking up playful English vocabulary together.",
      motif: "detective",
      palette: ["#E6EEF7", "#2B5B84", "#D4621C", "#162A3D"],
    },
    {
      id: "moonbase",
      title: "Moon Base (Custom Kit)",
      type: "Custom",
      age: "4–7 yrs",
      ageBucket: "4-7",
      sizeMb: 14,
      audioId: 901,
      filename: "Moon_Base_Custom.gme",
      version: "Custom",
      article: "Local .gme",
      isbn: "Custom print-out",
      lang: "EN",
      fileDate: "2026-11-21",
      editions: ["Local custom .gme file"],
      desc: "Open-source printable Moon Base adventure built with tttool. Supports attaching a local cover photo on your phone.",
      motif: "moon",
      palette: ["#182538", "#D9E4EC", "#F4B942", "#FFF"],
      isCustom: true,
    },
    {
      id: "ferme-fr",
      title: "La Ferme Enchantée (FR Preview)",
      type: "Book",
      age: "2–4 yrs",
      ageBucket: "2-4",
      sizeMb: 41,
      audioId: 402,
      filename: "La_Ferme_Enchantee_FR.gme",
      version: "1.0",
      article: "FR-Preview",
      isbn: "Pending FR feed",
      lang: "FR",
      fileDate: "2026-12-04",
      editions: ["French Catalog Preview"],
      desc: "Preview of upcoming multi-language catalog browsing for French & Swiss-French households (M3 Slice 4).",
      motif: "frenchFarm",
      palette: ["#E6F2FA", "#74B87C", "#FFD166", "#142620"],
    },
    {
      id: "bosco-it",
      title: "Il Bosco Magico (IT Preview)",
      type: "Book",
      age: "2–4 yrs",
      ageBucket: "2-4",
      sizeMb: 39,
      audioId: 415,
      filename: "Il_Bosco_Magico_IT.gme",
      version: "1.0",
      article: "IT-Preview",
      isbn: "Pending IT feed",
      lang: "IT",
      fileDate: "2026-12-04",
      editions: ["Italian Catalog Preview"],
      desc: "Preview of upcoming Italian UI & catalog support for multilingual families (M3 Slice 4).",
      motif: "italianWoods",
      palette: ["#F3EFE2", "#88B979", "#E87A35", "#142620"],
    },
  ];

  const INITIAL_PENS = [
    {
      id: "pen-1",
      name: "Orange Pen",
      color: "#E87A35",
      bg: "#174E3F",
      totalMb: 4096,
      systemMb: 1280,
      lastSeen: "Just now",
      installed: ["bauernhof", "lieder", "dinos", "moonbase"],
      queued: ["hexenwald"],
      autoInstallQueued: false,
      autoInstallTapped: false,
    },
    {
      id: "pen-2",
      name: "Green Pen",
      color: "#43B581",
      bg: "#1F3B34",
      totalMb: 4096,
      systemMb: 1120,
      lastSeen: "2 days ago",
      installed: ["lieder", "bauernhof"],
      queued: ["hexenwald", "weltall"],
      autoInstallQueued: false,
      autoInstallTapped: false,
    },
  ];

  /* ========================================================================
     4. 8 Guided User Stories (Mapped to Dec 3 Feedback & M2/M3 Roadmap)
     ======================================================================== */
  const STORIES = [
    {
      id: "story-1",
      num: 1,
      group: "Everyday Single-Pen",
      title: "First-Time Connect",
      subtitle: "Plug in → Tap Allow → Ready",
      summary:
        "Fixes the #1 hesitation from the Dec 3 user test: the Allow Access step had too much text and didn't visually show where to tap on Android's system folder picker.",
      before:
        "Long text paragraphs on Allow Access; user hesitated and almost navigated inside folders; pencil badge near pen name felt confusing.",
      after:
        "One short sentence + annotated Android picker graphic pointing directly to 'Allow' at the bottom, landing straight on a clean Farm USB Pen home.",
      tryIt:
        "Tap through Step 1 → Step 2 (look at the annotated Android picker!) → 'Open Android picker' → Step 3 to land on Pen Home.",
      preset: (s) => {
        s.penCount = 1;
        s.activePenId = "pen-1";
        s.usbConnected = true;
        s.tapPending = false;
        s.screen = "connect-wizard";
        s.wizardStep = 2;
      },
      decisions: [
        {
          id: "d1-wizard-graphic",
          question: "Does the annotated Android picker diagram make the Allow step clear enough?",
          options: [
            "Yes — keep 1 sentence + diagram",
            "Even shorter — diagram + bold button label only",
            "Add a short 'Cable not detected?' expandable tip",
          ],
        },
        {
          id: "d1-bottom-nav",
          question: "Top-level navigation: 3-tab Bottom Bar vs. Hamburger Drawer?",
          options: [
            "3-tab Bottom Bar (Pen, Library, More) — simpler",
            "4-tab Bottom Bar (Pen, Library, Backups, More)",
            "Keep Hamburger Drawer",
          ],
        },
      ],
    },
    {
      id: "story-2",
      num: 2,
      group: "Everyday Single-Pen",
      title: "Visual Library & One-Tap Install",
      subtitle: "Covers, Games & Books, inline progress",
      summary:
        "Replaces the 80-item text list and 2-step Download → Transfers jump with a visual cover grid, Books + Board Games tags, and inline one-tap 'Put on pen' progress.",
      before:
        "No covers visible (fixed in v0.3.0!), 'Book' label didn't fit board games like Wettstreit im Hexenwald, and installing kicked you to a separate Transfers screen.",
      after:
        "Cover Grid/List toggle, 'Board Game' / 'Book' badges, one-tap 'Put on pen' with inline progress right on the detail screen + non-blocking bottom transfer pill while browsing.",
      tryIt:
        "Toggle Grid/List, filter by 'Games', tap 'Wettstreit im Hexenwald', then tap 'Put on pen' and watch inline progress (or tap Back while it runs to see the floating pill!).",
      preset: (s) => {
        s.penCount = 1;
        s.activePenId = "pen-1";
        s.usbConnected = true;
        s.tapPending = false;
        s.screen = "library";
        s.libraryView = "grid";
        s.libraryFilter = "all";
      },
      decisions: [
        {
          id: "d2-default-view",
          question: "Default Library layout on phones?",
          options: [
            "2-column Cover Grid (visual-first, with List toggle)",
            "Compact List with medium cover thumbnails (with Grid toggle)",
          ],
        },
        {
          id: "d2-retention",
          question: "Default download retention for new single-pen installs?",
          options: [
            "Transfer-only (one-step Put on pen, no extra phone copy)",
            "Keep downloads on phone (faster offline re-installs / 2nd pen)",
          ],
        },
      ],
    },
    {
      id: "story-3",
      num: 3,
      group: "Everyday Single-Pen",
      title: "Queue Offline & Install on Connect",
      subtitle: "Prepare on the couch, plug in, tap OK",
      summary:
        "Addresses the exact expectation from testing: parents browse while unplugged and expect queued titles to install effortlessly when the pen next connects.",
      before:
        "Main button changed mysteriously when unplugged; queued selections required digging into a separate multi-pen Review Selection screen.",
      after:
        "Clear 'Queue for next connect' button when unplugged; reconnecting immediately shows a '1-tap Install waiting titles' hero card (plus optional Auto-Install toggle).",
      tryIt:
        "Notice USB is Unplugged. Open 'Expedition Weltall' and tap 'Queue for next connect', then click '🔌 Disconnected' in the top bar to plug in and watch the hero banner appear!",
      preset: (s) => {
        s.penCount = 1;
        s.activePenId = "pen-1";
        s.usbConnected = false;
        s.tapPending = false;
        s.screen = "title-detail";
        s.selectedTitleId = "weltall";
      },
      decisions: [
        {
          id: "d3-auto-install",
          question: "When a verified pen reconnects with queued titles, what should happen by default?",
          options: [
            "Show prominent 1-tap 'Install N waiting titles (OK)' hero card (safe default)",
            "Start installing automatically immediately on connect",
            "1-tap hero card by default + 'Auto-install on connect' toggle in Settings",
          ],
        },
      ],
    },
    {
      id: "story-4",
      num: 4,
      group: "Everyday Single-Pen",
      title: "Child Tapped a Missing Book",
      subtitle: "Auto-prompt from system/download.log",
      summary:
        "Based on the Dec 4 hardware discovery (system/download.log = d1 00 → ID 209): when a child taps a new book's start symbol, plugging in the pen surfaces a 1-tap install card.",
      before:
        "Parent had to manually search the catalog for whichever new book or advent mini-book the child just tried to play.",
      after:
        "Plug in → warm hero prompt: 'Child tapped Mein großer Adventskalender — Put on pen?' with an optional 'Always auto-load tapped titles for this pen' checkbox.",
      tryIt:
        "Look at the warm amber card on Pen Home! Try checking the 'Always auto-load' box and tapping 'Put on pen (OK)'.",
      preset: (s) => {
        s.penCount = 1;
        s.activePenId = "pen-1";
        s.usbConnected = true;
        s.tapPending = true;
        s.screen = "pen-home";
      },
      decisions: [
        {
          id: "d4-tap-confirm",
          question: "How should tapped missing-book requests behave once multi-tap hardware tests pass?",
          options: [
            "Prompt with 1-tap OK + 'Always auto-load for this pen' checkbox",
            "Always prompt (never auto-install without a tap)",
            "Auto-install silently whenever unambiguously matched & enough space",
          ],
        },
      ],
    },
    {
      id: "story-5",
      num: 5,
      group: "Everyday Single-Pen",
      title: "Storage, Safe Removal & Restore",
      subtitle: "At-a-glance free bar + styled M3 sheets",
      summary:
        "Answers 'how much space is left?' immediately on Pen Home, fixes stock AlertDialogs, and keeps our safety guarantee: every removal saves a verified offline backup first.",
      before:
        "Pen overview hid free space behind a separate menu; stock AlertDialogs looked unpolished and Delete actions didn't look destructive.",
      after:
        "Visual free-space bar + '~24 titles fit' right on Pen Home; tapping opens Storage sorted by largest/oldest (with honest file-date note) and sleek Material 3 bottom sheets.",
      tryIt:
        "Tap the Storage Bar on Pen Home (or use 'Remove…' on Dinosaurier-Lexikon) to test the Material 3 verified-backup removal sheet, then restore it from More → Phone Backups!",
      preset: (s) => {
        s.penCount = 1;
        s.activePenId = "pen-1";
        s.usbConnected = true;
        s.tapPending = false;
        s.screen = "pen-storage";
      },
      decisions: [
        {
          id: "d5-space-label",
          question: "How should free space appear on the Pen Home card?",
          options: [
            "Percent bar + GB free + '~N more titles fit' estimate",
            "Percent bar + GB free only (keep estimate inside Storage)",
          ],
        },
      ],
    },
    {
      id: "story-6",
      num: 6,
      group: "Multi-Pen & Settings",
      title: "Multi-Pen Household (2+ Pens)",
      subtitle: "Progressive disclosure — hidden for 1 pen",
      summary:
        "Solves the confusing 'Family collection + individual selection' model. Single-pen users never see multi-pen UI; 2-pen families get a clean Pen Switcher pill and simple Pen Checkboxes.",
      before:
        "'Choose pens' appeared even with 1 pen, and 'Family collection' + individual checkboxes confused parents about what each meant.",
      after:
        "Hidden completely in 1-pen mode. In 2-pen mode: top Pen Switcher Pill + simple checkboxes ('All pens', 'Orange Pen', 'Green Pen') + clear additive Sync Review diff.",
      tryIt:
        "Tap the top 'Green Pen ○' switcher pill to switch pens, tap 'Review & Sync 2 titles', or open any book in Library to see the clean Pen Checkboxes card!",
      preset: (s) => {
        s.penCount = 2;
        s.activePenId = "pen-2";
        s.usbConnected = true;
        s.tapPending = false;
        s.screen = "sync-review";
      },
      decisions: [
        {
          id: "d6-pen-model",
          question: "Replace 'Family collection + individual' with simple Pen Checkboxes + 'All pens' shortcut?",
          options: [
            "Yes — simple checkboxes + 'All pens' is much clearer",
            "Keep a named 'Shared Family Shelf' concept alongside per-pen extras",
          ],
        },
      ],
    },
    {
      id: "story-7",
      num: 7,
      group: "Multi-Pen & Settings",
      title: "Custom Books, Photos & Settings",
      subtitle: "Local cover photo, .gme install, Dark Mode, DE/FR/IT",
      summary:
        "Shows how power features stay tidy inside More & Title Details: custom .gme installs (like Moon Base), optional local cover photo overrides, Dark Mode, and multi-language catalogs.",
      before:
        "13 drawer screens mixed daily actions with settings; unmatched/custom titles had no cover photo option; no Dark Mode or Italian preview.",
      after:
        "Clean More tab with Theme (System/Light/Dark), Transfer-only vs Keep Downloads, Custom .gme install, and optional local cover photo picker on custom/unmatched titles.",
      tryIt:
        "Tap 'Add local photo cover' on Moon Base, or visit More → Catalog Languages (or the DE ▾ pill in Library) to pick catalog languages independently of your phone UI language!",
      preset: (s) => {
        s.penCount = 1;
        s.activePenId = "pen-1";
        s.usbConnected = true;
        s.tapPending = false;
        s.screen = "title-detail";
        s.selectedTitleId = "moonbase";
      },
      decisions: [
        {
          id: "d7-custom-photo",
          question: "Priority for local cover photo overrides on custom/unmatched .gme files?",
          options: [
            "Nice-to-have in M3 (keeps custom print-outs visual)",
            "Defer until after core Compose rewrite ships",
          ],
        },
      ],
    },
    {
      id: "story-8",
      num: 8,
      group: "Future Concept",
      title: "Birthday Party / Guest Pen Mode",
      subtitle: "Concept: quick-load without saving a profile",
      summary:
        "Future backlog concept for playdates & birthday parties ('bring your tiptoi!'): plug in a friend's pen and quick-load a party bundle without creating a profile or touching their files.",
      before:
        "Connecting a visitor's pen would create a permanent profile in My Pens and mix with household selections.",
      after:
        "Optional 'Guest Pen Quick-Load' mode: skips profile creation, strictly non-overwriting, lets you push a selected Party Bundle in one tap.",
      tryIt:
        "Pick titles in the Party Bundle and tap 'Quick-Load to Guest Pen' to preview how a birthday party flow would feel!",
      isConcept: true,
      preset: (s) => {
        s.penCount = 2;
        s.activePenId = "pen-1";
        s.usbConnected = true;
        s.tapPending = false;
        s.screen = "guest-mode";
      },
      decisions: [
        {
          id: "d8-guest-priority",
          question: "How excited are you about Birthday Party / Guest Quick-Load?",
          options: [
            "Love it — keep on post-M3 roadmap right after Compose ships",
            "Nice idea — revisit when we build our first custom party game",
            "Low priority for now",
          ],
        },
      ],
    },
  ];

  /* ========================================================================
     5. Mutable Prototype State & Feedback Persistence
     ======================================================================== */
  function clonePens() {
    return JSON.parse(JSON.stringify(INITIAL_PENS));
  }

  function loadFeedback() {
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      if (raw) {
        const parsed = JSON.parse(raw);
        return {
          decisions: parsed.decisions || {},
          notes: Array.isArray(parsed.notes) ? parsed.notes : [],
        };
      }
    } catch (_) {
      // Ignore storage errors in restricted contexts
    }
    return { decisions: {}, notes: [] };
  }

  const state = {
    theme: "light",
    font: "normal",
    lang: "en",
    penCount: 1,
    activePenId: "pen-1",
    usbConnected: true,
    tapPending: false,
    screen: "connect-wizard",
    wizardStep: 2,
    selectedTitleId: "bauernhof",
    selectedEditionIdx: 0,
    libraryView: "grid",
    libraryFilter: "all",
    libraryQuery: "",
    installedQuery: "",
    installedSort: "title",
    retentionMode: "transfer-only", // "transfer-only" | "keep"
    catalogLangs: ["DE"],
    customPhotoAttached: false,
    guestBundle: ["moonbase", "hexenwald", "bauernhof"],
    pens: clonePens(),
    backups: ["weltall"], // offline phone backups
    activeStoryId: "story-1",
    reviewer: "Parent A",
    focusMode: false,
    transfers: {
      active: null, // { titleId, penId, label, stage, pct, timerId }
      queue: [], // [{ titleId, penId, label }]
    },
    feedback: loadFeedback(),
  };

  function saveFeedback() {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(state.feedback));
    } catch (_) {
      // Ignore storage errors
    }
    updateFeedbackCounts();
  }

  /* ========================================================================
     6. Helpers
     ======================================================================== */
  const $ = (id) => document.getElementById(id);
  const tr = () => I18N[state.lang] || I18N.en;
  const getPen = (id = state.activePenId) => state.pens.find((p) => p.id === id) || state.pens[0];
  const getTitle = (id) => CATALOG.find((c) => c.id === id) || CATALOG[0];
  const visiblePens = () => (state.penCount === 1 ? [state.pens[0]] : state.pens);

  function penUsedMb(pen) {
    const audioMb = pen.installed.reduce((sum, id) => {
      const item = CATALOG.find((c) => c.id === id);
      return sum + (item ? item.sizeMb : 35);
    }, 0);
    return pen.systemMb + audioMb;
  }

  function penStats(pen) {
    const used = penUsedMb(pen);
    const free = Math.max(0, pen.totalMb - used);
    const pctUsed = Math.min(100, Math.round((used / pen.totalMb) * 100));
    const pctFree = 100 - pctUsed;
    const estTitles = Math.floor(free / 45);
    return {
      usedMb: used,
      freeMb: free,
      freeGb: (free / 1024).toFixed(2),
      totalGb: (pen.totalMb / 1024).toFixed(1),
      pctUsed,
      pctFree,
      estTitles,
    };
  }

  let snackTimer = null;
  function showSnackbar(msg) {
    const el = $("phoneSnackbar");
    el.textContent = msg;
    el.classList.remove("hidden");
    clearTimeout(snackTimer);
    snackTimer = setTimeout(() => el.classList.add("hidden"), 2800);
  }

  function escHtml(str) {
    return String(str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function coverFor(item) {
    if (item.id === "moonbase" && state.customPhotoAttached) {
      return coverArtSvg("photoCustom", item.palette);
    }
    return coverArtSvg(item.motif, item.palette);
  }

  /* ========================================================================
     7. Simulated Transfer Queue (Inline + Non-Blocking Floating Pill)
     ======================================================================== */
  function enqueueInstall(titleId, penId = state.activePenId, customLabel = null) {
    const title = getTitle(titleId);
    const pen = getPen(penId);
    if (!state.usbConnected && penId !== "guest") {
      if (!pen.queued.includes(titleId)) {
        pen.queued.push(titleId);
      }
      showSnackbar(`Queued "${title.title}" for ${pen.name}`);
      renderAll();
      return;
    }
    const alreadyRunning =
      (state.transfers.active && state.transfers.active.titleId === titleId && state.transfers.active.penId === penId) ||
      state.transfers.queue.some((q) => q.titleId === titleId && q.penId === penId);
    if (alreadyRunning) return;

    state.transfers.queue.push({
      titleId,
      penId,
      label: customLabel || title.title,
    });
    if (!state.transfers.active) {
      startNextTransfer();
    } else {
      showSnackbar(`Added "${title.title}" to transfer queue`);
      renderPhoneChrome();
    }
  }

  function startNextTransfer() {
    if (state.transfers.active || state.transfers.queue.length === 0) {
      renderAll();
      return;
    }
    const next = state.transfers.queue.shift();
    const job = {
      ...next,
      stage: "Downloading audio…",
      pct: 8,
      timerId: null,
    };
    state.transfers.active = job;
    renderAll();

    const steps = [
      { pct: 34, stage: "Downloading audio…" },
      { pct: 62, stage: "Verifying GME checksum & SHA-256…" },
      { pct: 86, stage: "Staging .part file on pen…" },
      { pct: 100, stage: "Verified! Ready to play" },
    ];
    let idx = 0;
    job.timerId = setInterval(() => {
      if (!state.transfers.active || state.transfers.active !== job) {
        clearInterval(job.timerId);
        return;
      }
      if (idx < steps.length) {
        job.pct = steps[idx].pct;
        job.stage = steps[idx].stage;
        idx++;
        renderPhone();
      } else {
        clearInterval(job.timerId);
        completeTransfer(job);
      }
    }, 620);
  }

  function completeTransfer(job) {
    if (job.penId !== "guest") {
      const pen = getPen(job.penId);
      if (!pen.installed.includes(job.titleId)) {
        pen.installed.push(job.titleId);
      }
      pen.queued = pen.queued.filter((id) => id !== job.titleId);
      if (job.titleId === "advent") {
        state.tapPending = false;
      }
    }
    state.transfers.active = null;
    const title = getTitle(job.titleId);
    const cleanupNote =
      state.retentionMode === "transfer-only" ? " · Temp file cleaned" : " · Phone copy kept";
    showSnackbar(`✓ Installed "${title.title}"${cleanupNote}`);
    if (state.transfers.queue.length > 0) {
      startNextTransfer();
    } else {
      renderAll();
    }
  }

  function cancelActiveTransfer() {
    if (!state.transfers.active) return;
    clearInterval(state.transfers.active.timerId);
    const canceledName = state.transfers.active.label;
    state.transfers.active = null;
    showSnackbar(`Canceled "${canceledName}" · Cleaned .part file`);
    if (state.transfers.queue.length > 0) {
      startNextTransfer();
    } else {
      renderAll();
    }
  }

  function handleUsbConnectedTransition() {
    const pen = getPen();
    if (pen.autoInstallQueued && pen.queued.length > 0) {
      const ids = [...pen.queued];
      ids.forEach((id) => enqueueInstall(id, pen.id));
      showSnackbar(`Auto-installing ${ids.length} queued title(s) on ${pen.name}…`);
    }
    if (pen.autoInstallTapped && state.tapPending && !pen.installed.includes("advent")) {
      enqueueInstall("advent", pen.id);
      showSnackbar(`Auto-loading child-tapped book on ${pen.name}…`);
    }
  }

  /* ========================================================================
     8. Material 3 Bottom Sheet Renderer
     ======================================================================== */
  function openSheet(html) {
    $("sheetContent").innerHTML = `<div class="sheet-handle"></div>${html}`;
    $("sheetBackdrop").classList.remove("hidden");
  }

  function closeSheet() {
    $("sheetBackdrop").classList.add("hidden");
    $("sheetContent").innerHTML = "";
  }

  function openRenameSheet() {
    const pen = getPen();
    openSheet(`
      <h3>Rename pen</h3>
      <p>Stored locally on this phone. Never modifies <code>.tiptoi.log</code> on the pen.</p>
      <input class="m3-text-input" id="renameInput" value="${escHtml(pen.name)}" maxlength="28" />
      <div class="btn-row">
        <button class="m3-btn outlined" data-close-sheet>${tr().cancel}</button>
        <button class="m3-btn filled" id="btnConfirmRename">Save name</button>
      </div>
    `);
    setTimeout(() => {
      const inp = $("renameInput");
      if (inp) {
        inp.focus();
        inp.select();
      }
    }, 30);
    $("btnConfirmRename").onclick = () => {
      const val = ($("renameInput").value || "").trim();
      if (val) {
        pen.name = val;
        closeSheet();
        showSnackbar(`Renamed to "${val}"`);
        renderAll();
      }
    };
  }

  function openRemoveBackupSheet(titleId) {
    const item = getTitle(titleId);
    const pen = getPen();
    openSheet(`
      <h3>Remove "${escHtml(item.title)}"?</h3>
      <p>Frees <strong>${item.sizeMb} MB</strong> on ${escHtml(pen.name)}. Pen Library will save and SHA-256 verify a local backup on your phone <em>before</em> deleting the file from the pen, so you can restore it offline anytime.</p>
      <div class="m3-card tonal" style="font-size:0.84em;margin-bottom:14px;">
        <strong>Safety check:</strong> Verified phone backup required first · Original file never lost.
      </div>
      <div class="btn-row">
        <button class="m3-btn outlined" data-close-sheet>${tr().cancel}</button>
        <button class="m3-btn danger-filled" id="btnConfirmRemove">Back up &amp; Remove</button>
      </div>
    `);
    $("btnConfirmRemove").onclick = () => {
      pen.installed = pen.installed.filter((id) => id !== titleId);
      if (!state.backups.includes(titleId)) state.backups.push(titleId);
      closeSheet();
      showSnackbar(`Saved verified backup & removed "${item.title}"`);
      renderAll();
    };
  }

  function openFileDetailsSheet(titleId) {
    const item = getTitle(titleId);
    openSheet(`
      <h3>${tr().fileDetails}</h3>
      <p>Technical metadata tucked away from everyday browsing.</p>
      <div class="m3-card tonal" style="font-size:0.84em;display:flex;flex-direction:column;gap:6px;">
        <div><strong>Filename:</strong> <code>${escHtml(item.filename)}</code></div>
        <div><strong>GME Audio ID:</strong> ${item.audioId}</div>
        <div><strong>Catalog Version:</strong> ${escHtml(item.version)}</div>
        <div><strong>Product Type:</strong> ${escHtml(item.type)}</div>
        <div><strong>Publisher Article #:</strong> ${escHtml(item.article)}</div>
        <div><strong>Verified ISBN:</strong> ${escHtml(item.isbn)}</div>
        <div><strong>File Size:</strong> ${item.sizeMb} MB</div>
        <div><strong>File Modified:</strong> ${item.fileDate} <em>(not playback history)</em></div>
      </div>
      <button class="m3-btn filled full" data-close-sheet>Done</button>
    `);
  }

  function openEditionSheet(titleId) {
    const item = getTitle(titleId);
    openSheet(`
      <h3>Multiple editions share this audio</h3>
      <p>Choose which cover &amp; edition details to display. All editions below use the exact same <code>.gme</code> file.</p>
      <div style="display:flex;flex-direction:column;gap:8px;margin-bottom:14px;">
        ${item.editions
          .map(
            (ed, idx) => `
          <button class="m3-card clickable" style="margin:0;text-align:left;border-color:${
            idx === state.selectedEditionIdx ? "var(--m3-primary)" : "var(--m3-outline)"
          }" data-pick-edition="${idx}">
            <div style="font-weight:700;">${escHtml(ed)}</div>
            <div style="font-size:0.8em;color:var(--m3-muted);">${
              idx === state.selectedEditionIdx ? "Selected cover & metadata" : "Tap to preview edition"
            }</div>
          </button>`
          )
          .join("")}
      </div>
      <button class="m3-btn outlined full" data-close-sheet>Close</button>
    `);
    $("sheetContent")
      .querySelectorAll("[data-pick-edition]")
      .forEach((btn) => {
        btn.onclick = () => {
          state.selectedEditionIdx = Number(btn.dataset.pickEdition);
          closeSheet();
          showSnackbar("Updated displayed edition");
          renderPhone();
        };
      });
  }

  function openPhoneCopiesSheet(titleId) {
    const item = getTitle(titleId);
    const hasBackup = state.backups.includes(titleId);
    openSheet(`
      <h3>Manage phone copies</h3>
      <p>Replaces the old unformatted stock dialog with clear status and distinct destructive styling.</p>
      <div class="m3-card tonal" style="font-size:0.86em;">
        <div><strong>Phone backup:</strong> ${hasBackup ? `Saved (${item.sizeMb} MB · Offline ready)` : "None"}</div>
        <div style="margin-top:4px;"><strong>Retention mode:</strong> ${
          state.retentionMode === "transfer-only" ? "Transfer only (no cached audio)" : "Keep downloads"
        }</div>
      </div>
      <div style="display:flex;flex-direction:column;gap:8px;">
        ${
          hasBackup
            ? `<button class="m3-btn filled full" id="btnSheetRestore">Restore backup to pen (Offline)</button>
               <button class="m3-btn danger-tonal full" id="btnSheetDeleteBackup">Delete phone backup (${item.sizeMb} MB)</button>`
            : `<button class="m3-btn tonal full" id="btnSheetSaveCopy">Download phone copy (${item.sizeMb} MB)</button>`
        }
        <button class="m3-btn outlined full" data-close-sheet>${tr().cancel}</button>
      </div>
    `);
    const btnRestore = $("btnSheetRestore");
    if (btnRestore) {
      btnRestore.onclick = () => {
        closeSheet();
        enqueueInstall(titleId);
      };
    }
    const btnDel = $("btnSheetDeleteBackup");
    if (btnDel) {
      btnDel.onclick = () => {
        state.backups = state.backups.filter((id) => id !== titleId);
        closeSheet();
        showSnackbar(`Deleted phone backup for "${item.title}"`);
        renderPhone();
      };
    }
    const btnSave = $("btnSheetSaveCopy");
    if (btnSave) {
      btnSave.onclick = () => {
        if (!state.backups.includes(titleId)) state.backups.push(titleId);
        closeSheet();
        showSnackbar(`Saved offline copy of "${item.title}"`);
        renderPhone();
      };
    }
  }

  function openPenSwitcherSheet() {
    openSheet(`
      <h3>Switch pen</h3>
      <p>Only shown in households with 2+ pens. Offline pens show their last-observed inventory.</p>
      <div style="display:flex;flex-direction:column;gap:8px;margin-bottom:12px;">
        ${state.pens
          .map((p) => {
            const isActive = p.id === state.activePenId;
            const isLive = isActive && state.usbConnected;
            const st = penStats(p);
            return `
            <button class="m3-card clickable" style="margin:0;text-align:left;display:flex;align-items:center;gap:11px;border-color:${
              isActive ? "var(--m3-primary)" : "var(--m3-outline)"
            }" data-switch-pen="${p.id}">
              <div class="pen-avatar" style="width:44px;height:44px;border-radius:12px;">${penAvatarSvg(p.color, p.bg)}</div>
              <div style="flex:1;min-width:0;">
                <div style="font-weight:740;">${escHtml(p.name)} ${isActive ? "✓" : ""}</div>
                <div style="font-size:0.78em;color:var(--m3-muted);">
                  ${isLive ? "● Connected via USB" : `○ Offline · ${p.lastSeen}`} · ${st.pctFree}% free
                </div>
              </div>
            </button>`;
          })
          .join("")}
      </div>
      <div class="btn-row">
        <button class="m3-btn tonal" id="btnSheetGuest">🎉 Guest Pen Mode</button>
        <button class="m3-btn outlined" data-close-sheet>Close</button>
      </div>
    `);
    $("sheetContent")
      .querySelectorAll("[data-switch-pen]")
      .forEach((btn) => {
        btn.onclick = () => {
          state.activePenId = btn.dataset.switchPen;
          closeSheet();
          renderAll();
        };
      });
    $("btnSheetGuest").onclick = () => {
      closeSheet();
      state.screen = "guest-mode";
      renderAll();
    };
  }

  function openTransferQueueSheet() {
    const active = state.transfers.active;
    openSheet(`
      <h3>Transfer Queue</h3>
      <p>Runs via foreground service with SHA-256 read-back verification. Safe to keep browsing.</p>
      ${
        active
          ? `<div class="inline-progress-card">
              <div style="display:flex;justify-content:space-between;font-weight:720;">
                <span>${escHtml(active.label)}</span>
                <span>${active.pct}%</span>
              </div>
              <div class="progress-track"><div class="progress-fill" style="width:${active.pct}%"></div></div>
              <div style="display:flex;justify-content:space-between;align-items:center;font-size:0.82em;">
                <span>${escHtml(active.stage)}</span>
                <button class="m3-btn danger-tonal sm" id="btnSheetCancelTransfer">Cancel</button>
              </div>
            </div>`
          : `<div class="m3-card tonal">No active transfer right now.</div>`
      }
      ${
        state.transfers.queue.length
          ? `<div style="font-size:0.84em;font-weight:700;margin:8px 0 6px;">Up next (${state.transfers.queue.length})</div>
             ${state.transfers.queue
               .map((q) => `<div class="m3-card tonal" style="padding:9px 12px;margin-bottom:6px;font-size:0.86em;">⏳ ${escHtml(q.label)}</div>`)
               .join("")}`
          : ""
      }
      <button class="m3-btn outlined full" data-close-sheet>Keep browsing</button>
    `);
    const cancelBtn = $("btnSheetCancelTransfer");
    if (cancelBtn) {
      cancelBtn.onclick = () => {
        cancelActiveTransfer();
        closeSheet();
      };
    }
  }

  function openCatalogLangsSheet() {
    const langs = [
      { code: "DE", label: "German (de_DE)", status: "Live · 320 titles + covers", live: true },
      { code: "FR", label: "French (fr_FR)", status: "Preview · gated on publisher feed", live: false },
      { code: "IT", label: "Italian (it_IT)", status: "Preview · gated on publisher feed", live: false },
    ];
    openSheet(`
      <h3>Catalog languages</h3>
      <p>Choose which tiptoi book/game catalogs to browse — completely independent of your phone’s app language (${state.lang.toUpperCase()}).</p>
      <div class="m3-card tonal" style="padding:4px 12px;margin-bottom:14px;">
        ${langs
          .map(
            (l) => `
          <label class="check-row">
            <input type="checkbox" data-cat-lang="${l.code}" ${state.catalogLangs.includes(l.code) ? "checked" : ""} />
            <div style="flex:1;">
              <div style="font-weight:700;">${escHtml(l.label)}</div>
              <div style="font-size:0.78em;color:var(--m3-muted);">${escHtml(l.status)}</div>
            </div>
          </label>`
          )
          .join("")}
      </div>
      <button class="m3-btn filled full" data-close-sheet>Done</button>
    `);
    $("sheetContent")
      .querySelectorAll("[data-cat-lang]")
      .forEach((cb) => {
        cb.onchange = (e) => {
          const code = cb.dataset.catLang;
          if (e.target.checked) {
            if (!state.catalogLangs.includes(code)) state.catalogLangs.push(code);
          } else if (state.catalogLangs.length > 1) {
            state.catalogLangs = state.catalogLangs.filter((c) => c !== code);
          } else {
            cb.checked = true;
            showSnackbar("Keep at least one catalog language enabled");
            return;
          }
          renderPhone();
        };
      });
  }

  function openCustomPhotoSheet() {
    openSheet(`
      <h3>Local cover photo</h3>
      <p>Attach a photo from your phone for custom or unmatched <code>.gme</code> titles. Stored privately on this phone — never uploaded or written to the pen.</p>
      <div style="display:flex;flex-direction:column;gap:8px;margin-bottom:10px;">
        <button class="m3-btn filled full" id="btnAttachPhoto">📷 Choose photo from gallery (Preview)</button>
        ${
          state.customPhotoAttached
            ? `<button class="m3-btn danger-tonal full" id="btnRemovePhoto">Revert to default icon</button>`
            : ""
        }
        <button class="m3-btn outlined full" data-close-sheet>${tr().cancel}</button>
      </div>
    `);
    $("btnAttachPhoto").onclick = () => {
      state.customPhotoAttached = true;
      closeSheet();
      showSnackbar("Attached local cover photo for Moon Base");
      renderPhone();
    };
    const rem = $("btnRemovePhoto");
    if (rem) {
      rem.onclick = () => {
        state.customPhotoAttached = false;
        closeSheet();
        showSnackbar("Restored default cover graphic");
        renderPhone();
      };
    }
  }

  /* ========================================================================
     9. Screen Renderers Inside the Phone
     ======================================================================== */
  function renderConnectWizard() {
    const t = tr();
    const step = state.wizardStep;
    const stepsHtml = [1, 2, 3]
      .map(
        (n) => `
        <button class="m3-chip ${step === n ? "active" : ""}" data-wizard-step="${n}" style="flex:1;text-align:center;">
          ${n}. ${n === 1 ? "Plug in" : n === 2 ? "Allow" : "Ready"}
        </button>`
      )
      .join("");

    let body = "";
    if (step === 1) {
      body = `
        <div class="m3-card" style="text-align:center;padding:22px 16px;">
          <div style="display:inline-flex;margin-bottom:10px;">${penAvatarSvg()}</div>
          <h3 style="margin:0 0 6px;">${t.connectPlugTitle}</h3>
          <p style="margin:0 0 14px;color:var(--m3-muted);font-size:0.9em;">
            Use a data-capable USB-C cable or OTG adapter. Turn the pen off or let it enter USB mode.
          </p>
          <div class="m3-card tonal" style="text-align:left;font-size:0.82em;margin-bottom:14px;">
            <strong>Tip:</strong> Some charging cables only carry power. If nothing appears, try another cable.
          </div>
          <button class="m3-btn filled full" data-wizard-step="2">Pen is plugged in →</button>
        </div>`;
    } else if (step === 2) {
      body = `
        <div class="m3-card">
          <h3 style="margin:0 0 6px;">${t.connectAllowTitle}</h3>
          <p style="margin:0;font-size:0.94em;font-weight:600;color:var(--m3-ink);">
            ${t.allowOneLiner}
          </p>

          <div class="saf-diagram" aria-label="Annotated Android folder permission guide">
            <div class="saf-mock-screen">
              <div class="saf-mock-top">
                <span>📁 tiptoi (USB drive)</span>
                <span>⋮</span>
              </div>
              <div class="saf-mock-files">
                <div>📄 Entdecke_den_Bauernhof.gme</div>
                <div>📄 Dinosaurier_Lexikon.gme</div>
                <div>📁 system</div>
              </div>
              <div class="saf-mock-bottom">
                <div class="saf-callout-arrow">↓ Just tap this button at the bottom!</div>
                <div class="saf-allow-pill">USE THIS FOLDER / ALLOW</div>
              </div>
            </div>
          </div>

          <button class="m3-btn filled full" data-wizard-step="3">${t.openFolderPicker}</button>
        </div>`;
    } else {
      body = `
        <div class="m3-card primary-hero" style="text-align:center;padding:22px 16px;">
          <div style="display:inline-flex;margin-bottom:10px;">${penAvatarSvg()}</div>
          <h3 style="margin:0 0 6px;">${t.connectReadyTitle}</h3>
          <p style="margin:0 0 14px;font-size:0.9em;opacity:0.9;">
            Found 4 installed titles · 2.52 GB free (~56 more titles fit). Next time you plug in, it connects automatically.
          </p>
          <button class="m3-btn filled full" data-nav-screen="pen-home">Open My Pen →</button>
        </div>`;
    }

    return `
      <div class="m3-top-bar">
        <div class="m3-top-left">
          <h1 class="m3-screen-title">Connect Pen</h1>
        </div>
        <button class="section-link" data-nav-screen="pen-home">Skip</button>
      </div>
      <div style="display:flex;gap:6px;margin-bottom:12px;">${stepsHtml}</div>
      ${body}
    `;
  }

  function renderPenHome() {
    const t = tr();
    const pen = getPen();
    const stats = penStats(pen);
    const isConnected = state.usbConnected;

    const topLeft =
      state.penCount > 1
        ? `<button class="m3-pen-switcher" id="btnOpenPenSwitcher">
             <span class="live-dot ${isConnected ? "" : "offline"}"></span>
             <span>${escHtml(pen.name)}</span>
             <span>▾</span>
           </button>`
        : `<h1 class="m3-screen-title">${t.myPen}</h1>`;

    // Contextual Hero 1: Child Tapped a Missing Book (download.log)
    const tapCard =
      state.tapPending && isConnected && !pen.installed.includes("advent")
        ? `<div class="m3-card warm-hero">
            <div style="display:flex;gap:11px;align-items:center;margin-bottom:10px;">
              <div class="row-thumb" style="width:54px;height:54px;">${coverFor(getTitle("advent"))}</div>
              <div style="flex:1;min-width:0;">
                <div style="font-size:0.74em;font-weight:760;text-transform:uppercase;letter-spacing:0.04em;">✨ ${t.tapCardTitle}</div>
                <div style="font-weight:760;font-size:1em;margin-top:2px;">Mein großer Adventskalender</div>
                <div style="font-size:0.76em;opacity:0.85;">62 MB · ${t.tapCardSub}</div>
              </div>
            </div>
            <label style="display:flex;align-items:center;gap:8px;font-size:0.8em;margin-bottom:10px;cursor:pointer;">
              <input type="checkbox" id="chkAutoTap" ${pen.autoInstallTapped ? "checked" : ""} style="accent-color:var(--m3-secondary);width:16px;height:16px;" />
              <span>${t.autoTapCheck}</span>
            </label>
            <div class="btn-row">
              <button class="m3-btn outlined sm" id="btnDismissTap">${t.cancel}</button>
              <button class="m3-btn warm-filled sm" id="btnInstallTapped">${t.putOnPen} (OK)</button>
            </div>
          </div>`
        : "";

    // Contextual Hero 2: Queued Titles Waiting ("Plug in → Tap OK")
    const queuedItems = pen.queued.filter((id) => !pen.installed.includes(id));
    const queuedMb = queuedItems.reduce((sum, id) => sum + getTitle(id).sizeMb, 0);
    let queueBanner = "";
    if (queuedItems.length > 0) {
      if (isConnected) {
        queueBanner = `
          <div class="m3-card primary-hero">
            <div style="font-weight:760;font-size:1em;margin-bottom:3px;">
              ⚡ ${queuedItems.length} ${queuedItems.length === 1 ? "title" : "titles"} waiting for ${escHtml(pen.name)}
            </div>
            <div style="font-size:0.82em;opacity:0.9;margin-bottom:10px;">
              ${queuedItems.map((id) => escHtml(getTitle(id).title)).join(", ")} · ${queuedMb} MB total · No conflicts
            </div>
            <div class="btn-row">
              ${
                state.penCount > 1
                  ? `<button class="m3-btn outlined sm" data-nav-screen="sync-review">Review diff</button>`
                  : ""
              }
              <button class="m3-btn filled sm" id="btnInstallAllQueued">${t.installAll(queuedItems.length)} (OK)</button>
            </div>
          </div>`;
      } else {
        queueBanner = `
          <div class="m3-card tonal">
            <div style="font-weight:720;font-size:0.92em;">⏳ ${queuedItems.length} waiting for next USB connect</div>
            <div style="font-size:0.8em;color:var(--m3-muted);margin-top:3px;">
              Plug in ${escHtml(pen.name)} to install ${queuedItems.map((id) => escHtml(getTitle(id).title)).join(", ")} with one tap.
            </div>
          </div>`;
      }
    }

    // Installed Titles List
    let installedItems = pen.installed.map((id) => getTitle(id));
    if (state.installedQuery.trim()) {
      const q = state.installedQuery.toLowerCase();
      installedItems = installedItems.filter((item) => item.title.toLowerCase().includes(q));
    }
    if (state.installedSort === "size") {
      installedItems.sort((a, b) => b.sizeMb - a.sizeMb);
    } else if (state.installedSort === "oldest") {
      installedItems.sort((a, b) => a.fileDate.localeCompare(b.fileDate));
    } else {
      installedItems.sort((a, b) => a.title.localeCompare(b.title));
    }

    return `
      <div class="m3-top-bar">
        <div class="m3-top-left">${topLeft}</div>
        <button class="m3-icon-action" data-nav-screen="connect-wizard" title="Connection Guide">
          <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 22v-5"/><path d="M9 8V2"/><path d="M15 8V2"/><path d="M18 8v5a4 4 0 0 1-4 4h-4a4 4 0 0 1-4-4V8Z"/></svg>
        </button>
      </div>

      <!-- Pen Hero Card -->
      <div class="m3-card">
        <div class="pen-hero-top">
          <div class="pen-avatar">${penAvatarSvg(pen.color, pen.bg)}</div>
          <div class="pen-meta">
            <div class="pen-name-row">
              <h2 class="pen-name">${escHtml(pen.name)}</h2>
            </div>
            <div class="pen-status-line">
              <span class="live-dot ${isConnected ? "" : "offline"}"></span>
              <span>${isConnected ? t.connected : t.disconnected}</span>
            </div>
          </div>
          <button class="m3-btn outlined sm" id="btnOpenRename">${t.rename}</button>
        </div>

        <div class="storage-widget" data-nav-screen="pen-storage" role="button" tabindex="0">
          <div class="storage-row-top">
            <span>${stats.pctFree}% ${t.freeSpace} · ${stats.freeGb} GB</span>
            <span style="color:var(--m3-primary);font-size:0.9em;">Details →</span>
          </div>
          <div class="storage-track">
            <div class="storage-fill ${stats.pctUsed > 80 ? "warn" : ""}" style="width:${stats.pctUsed}%"></div>
          </div>
          <div class="storage-sub">
            <span>${pen.installed.length} titles installed</span>
            <span>${t.titlesFit(stats.estTitles)}</span>
          </div>
        </div>
      </div>

      ${tapCard}
      ${queueBanner}

      <div class="section-head">
        <h3>${t.installedTitles} (${pen.installed.length})</h3>
        <button class="section-link" data-nav-screen="library">+ Add titles</button>
      </div>

      <div class="m3-search">
        <span>🔍</span>
        <input id="installedSearchInput" value="${escHtml(state.installedQuery)}" placeholder="${t.searchInstalled}" />
      </div>

      <div class="m3-chips">
        <button class="m3-chip ${state.installedSort === "title" ? "active" : ""}" data-inst-sort="title">A–Z</button>
        <button class="m3-chip ${state.installedSort === "size" ? "active" : ""}" data-inst-sort="size">Largest</button>
        <button class="m3-chip ${state.installedSort === "oldest" ? "active" : ""}" data-inst-sort="oldest">Oldest file date</button>
      </div>

      ${
        installedItems.length === 0
          ? `<div class="m3-card tonal" style="text-align:center;color:var(--m3-muted);">No matching titles on this pen.</div>`
          : installedItems
              .map(
                (item) => `
          <div class="title-row" data-open-title="${item.id}">
            <div class="row-thumb">${coverFor(item)}</div>
            <div class="row-info">
              <div class="book-title">${escHtml(item.title)}</div>
              <div class="book-sub">
                <span class="type-tag ${item.type === "Board Game" ? "game" : item.isCustom ? "custom" : ""}">${item.type}</span>
                <span>${item.sizeMb} MB</span>
                <span>· ${item.fileDate}</span>
              </div>
            </div>
            <span style="color:var(--m3-muted);font-size:1.1em;">›</span>
          </div>`
              )
              .join("")
      }
    `;
  }

  function renderPenStorage() {
    const pen = getPen();
    const stats = penStats(pen);
    const items = pen.installed.map((id) => getTitle(id)).sort((a, b) => b.sizeMb - a.sizeMb);

    return `
      <div class="m3-top-bar">
        <div class="m3-top-left">
          <button class="m3-back-btn" data-nav-screen="pen-home" aria-label="Back">←</button>
          <h1 class="m3-screen-title">Storage</h1>
        </div>
      </div>

      <div class="m3-card">
        <div style="display:flex;justify-content:space-between;align-items:baseline;margin-bottom:8px;">
          <div style="font-size:1.45em;font-weight:780;">${stats.freeGb} GB free</div>
          <div style="font-size:0.84em;color:var(--m3-muted);">of ${stats.totalGb} GB</div>
        </div>
        <div class="storage-track" style="height:12px;">
          <div class="storage-fill" style="width:${stats.pctUsed}%"></div>
        </div>
        <div class="storage-sub" style="margin-top:9px;">
          <span>${stats.pctFree}% available</span>
          <span><strong>${tr().titlesFit(stats.estTitles)}</strong></span>
        </div>
      </div>

      <div class="m3-card tonal" style="font-size:0.82em;color:var(--m3-muted);">
        <strong>Honest dates:</strong> File dates show when audio was saved, not when a child last played it. Removing any title saves a verified offline backup on your phone first.
      </div>

      <div class="section-head">
        <h3>Largest titles on ${escHtml(pen.name)}</h3>
        <span style="font-size:0.8em;color:var(--m3-muted);">${items.length} files</span>
      </div>

      ${items
        .map(
          (item) => `
        <div class="title-row" style="cursor:default;">
          <div class="row-thumb" data-open-title="${item.id}" style="cursor:pointer;">${coverFor(item)}</div>
          <div class="row-info" data-open-title="${item.id}" style="cursor:pointer;">
            <div class="book-title">${escHtml(item.title)}</div>
            <div class="book-sub">
              <span><strong>${item.sizeMb} MB</strong></span>
              <span>· Saved ${item.fileDate}</span>
            </div>
          </div>
          <button class="m3-btn danger-tonal sm" data-remove-title="${item.id}" ${
            !state.usbConnected ? "disabled" : ""
          }>Remove</button>
        </div>`
        )
        .join("")}
    `;
  }

  function renderLibrary() {
    const t = tr();
    const pen = getPen();
    const filters = [
      { id: "all", label: "All" },
      { id: "on-pen", label: t.installedBadge },
      { id: "games", label: "Board Games" },
      { id: "books", label: "Books" },
      { id: "2-4", label: "Age 2–4" },
      { id: "4-7", label: "Age 4–7" },
      { id: "backups", label: `Backups (${state.backups.length})` },
    ];

    let items = CATALOG.filter((c) => c.isCustom || state.catalogLangs.includes(c.lang));
    if (state.libraryQuery.trim()) {
      const q = state.libraryQuery.toLowerCase();
      items = items.filter(
        (c) =>
          c.title.toLowerCase().includes(q) ||
          c.type.toLowerCase().includes(q) ||
          c.age.toLowerCase().includes(q)
      );
    }
    if (state.libraryFilter === "on-pen") {
      items = items.filter((c) => pen.installed.includes(c.id));
    } else if (state.libraryFilter === "games") {
      items = items.filter((c) => c.type === "Board Game");
    } else if (state.libraryFilter === "books") {
      items = items.filter((c) => c.type === "Book");
    } else if (state.libraryFilter === "2-4") {
      items = items.filter((c) => c.ageBucket === "2-4");
    } else if (state.libraryFilter === "4-7") {
      items = items.filter((c) => c.ageBucket === "4-7");
    } else if (state.libraryFilter === "backups") {
      items = items.filter((c) => state.backups.includes(c.id));
    }

    const renderCard = (item) => {
      const isInstalled = pen.installed.includes(item.id);
      const isQueued = pen.queued.includes(item.id);
      const isBackup = state.backups.includes(item.id);
      const badge = isInstalled
        ? `<span class="cover-status-badge installed">✓ ${t.installedBadge}</span>`
        : isQueued
        ? `<span class="cover-status-badge queued">⏳ ${t.queuedBadge}</span>`
        : isBackup
        ? `<span class="cover-status-badge">↓ ${t.backupBadge}</span>`
        : "";

      if (state.libraryView === "grid") {
        return `
          <div class="grid-book-card" data-open-title="${item.id}">
            <div class="grid-cover-wrap">
              ${coverFor(item)}
              ${badge}
              ${
                !isInstalled
                  ? `<button class="cover-quick-add" data-quick-install="${item.id}" title="${
                      state.usbConnected ? t.putOnPen : t.queueForPen
                    }">+</button>`
                  : ""
              }
            </div>
            <div class="grid-book-info">
              <div class="book-title">${escHtml(item.title)}</div>
              <div class="book-sub">
                <span class="type-tag ${item.type === "Board Game" ? "game" : item.isCustom ? "custom" : ""}">${
                  item.type
                }</span>
                <span>${item.age}</span>
                <span>· ${item.sizeMb} MB</span>
              </div>
            </div>
          </div>`;
      }

      return `
        <div class="title-row" data-open-title="${item.id}">
          <div class="row-thumb">${coverFor(item)}</div>
          <div class="row-info">
            <div class="book-title">${escHtml(item.title)}</div>
            <div class="book-sub">
              <span class="type-tag ${item.type === "Board Game" ? "game" : item.isCustom ? "custom" : ""}">${
                item.type
              }</span>
              <span>${item.age}</span>
              <span>· ${item.sizeMb} MB</span>
            </div>
          </div>
          ${
            isInstalled
              ? `<span class="row-status-pill installed">✓</span>`
              : isQueued
              ? `<span class="row-status-pill queued">⏳</span>`
              : `<button class="m3-btn tonal sm" data-quick-install="${item.id}">+</button>`
          }
        </div>`;
    };

    return `
      <div class="m3-top-bar">
        <div class="m3-top-left">
          <h1 class="m3-screen-title">${t.library}</h1>
        </div>
        <div style="display:flex;gap:6px;align-items:center;">
          <button class="m3-btn tonal sm" id="btnOpenCatalogLangs" title="Choose catalog languages">${escHtml(state.catalogLangs.join(" + "))} ▾</button>
          <button class="m3-icon-action" id="btnToggleLibView" title="Switch Grid / List">
            ${state.libraryView === "grid" ? "☰" : "⊞"}
          </button>
        </div>
      </div>

      <div class="m3-search">
        <span>🔍</span>
        <input id="librarySearchInput" value="${escHtml(state.libraryQuery)}" placeholder="${t.searchCatalog}" />
      </div>

      <div class="m3-chips">
        ${filters
          .map(
            (f) =>
              `<button class="m3-chip ${state.libraryFilter === f.id ? "active" : ""}" data-lib-filter="${f.id}">${
                f.label
              }</button>`
          )
          .join("")}
      </div>

      ${
        items.length === 0
          ? `<div class="m3-card tonal" style="text-align:center;color:var(--m3-muted);">No matching titles.</div>`
          : state.libraryView === "grid"
          ? `<div class="cover-grid">${items.map(renderCard).join("")}</div>`
          : `<div>${items.map(renderCard).join("")}</div>`
      }
    `;
  }

  function renderTitleDetail() {
    const t = tr();
    const item = getTitle(state.selectedTitleId);
    const pen = getPen();
    const isInstalled = pen.installed.includes(item.id);
    const isQueued = pen.queued.includes(item.id);
    const isActiveTransfer =
      state.transfers.active &&
      state.transfers.active.titleId === item.id &&
      state.transfers.active.penId === pen.id;

    let actionArea = "";
    if (isActiveTransfer) {
      const job = state.transfers.active;
      actionArea = `
        <div class="inline-progress-card">
          <div style="display:flex;justify-content:space-between;font-weight:750;">
            <span>Installing on ${escHtml(pen.name)}…</span>
            <span>${job.pct}%</span>
          </div>
          <div class="progress-track"><div class="progress-fill" style="width:${job.pct}%"></div></div>
          <div style="display:flex;justify-content:space-between;align-items:center;font-size:0.84em;">
            <span>${escHtml(job.stage)}</span>
            <button class="m3-btn danger-tonal sm" id="btnInlineCancel">${t.cancel}</button>
          </div>
        </div>`;
    } else if (isInstalled) {
      actionArea = `
        <div class="m3-card" style="background:var(--m3-success-container);border-color:transparent;display:flex;align-items:center;justify-content:space-between;gap:10px;">
          <div>
            <div style="font-weight:750;color:var(--m3-success);">✓ Installed on ${escHtml(pen.name)}</div>
            <div style="font-size:0.78em;color:var(--m3-ink);opacity:0.8;">Ready to play · Verified file</div>
          </div>
          <button class="m3-btn danger-tonal sm" data-remove-title="${item.id}" ${
            !state.usbConnected ? "disabled" : ""
          }>Remove…</button>
        </div>`;
    } else if (state.usbConnected) {
      actionArea = `
        <div style="margin-bottom:12px;">
          <button class="m3-btn filled full" id="btnPutOnPen">
            ⬇ ${t.putOnPen} (${item.sizeMb} MB)
          </button>
          <div style="text-align:center;font-size:0.76em;color:var(--m3-muted);margin-top:6px;">
            ${
              state.retentionMode === "transfer-only"
                ? "Downloads, verifies SHA-256 & installs in one step (no phone copy kept)."
                : "Downloads, saves reusable phone copy & installs with SHA-256 verification."
            }
          </div>
        </div>`;
    } else if (isQueued) {
      actionArea = `
        <div class="m3-card warm-hero">
          <div style="font-weight:740;">⏳ ${t.queuedForPen} (${escHtml(pen.name)})</div>
          <div style="font-size:0.82em;margin:4px 0 10px;">Will appear ready for 1-tap install as soon as you plug in ${escHtml(pen.name)}.</div>
          <button class="m3-btn outlined sm" id="btnUnqueueTitle">Remove from queue</button>
        </div>`;
    } else {
      actionArea = `
        <div class="m3-card tonal">
          <div style="display:flex;align-items:center;gap:8px;font-size:0.84em;color:var(--m3-muted);margin-bottom:10px;">
            <span>🔌</span>
            <span>Pen isn’t plugged in right now. Queue it now and tap OK when you connect.</span>
          </div>
          <button class="m3-btn filled full" id="btnQueueForPen">⏳ ${t.queueForPen}</button>
        </div>`;
    }

    // Progressive Multi-Pen Section (ONLY shown in 2-pen mode!)
    const multiPenCard =
      state.penCount > 1
        ? (() => {
            const allChecked = state.pens.every((p) => p.installed.includes(item.id) || p.queued.includes(item.id));
            return `
            <div class="m3-card">
              <div style="font-weight:740;font-size:0.94em;margin-bottom:4px;">Which pens should have this title?</div>
              <div style="font-size:0.78em;color:var(--m3-muted);margin-bottom:6px;">Replaces the old 'Family collection + individual' split with simple checkboxes.</div>
              <label class="check-row">
                <input type="checkbox" id="chkAllPens" ${allChecked ? "checked" : ""} />
                <span style="font-weight:700;">${t.allPens}</span>
              </label>
              ${state.pens
                .map((p) => {
                  const onP = p.installed.includes(item.id);
                  const qP = p.queued.includes(item.id);
                  return `
                  <label class="check-row">
                    <input type="checkbox" data-toggle-pen-item="${p.id}" ${onP || qP ? "checked" : ""} ${
                      onP ? "disabled" : ""
                    } />
                    <span style="flex:1;">${escHtml(p.name)}</span>
                    <span style="font-size:0.78em;color:var(--m3-muted);">${
                      onP ? "✓ On pen" : qP ? "⏳ Queued" : "Not selected"
                    }</span>
                  </label>`;
                })
                .join("")}
            </div>`;
          })()
        : "";

    return `
      <div class="m3-top-bar">
        <div class="m3-top-left">
          <button class="m3-back-btn" data-nav-screen="library" aria-label="Back">←</button>
          <span style="font-weight:700;font-size:0.95em;color:var(--m3-muted);">${escHtml(item.type)}</span>
        </div>
        <button class="m3-icon-action" id="btnOpenFileDetails" title="${t.fileDetails}">ⓘ</button>
      </div>

      <div class="detail-hero">
        <div class="detail-cover">${coverFor(item)}</div>
        <div class="detail-meta">
          <h2>${escHtml(item.title)}</h2>
          <div class="meta-pill-row">
            <span class="type-tag ${item.type === "Board Game" ? "game" : item.isCustom ? "custom" : ""}">${
              item.type
            }</span>
            <span class="type-tag">${item.age}</span>
            <span class="type-tag">${item.sizeMb} MB</span>
          </div>
          ${
            item.editions.length > 1
              ? `<button class="m3-btn tonal sm" id="btnOpenEditions">📚 ${item.editions.length} editions ▾</button>`
              : ""
          }
          ${
            item.isCustom
              ? `<button class="m3-btn tonal sm" id="btnOpenCustomPhoto" style="margin-top:4px;">📷 ${
                  state.customPhotoAttached ? "Change photo cover" : "Add local photo cover"
                }</button>`
              : ""
          }
        </div>
      </div>

      ${actionArea}

      <div class="m3-card tonal" style="font-size:0.88em;line-height:1.45;">
        ${escHtml(item.desc)}
      </div>

      ${multiPenCard}

      <div class="btn-row" style="margin-top:8px;">
        <button class="m3-btn outlined sm" id="btnOpenFileDetails2">ⓘ ${t.fileDetails}</button>
        <button class="m3-btn outlined sm" id="btnOpenPhoneCopies">📱 ${t.phoneCopies}</button>
      </div>
    `;
  }

  function renderSyncReview() {
    const pen = getPen();
    const toAdd = pen.queued.filter((id) => !pen.installed.includes(id));
    const totalMb = toAdd.reduce((s, id) => s + getTitle(id).sizeMb, 0);
    return `
      <div class="m3-top-bar">
        <div class="m3-top-left">
          <button class="m3-back-btn" data-nav-screen="pen-home" aria-label="Back">←</button>
          <h1 class="m3-screen-title">Sync Review</h1>
        </div>
      </div>

      <div class="m3-card primary-hero">
        <div style="font-weight:760;font-size:1.05em;">${escHtml(pen.name)}</div>
        <div style="font-size:0.84em;margin-top:3px;">
          Additive sync only — extra titles already on ${escHtml(pen.name)} are never removed, and conflicting filenames are skipped.
        </div>
      </div>

      <div class="section-head">
        <h3>To add (${toAdd.length} · ${totalMb} MB)</h3>
      </div>

      ${
        toAdd.length === 0
          ? `<div class="m3-card tonal">✓ ${escHtml(pen.name)} already has every selected title!</div>`
          : toAdd
              .map((id) => {
                const item = getTitle(id);
                return `
                <div class="title-row" data-open-title="${item.id}">
                  <div class="row-thumb">${coverFor(item)}</div>
                  <div class="row-info">
                    <div class="book-title">${escHtml(item.title)}</div>
                    <div class="book-sub"><span>+ Add (${item.sizeMb} MB)</span> · <span>No conflict</span></div>
                  </div>
                </div>`;
              })
              .join("")
      }

      <div class="m3-card tonal" style="font-size:0.82em;color:var(--m3-muted);margin-top:10px;">
        <strong>Already on pen:</strong> ${pen.installed.length} titles kept untouched · <strong>Conflicts:</strong> 0
      </div>

      ${
        toAdd.length > 0
          ? `<button class="m3-btn filled full" id="btnApplySync" ${!state.usbConnected ? "disabled" : ""}>
              ${state.usbConnected ? `Sync ${toAdd.length} titles to ${escHtml(pen.name)}` : `Plug in ${escHtml(pen.name)} to sync`}
            </button>`
          : ""
      }
    `;
  }

  function renderMore() {
    const t = tr();
    const pen = getPen();
    const backupItems = state.backups.map((id) => getTitle(id));

    return `
      <div class="m3-top-bar">
        <div class="m3-top-left">
          <h1 class="m3-screen-title">${t.more}</h1>
        </div>
      </div>

      <!-- Automation & Sync -->
      <div class="m3-card">
        <div style="font-weight:750;font-size:0.92em;margin-bottom:4px;">Automatic Loading (Opt-In)</div>
        <div class="setting-item" id="rowToggleAutoQueue">
          <div>
            <div class="setting-title">Auto-install queued titles on connect</div>
            <div class="setting-sub">Installs waiting titles when ${escHtml(pen.name)} connects (space &amp; conflict safe)</div>
          </div>
          <button class="m3-switch ${pen.autoInstallQueued ? "on" : ""}" type="button" aria-label="Toggle auto install queued"></button>
        </div>
        <div class="setting-item" id="rowToggleAutoTap">
          <div>
            <div class="setting-title">Auto-load child-tapped missing books</div>
            <div class="setting-sub">Uses verified <code>download.log</code> matches for this pen</div>
          </div>
          <button class="m3-switch ${pen.autoInstallTapped ? "on" : ""}" type="button" aria-label="Toggle auto load tapped"></button>
        </div>
      </div>

      <!-- Phone Storage & Retention -->
      <div class="m3-card">
        <div style="font-weight:750;font-size:0.92em;margin-bottom:4px;">Phone Storage &amp; Backups</div>
        <div class="setting-item" id="rowToggleRetention">
          <div>
            <div class="setting-title">Download retention</div>
            <div class="setting-sub">${
              state.retentionMode === "transfer-only"
                ? "Transfer only (saves phone space, 1-step install)"
                : "Keep downloads (reuse offline across pens)"
            }</div>
          </div>
          <span class="mini-badge" style="background:var(--m3-primary-container);color:var(--m3-on-primary-container);padding:4px 8px;">
            ${state.retentionMode === "transfer-only" ? "Transfer only" : "Keep"}
          </span>
        </div>

        <div style="margin-top:10px;font-size:0.82em;font-weight:700;color:var(--m3-muted);">
          Offline removal backups (${backupItems.length})
        </div>
        ${
          backupItems.length === 0
            ? `<div style="font-size:0.82em;color:var(--m3-muted);padding:8px 0;">No removal backups stored on phone.</div>`
            : backupItems
                .map(
                  (item) => `
              <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px 0;border-bottom:1px solid var(--m3-outline);">
                <div style="min-width:0;">
                  <div style="font-weight:660;font-size:0.88em;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">${escHtml(item.title)}</div>
                  <div style="font-size:0.75em;color:var(--m3-muted);">${item.sizeMb} MB · Offline ready</div>
                </div>
                <button class="m3-btn tonal sm" data-restore-backup="${item.id}">${t.restoreToPen}</button>
              </div>`
                )
                .join("")
        }
      </div>

      <!-- Custom Books, Catalogs & Appearance -->
      <div class="m3-card">
        <div class="setting-item" id="rowMoreCatalogLangs">
          <div>
            <div class="setting-title">🌍 Catalog languages</div>
            <div class="setting-sub">Active: ${escHtml(state.catalogLangs.join(", "))} · Independent of app language (${state.lang.toUpperCase()})</div>
          </div>
          <span>›</span>
        </div>
        <div class="setting-item" id="rowCustomGme">
          <div>
            <div class="setting-title">🧩 Install a custom .gme file</div>
            <div class="setting-sub">e.g. Moon Base or family read-aloud kits</div>
          </div>
          <span>›</span>
        </div>
        <div class="setting-item" data-nav-screen="guest-mode">
          <div>
            <div class="setting-title">🎉 Guest / Birthday Party Quick-Load</div>
            <div class="setting-sub">Concept: load a bundle on a friend's pen without saving a profile</div>
          </div>
          <span>›</span>
        </div>
        <div class="setting-item" id="rowThemeQuick">
          <div>
            <div class="setting-title">🎨 Appearance</div>
            <div class="setting-sub">Current: ${state.theme === "dark" ? "Dark Mode" : "Light Mode"} · Tap to switch</div>
          </div>
          <span>${state.theme === "dark" ? "🌙" : "☀️"}</span>
        </div>
      </div>
    `;
  }

  function renderGuestMode() {
    const bundleItems = CATALOG.filter((c) => ["moonbase", "hexenwald", "bauernhof", "lieder"].includes(c.id));
    const totalMb = state.guestBundle.reduce((sum, id) => sum + getTitle(id).sizeMb, 0);

    return `
      <div class="m3-top-bar">
        <div class="m3-top-left">
          <button class="m3-back-btn" data-nav-screen="pen-home" aria-label="Back">←</button>
          <h1 class="m3-screen-title">Guest Pen</h1>
        </div>
        <span class="mini-badge concept">Concept</span>
      </div>

      <div class="m3-card warm-hero">
        <div style="font-weight:780;font-size:1.05em;">🎉 Birthday Party Quick-Load</div>
        <div style="font-size:0.84em;margin-top:4px;line-height:1.4;">
          A visiting friend's pen is plugged in. No profile will be saved, and none of your guest's existing books will be modified or deleted.
        </div>
      </div>

      <div class="m3-card">
        <div style="font-weight:740;margin-bottom:6px;">Choose Party Bundle (${state.guestBundle.length} selected · ${totalMb} MB)</div>
        ${bundleItems
          .map(
            (item) => `
          <label class="check-row">
            <input type="checkbox" data-guest-item="${item.id}" ${state.guestBundle.includes(item.id) ? "checked" : ""} />
            <div class="row-thumb" style="width:40px;height:40px;">${coverFor(item)}</div>
            <div style="flex:1;min-width:0;">
              <div class="book-title">${escHtml(item.title)}</div>
              <div class="book-sub">${item.type} · ${item.sizeMb} MB</div>
            </div>
          </label>`
          )
          .join("")}
      </div>

      <button class="m3-btn warm-filled full" id="btnLoadGuestBundle" ${state.guestBundle.length === 0 ? "disabled" : ""}>
        🎉 Quick-Load ${state.guestBundle.length} titles to Guest Pen
      </button>
    `;
  }

  /* ========================================================================
     10. Phone Shell & Navigation Renderers
     ======================================================================== */
  function renderPhoneChrome() {
    const t = tr();
    const shell = $("phoneShell");
    shell.dataset.theme = state.theme;
    shell.dataset.font = state.font;
    $("statusUsbIcon").classList.toggle("hidden", !state.usbConnected);

    // Floating Transfer Pill
    const pill = $("floatingTransferBar");
    const active = state.transfers.active;
    if (active) {
      const queuedExtra = state.transfers.queue.length ? ` · +${state.transfers.queue.length} queued` : "";
      pill.innerHTML = `
        <div class="transfer-pill-left">
          <div class="transfer-pill-title">⬇ ${escHtml(active.label)} (${active.pct}%)</div>
          <div class="transfer-pill-sub">${escHtml(active.stage)}${queuedExtra}</div>
        </div>
        <span style="font-size:0.78em;font-weight:750;padding:4px 9px;border-radius:99px;background:rgba(255,255,255,0.16);">View</span>
      `;
      pill.classList.remove("hidden");
    } else {
      pill.classList.add("hidden");
    }

    // Bottom Navigation Bar (3 clean tabs)
    const pen = getPen();
    const pendingBadgeCount =
      pen.queued.filter((id) => !pen.installed.includes(id)).length +
      (state.tapPending && !pen.installed.includes("advent") ? 1 : 0);

    const activeTab =
      state.screen === "library" || state.screen === "title-detail"
        ? "library"
        : state.screen === "more"
        ? "more"
        : "pen";

    $("m3BottomNav").innerHTML = `
      <button class="nav-tab ${activeTab === "pen" ? "active" : ""}" data-nav-screen="pen-home">
        <span class="nav-pill-icon">
          <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 19l7-7 3 3-7 7-3-3z"/><path d="M18 13l-1.5-7.5L2 2l3.5 14.5L13 18l5-5z"/></svg>
          ${pendingBadgeCount > 0 ? `<span class="nav-dot-badge">${pendingBadgeCount}</span>` : ""}
        </span>
        <span>${t.tabPen}</span>
      </button>
      <button class="nav-tab ${activeTab === "library" ? "active" : ""}" data-nav-screen="library">
        <span class="nav-pill-icon">
          <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/></svg>
        </span>
        <span>${t.tabLibrary}</span>
      </button>
      <button class="nav-tab ${activeTab === "more" ? "active" : ""}" data-nav-screen="more">
        <span class="nav-pill-icon">
          <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09a1.65 1.65 0 0 0 1.51-1 1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33h.01a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82v.01a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg>
        </span>
        <span>${t.tabMore}</span>
      </button>
    `;

    // Quick Screen Jump Pills
    const jumps = [
      { id: "connect-wizard", label: "Connect Wizard" },
      { id: "pen-home", label: "Pen Home" },
      { id: "pen-storage", label: "Storage" },
      { id: "library", label: "Library" },
      { id: "title-detail", label: "Title Detail" },
      { id: "sync-review", label: "Sync Diff" },
      { id: "more", label: "More" },
      { id: "guest-mode", label: "Guest Party" },
    ];
    $("screenJumpBar").innerHTML = jumps
      .map(
        (j) =>
          `<button class="jump-pill ${state.screen === j.id ? "active" : ""}" data-nav-screen="${j.id}">${
            j.label
          }</button>`
      )
      .join("");

    // Note Context Tag
    const jumpLabel = (jumps.find((j) => j.id === state.screen) || { label: state.screen }).label;
    $("noteContextTag").textContent = `Context: ${jumpLabel} · ${state.theme === "dark" ? "Dark" : "Light"} · ${
      state.penCount === 1 ? "1 Pen" : "2 Pens"
    } · ${state.lang.toUpperCase()}`;
  }

  function renderPhone() {
    const vp = $("phoneViewport");
    const prevScroll = vp.scrollTop;
    let html = "";
    switch (state.screen) {
      case "connect-wizard":
        html = renderConnectWizard();
        break;
      case "pen-storage":
        html = renderPenStorage();
        break;
      case "library":
        html = renderLibrary();
        break;
      case "title-detail":
        html = renderTitleDetail();
        break;
      case "sync-review":
        html = renderSyncReview();
        break;
      case "more":
        html = renderMore();
        break;
      case "guest-mode":
        html = renderGuestMode();
        break;
      case "pen-home":
      default:
        html = renderPenHome();
        break;
    }
    vp.innerHTML = html;
    vp.scrollTop = prevScroll;
    bindPhoneEvents();
    renderPhoneChrome();
  }

  function bindPhoneEvents() {
    const vp = $("phoneViewport");

    vp.querySelectorAll("[data-wizard-step]").forEach((el) => {
      el.onclick = () => {
        state.wizardStep = Number(el.dataset.wizardStep);
        renderPhone();
      };
    });

    vp.querySelectorAll("[data-nav-screen]").forEach((el) => {
      el.onclick = () => {
        state.screen = el.dataset.navScreen;
        $("phoneViewport").scrollTop = 0;
        renderAll();
      };
    });

    vp.querySelectorAll("[data-open-title]").forEach((el) => {
      el.onclick = () => {
        state.selectedTitleId = el.dataset.openTitle;
        state.selectedEditionIdx = 0;
        state.screen = "title-detail";
        $("phoneViewport").scrollTop = 0;
        renderAll();
      };
    });

    vp.querySelectorAll("[data-quick-install]").forEach((el) => {
      el.onclick = (e) => {
        e.stopPropagation();
        enqueueInstall(el.dataset.quickInstall);
      };
    });

    vp.querySelectorAll("[data-remove-title]").forEach((el) => {
      el.onclick = (e) => {
        e.stopPropagation();
        openRemoveBackupSheet(el.dataset.removeTitle);
      };
    });

    vp.querySelectorAll("[data-inst-sort]").forEach((el) => {
      el.onclick = () => {
        state.installedSort = el.dataset.instSort;
        renderPhone();
      };
    });

    vp.querySelectorAll("[data-lib-filter]").forEach((el) => {
      el.onclick = () => {
        state.libraryFilter = el.dataset.libFilter;
        renderPhone();
      };
    });

    const instSearch = $("installedSearchInput");
    if (instSearch) {
      instSearch.oninput = (e) => {
        state.installedQuery = e.target.value;
        renderPhone();
        const fresh = $("installedSearchInput");
        if (fresh) {
          fresh.focus();
          fresh.setSelectionRange(fresh.value.length, fresh.value.length);
        }
      };
    }

    const libSearch = $("librarySearchInput");
    if (libSearch) {
      libSearch.oninput = (e) => {
        state.libraryQuery = e.target.value;
        renderPhone();
        const fresh = $("librarySearchInput");
        if (fresh) {
          fresh.focus();
          fresh.setSelectionRange(fresh.value.length, fresh.value.length);
        }
      };
    }

    const btnToggleLibView = $("btnToggleLibView");
    if (btnToggleLibView) {
      btnToggleLibView.onclick = () => {
        state.libraryView = state.libraryView === "grid" ? "list" : "grid";
        renderPhone();
      };
    }

    const btnOpenCatalogLangs = $("btnOpenCatalogLangs");
    if (btnOpenCatalogLangs) btnOpenCatalogLangs.onclick = openCatalogLangsSheet;

    const rowMoreCatalogLangs = $("rowMoreCatalogLangs");
    if (rowMoreCatalogLangs) rowMoreCatalogLangs.onclick = openCatalogLangsSheet;

    const btnOpenRename = $("btnOpenRename");
    if (btnOpenRename) btnOpenRename.onclick = openRenameSheet;

    const btnOpenPenSwitcher = $("btnOpenPenSwitcher");
    if (btnOpenPenSwitcher) btnOpenPenSwitcher.onclick = openPenSwitcherSheet;

    const btnInstallAllQueued = $("btnInstallAllQueued");
    if (btnInstallAllQueued) {
      btnInstallAllQueued.onclick = () => {
        const pen = getPen();
        const ids = pen.queued.filter((id) => !pen.installed.includes(id));
        ids.forEach((id) => enqueueInstall(id, pen.id));
      };
    }

    const chkAutoTap = $("chkAutoTap");
    if (chkAutoTap) {
      chkAutoTap.onchange = (e) => {
        getPen().autoInstallTapped = e.target.checked;
        showSnackbar(
          e.target.checked
            ? `Saved: auto-load tapped titles for ${getPen().name}`
            : "Auto-load tapped titles turned off"
        );
      };
    }

    const btnDismissTap = $("btnDismissTap");
    if (btnDismissTap) {
      btnDismissTap.onclick = () => {
        state.tapPending = false;
        showSnackbar("Kept request dismissed for now");
        renderAll();
      };
    }

    const btnInstallTapped = $("btnInstallTapped");
    if (btnInstallTapped) {
      btnInstallTapped.onclick = () => enqueueInstall("advent");
    }

    const btnPutOnPen = $("btnPutOnPen");
    if (btnPutOnPen) btnPutOnPen.onclick = () => enqueueInstall(state.selectedTitleId);

    const btnQueueForPen = $("btnQueueForPen");
    if (btnQueueForPen) btnQueueForPen.onclick = () => enqueueInstall(state.selectedTitleId);

    const btnUnqueueTitle = $("btnUnqueueTitle");
    if (btnUnqueueTitle) {
      btnUnqueueTitle.onclick = () => {
        const pen = getPen();
        pen.queued = pen.queued.filter((id) => id !== state.selectedTitleId);
        showSnackbar("Removed from queue");
        renderAll();
      };
    }

    const btnInlineCancel = $("btnInlineCancel");
    if (btnInlineCancel) btnInlineCancel.onclick = cancelActiveTransfer;

    const btnOpenFileDetails = $("btnOpenFileDetails");
    if (btnOpenFileDetails) btnOpenFileDetails.onclick = () => openFileDetailsSheet(state.selectedTitleId);
    const btnOpenFileDetails2 = $("btnOpenFileDetails2");
    if (btnOpenFileDetails2) btnOpenFileDetails2.onclick = () => openFileDetailsSheet(state.selectedTitleId);

    const btnOpenPhoneCopies = $("btnOpenPhoneCopies");
    if (btnOpenPhoneCopies) btnOpenPhoneCopies.onclick = () => openPhoneCopiesSheet(state.selectedTitleId);

    const btnOpenEditions = $("btnOpenEditions");
    if (btnOpenEditions) btnOpenEditions.onclick = () => openEditionSheet(state.selectedTitleId);

    const btnOpenCustomPhoto = $("btnOpenCustomPhoto");
    if (btnOpenCustomPhoto) btnOpenCustomPhoto.onclick = openCustomPhotoSheet;

    // Multi-pen checkboxes on Title Detail
    const chkAllPens = $("chkAllPens");
    if (chkAllPens) {
      chkAllPens.onchange = (e) => {
        const checked = e.target.checked;
        state.pens.forEach((p) => {
          if (p.installed.includes(state.selectedTitleId)) return;
          if (checked) {
            if (!p.queued.includes(state.selectedTitleId)) p.queued.push(state.selectedTitleId);
          } else {
            p.queued = p.queued.filter((id) => id !== state.selectedTitleId);
          }
        });
        renderAll();
      };
    }
    vp.querySelectorAll("[data-toggle-pen-item]").forEach((cb) => {
      cb.onchange = (e) => {
        const p = getPen(cb.dataset.togglePenItem);
        if (e.target.checked) {
          if (!p.queued.includes(state.selectedTitleId)) p.queued.push(state.selectedTitleId);
        } else {
          p.queued = p.queued.filter((id) => id !== state.selectedTitleId);
        }
        renderAll();
      };
    });

    const btnApplySync = $("btnApplySync");
    if (btnApplySync) {
      btnApplySync.onclick = () => {
        const pen = getPen();
        const ids = pen.queued.filter((id) => !pen.installed.includes(id));
        ids.forEach((id) => enqueueInstall(id, pen.id));
      };
    }

    // More / Settings controls
    const rowAutoQ = $("rowToggleAutoQueue");
    if (rowAutoQ) {
      rowAutoQ.onclick = () => {
        const p = getPen();
        p.autoInstallQueued = !p.autoInstallQueued;
        showSnackbar(p.autoInstallQueued ? "Auto-install on connect ON" : "Auto-install on connect OFF");
        renderPhone();
      };
    }
    const rowAutoTap = $("rowToggleAutoTap");
    if (rowAutoTap) {
      rowAutoTap.onclick = () => {
        const p = getPen();
        p.autoInstallTapped = !p.autoInstallTapped;
        showSnackbar(p.autoInstallTapped ? "Auto-load tapped books ON" : "Auto-load tapped books OFF");
        renderPhone();
      };
    }
    const rowRet = $("rowToggleRetention");
    if (rowRet) {
      rowRet.onclick = () => {
        state.retentionMode = state.retentionMode === "transfer-only" ? "keep" : "transfer-only";
        showSnackbar(
          state.retentionMode === "transfer-only"
            ? "Retention: Transfer only (no extra phone copy)"
            : "Retention: Keep phone copies for reuse"
        );
        renderPhone();
      };
    }
    const rowCustomGme = $("rowCustomGme");
    if (rowCustomGme) {
      rowCustomGme.onclick = () => {
        state.selectedTitleId = "moonbase";
        state.screen = "title-detail";
        renderAll();
      };
    }
    const rowThemeQuick = $("rowThemeQuick");
    if (rowThemeQuick) {
      rowThemeQuick.onclick = () => {
        state.theme = state.theme === "dark" ? "light" : "dark";
        renderAll();
      };
    }
    vp.querySelectorAll("[data-restore-backup]").forEach((btn) => {
      btn.onclick = () => enqueueInstall(btn.dataset.restoreBackup);
    });

    // Guest Mode
    vp.querySelectorAll("[data-guest-item]").forEach((cb) => {
      cb.onchange = (e) => {
        const id = cb.dataset.guestItem;
        if (e.target.checked) {
          if (!state.guestBundle.includes(id)) state.guestBundle.push(id);
        } else {
          state.guestBundle = state.guestBundle.filter((x) => x !== id);
        }
        renderPhone();
      };
    });
    const btnLoadGuest = $("btnLoadGuestBundle");
    if (btnLoadGuest) {
      btnLoadGuest.onclick = () => {
        state.guestBundle.forEach((id) => enqueueInstall(id, "guest", `Guest: ${getTitle(id).title}`));
      };
    }
  }

  /* ========================================================================
     11. Studio Chrome: State Bar, Story Rail & Feedback Panel
     ======================================================================== */
  function renderStateBar() {
    document.querySelectorAll("[data-set-theme]").forEach((b) => {
      b.classList.toggle("active", b.dataset.setTheme === state.theme);
    });
    document.querySelectorAll("[data-set-pens]").forEach((b) => {
      b.classList.toggle("active", Number(b.dataset.setPens) === state.penCount);
    });
    document.querySelectorAll("[data-set-lang]").forEach((b) => {
      b.classList.toggle("active", b.dataset.setLang === state.lang);
    });

    const usbBtn = $("btnToggleUsb");
    usbBtn.textContent = state.usbConnected ? "🔌 Connected" : "🔌 Disconnected";
    usbBtn.classList.toggle("on", state.usbConnected);

    const tapBtn = $("btnToggleTap");
    tapBtn.textContent = state.tapPending ? "✨ Tap Detected!" : "✨ Simulate Tap";
    tapBtn.classList.toggle("warm-on", state.tapPending);

    const fontBtn = $("btnToggleFont");
    fontBtn.textContent = state.font === "large" ? "Aa Large" : "Aa Normal";
    fontBtn.classList.toggle("on", state.font === "large");
  }

  function renderStoryRail() {
    let lastGroup = null;
    const html = STORIES.map((st) => {
      const groupHeading =
        st.group !== lastGroup ? `<div class="story-group-label">${escHtml(st.group)}</div>` : "";
      lastGroup = st.group;
      const noteCount = state.feedback.notes.filter((n) => n.storyId === st.id).length;
      const decAnswered = st.decisions.filter((d) => state.feedback.decisions[d.id]).length;
      return `
        ${groupHeading}
        <button class="story-item ${st.id === state.activeStoryId ? "active" : ""}" data-select-story="${st.id}">
          <span class="story-num">${st.num}</span>
          <div class="story-item-body">
            <div class="story-item-title">${escHtml(st.title)}</div>
            <div class="story-item-sub">${escHtml(st.subtitle)}</div>
            <div class="story-badges">
              ${st.isConcept ? `<span class="mini-badge concept">Concept</span>` : ""}
              ${decAnswered > 0 ? `<span class="mini-badge">✓ ${decAnswered}/${st.decisions.length}</span>` : ""}
              ${noteCount > 0 ? `<span class="mini-badge has-notes">💬 ${noteCount}</span>` : ""}
            </div>
          </div>
        </button>`;
    }).join("");

    $("storyList").innerHTML = html;
    $("storyList")
      .querySelectorAll("[data-select-story]")
      .forEach((btn) => {
        btn.onclick = () => {
          selectStory(btn.dataset.selectStory);
          $("storyRail").classList.remove("open");
        };
      });
  }

  function renderFeedbackPanel() {
    const idx = STORIES.findIndex((s) => s.id === state.activeStoryId);
    const story = STORIES[idx] || STORIES[0];

    $("panelStoryKicker").textContent = `STORY ${story.num} OF ${STORIES.length} · ${story.group.toUpperCase()}`;
    $("panelStoryTitle").textContent = story.title;
    $("panelStorySummary").textContent = story.summary;
    $("panelBeforeAfter").innerHTML = `
      <div class="diff-pill before"><strong>Before (v0.2.2):</strong> ${escHtml(story.before)}</div>
      <div class="diff-pill after"><strong>Proposed (M2/M3):</strong> ${escHtml(story.after)}</div>
    `;
    $("panelTryIt").innerHTML = `<strong>👆 Try it in the phone:</strong> ${escHtml(story.tryIt)}`;

    // Decisions
    $("panelDecisions").innerHTML = story.decisions
      .map((d) => {
        const chosen = state.feedback.decisions[d.id] || "";
        return `
          <div class="decision-block">
            <div class="decision-q">${escHtml(d.question)}</div>
            <div class="decision-opts">
              ${d.options
                .map(
                  (opt) => `
                <label class="decision-opt ${chosen === opt ? "chosen" : ""}">
                  <input type="radio" name="${d.id}" value="${escHtml(opt)}" ${chosen === opt ? "checked" : ""} data-decision-id="${d.id}" />
                  <span>${escHtml(opt)}</span>
                </label>`
                )
                .join("")}
            </div>
          </div>`;
      })
      .join("");

    $("panelDecisions")
      .querySelectorAll("[data-decision-id]")
      .forEach((inp) => {
        inp.onchange = () => {
          state.feedback.decisions[inp.dataset.decisionId] = inp.value;
          saveFeedback();
          renderFeedbackPanel();
          renderStoryRail();
        };
      });

    // Notes for this story
    const notes = state.feedback.notes.filter((n) => n.storyId === story.id);
    $("storyNotesCount").textContent = `${notes.length} ${notes.length === 1 ? "note" : "notes"}`;

    const sentimentMap = {
      love: "❤️ Love it",
      tweak: "✏️ Tweak",
      question: "❓ Question",
      concern: "⚠️ Concern",
    };

    $("storyNotesList").innerHTML =
      notes.length === 0
        ? `<div style="font-size:12px;color:var(--studio-muted);text-align:center;padding:8px 0;">No notes on this story yet.</div>`
        : notes
            .map(
              (n) => `
          <div class="note-card">
            <div class="note-card-top">
              <span><span class="note-author">${escHtml(n.reviewer)}</span> · ${sentimentMap[n.sentiment] || n.sentiment}</span>
              <button class="note-delete" data-del-note="${n.id}" title="Delete note">✕</button>
            </div>
            <p class="note-text">${escHtml(n.text)}</p>
            <div class="note-ctx">${escHtml(n.context)} · ${escHtml(n.time)}</div>
          </div>`
            )
            .join("");

    $("storyNotesList")
      .querySelectorAll("[data-del-note]")
      .forEach((btn) => {
        btn.onclick = () => {
          state.feedback.notes = state.feedback.notes.filter((n) => n.id !== btn.dataset.delNote);
          saveFeedback();
          renderFeedbackPanel();
          renderStoryRail();
        };
      });

    $("btnPrevStory").disabled = idx <= 0;
    $("btnNextStory").disabled = idx >= STORIES.length - 1;
    updateFeedbackCounts();
  }

  function updateFeedbackCounts() {
    const total =
      Object.keys(state.feedback.decisions).length + state.feedback.notes.length;
    $("exportCountPill").textContent = String(total);
    $("mobileNoteCount").textContent = String(state.feedback.notes.length);
  }

  function selectStory(storyId) {
    const story = STORIES.find((s) => s.id === storyId);
    if (!story) return;
    state.activeStoryId = story.id;
    closeSheet();
    story.preset(state);
    $("phoneViewport").scrollTop = 0;
    renderAll();
  }

  /* ========================================================================
     12. Export Feedback Markdown
     ======================================================================== */
  function buildFeedbackMarkdown() {
    const dateStr = new Date().toISOString().slice(0, 10);
    const lines = [
      `# Pen Library M2 Wireframe Review Feedback (${dateStr})`,
      "",
      `Generated from \`mocks/index.html\`.`,
      "",
    ];

    STORIES.forEach((st) => {
      const answered = st.decisions.filter((d) => state.feedback.decisions[d.id]);
      const notes = state.feedback.notes.filter((n) => n.storyId === st.id);
      if (answered.length === 0 && notes.length === 0) return;

      lines.push(`## Story ${st.num}: ${st.title}`);
      if (answered.length > 0) {
        lines.push("", "### Decisions");
        answered.forEach((d) => {
          lines.push(`- **${d.question}** → ${state.feedback.decisions[d.id]}`);
        });
      }
      if (notes.length > 0) {
        lines.push("", "### Notes");
        notes.forEach((n) => {
          lines.push(`- **[${n.reviewer} · ${n.sentiment}]** ${n.text} _(${n.context})_`);
        });
      }
      lines.push("");
    });

    if (lines.length <= 4) {
      lines.push(
        "_No decisions or notes recorded yet. Walk through the stories, pick your preferred options, and add notes as you go!_"
      );
    }
    return lines.join("\n");
  }

  function renderAll() {
    renderStateBar();
    renderStoryRail();
    renderPhone();
    renderFeedbackPanel();
  }

  /* ========================================================================
     13. Global Event Listeners & Boot
     ======================================================================== */
  function initListeners() {
    // State Bar
    document.querySelectorAll("[data-set-theme]").forEach((btn) => {
      btn.onclick = () => {
        state.theme = btn.dataset.setTheme;
        renderAll();
      };
    });

    document.querySelectorAll("[data-set-pens]").forEach((btn) => {
      btn.onclick = () => {
        state.penCount = Number(btn.dataset.setPens);
        if (state.penCount === 1) state.activePenId = "pen-1";
        renderAll();
      };
    });

    document.querySelectorAll("[data-set-lang]").forEach((btn) => {
      btn.onclick = () => {
        state.lang = btn.dataset.setLang;
        renderAll();
      };
    });

    $("btnToggleUsb").onclick = () => {
      state.usbConnected = !state.usbConnected;
      if (state.usbConnected) {
        handleUsbConnectedTransition();
      }
      renderAll();
    };

    $("btnToggleTap").onclick = () => {
      state.tapPending = !state.tapPending;
      if (state.tapPending) {
        const pen = getPen();
        pen.installed = pen.installed.filter((id) => id !== "advent");
        state.usbConnected = true;
        state.screen = "pen-home";
      }
      renderAll();
    };

    $("btnToggleFont").onclick = () => {
      state.font = state.font === "large" ? "normal" : "large";
      renderAll();
    };

    // Bottom Nav + Jump Bar delegation
    $("m3BottomNav").onclick = (e) => {
      const btn = e.target.closest("[data-nav-screen]");
      if (!btn) return;
      state.screen = btn.dataset.navScreen;
      $("phoneViewport").scrollTop = 0;
      renderAll();
    };

    $("screenJumpBar").onclick = (e) => {
      const btn = e.target.closest("[data-nav-screen]");
      if (!btn) return;
      state.screen = btn.dataset.navScreen;
      $("phoneViewport").scrollTop = 0;
      renderAll();
    };

    // Floating Transfer Pill
    $("floatingTransferBar").onclick = openTransferQueueSheet;

    // Sheet Backdrop Close
    $("sheetBackdrop").onclick = (e) => {
      if (e.target === $("sheetBackdrop") || e.target.closest("[data-close-sheet]")) {
        closeSheet();
      }
    };

    // Reviewer Chips
    $("reviewerChips").onclick = (e) => {
      const btn = e.target.closest("[data-reviewer]");
      if (!btn) return;
      state.reviewer = btn.dataset.reviewer;
      $("reviewerChips")
        .querySelectorAll(".mini-chip")
        .forEach((c) => c.classList.toggle("active", c === btn));
    };

    // Add Note Form
    $("noteForm").onsubmit = (e) => {
      e.preventDefault();
      const text = ($("noteInput").value || "").trim();
      if (!text) return;
      state.feedback.notes.unshift({
        id: `n-${Date.now()}`,
        storyId: state.activeStoryId,
        reviewer: state.reviewer,
        sentiment: $("noteSentiment").value,
        text,
        context: $("noteContextTag").textContent.replace(/^Context:\s*/, ""),
        time: new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }),
      });
      $("noteInput").value = "";
      saveFeedback();
      renderFeedbackPanel();
      renderStoryRail();
    };

    // Prev / Next Story
    $("btnPrevStory").onclick = () => {
      const idx = STORIES.findIndex((s) => s.id === state.activeStoryId);
      if (idx > 0) selectStory(STORIES[idx - 1].id);
    };
    $("btnNextStory").onclick = () => {
      const idx = STORIES.findIndex((s) => s.id === state.activeStoryId);
      if (idx < STORIES.length - 1) selectStory(STORIES[idx + 1].id);
    };

    // Focus Mode & Mobile Drawers
    $("btnFocusMode").onclick = () => {
      state.focusMode = !state.focusMode;
      $("studioApp").classList.toggle("focus-mode", state.focusMode);
      $("focusModeLabel").textContent = state.focusMode ? "Show Panels" : "Phone Focus";
    };
    $("btnToggleStories").onclick = () => {
      $("feedbackPane").classList.remove("open");
      $("storyRail").classList.toggle("open");
    };
    $("btnCloseStories").onclick = () => $("storyRail").classList.remove("open");
    $("btnToggleNotes").onclick = () => {
      $("storyRail").classList.remove("open");
      $("feedbackPane").classList.toggle("open");
    };
    $("btnCloseNotes").onclick = () => $("feedbackPane").classList.remove("open");

    // Export Modal
    $("btnOpenExport").onclick = () => {
      $("exportPreview").textContent = buildFeedbackMarkdown();
      $("exportModal").classList.remove("hidden");
    };
    $("btnCloseExport").onclick = () => $("exportModal").classList.add("hidden");
    $("exportModal").onclick = (e) => {
      if (e.target === $("exportModal")) $("exportModal").classList.add("hidden");
    };
    $("btnCopyFeedback").onclick = async () => {
      const md = buildFeedbackMarkdown();
      try {
        await navigator.clipboard.writeText(md);
        $("btnCopyFeedback").textContent = "✓ Copied!";
        setTimeout(() => ($("btnCopyFeedback").textContent = "📋 Copy Markdown"), 1800);
      } catch (_) {
        showSnackbar("Select and copy from the preview box");
      }
    };
    $("btnDownloadFeedback").onclick = () => {
      const md = buildFeedbackMarkdown();
      const blob = new Blob([md], { type: "text/markdown;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `pen-library-m2-feedback-${new Date().toISOString().slice(0, 10)}.md`;
      a.click();
      URL.revokeObjectURL(url);
    };
    $("btnClearFeedback").onclick = () => {
      if (confirm("Clear all saved decisions and feedback notes in this browser?")) {
        state.feedback = { decisions: {}, notes: [] };
        saveFeedback();
        $("exportPreview").textContent = buildFeedbackMarkdown();
        renderAll();
      }
    };
  }

  initListeners();
  selectStory("story-1");
})();
