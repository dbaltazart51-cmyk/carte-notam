'use strict';
/* Lecture des SUP AIP (PDF du SIA) et des zones publiées.
   Règle générale : dans le doute, une zone est montrée comme pouvant être active. */

const norme = s => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase().replace(/[^A-Z0-9]/g, '');

/* ---------- Jours et heures ---------- */
const isoJour = d => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const jourPlus = (iso, n) => { const d = new Date(iso + 'T12:00'); d.setDate(d.getDate() + n); return isoJour(d); };
// Décalage de Paris par rapport à l'UTC, en minutes, au milieu du jour donné
function decalageParis(iso) {
  const h = +new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/Paris', hour: '2-digit', hourCycle: 'h23' }).format(new Date(iso + 'T12:00Z'));
  return (h - 12) * 60;
}
function ferie(iso) {
  const [a, m, j] = iso.split('-').map(Number);
  if (['1-1', '5-1', '5-8', '7-14', '8-15', '11-1', '11-11', '12-25'].includes(`${m}-${j}`)) return true;
  const g = a % 19, c = Math.floor(a / 100), h = (c - Math.floor(c / 4) - Math.floor((8 * c + 13) / 25) + 19 * g + 15) % 30;
  const i = h - Math.floor(h / 28) * (1 - Math.floor(29 / (h + 1)) * Math.floor((21 - g) / 11));
  const l = i - (a + Math.floor(a / 4) + i + 2 - c + Math.floor(c / 4)) % 7;
  const mp = 3 + Math.floor((l + 40) / 44), jp = l + 28 - 31 * Math.floor(mp / 4);
  const paques = `${a}-${String(mp).padStart(2, '0')}-${String(jp).padStart(2, '0')}`;
  return [1, 39, 50].some(n => jourPlus(paques, n) === iso);
}
const MOIS = ['janvier', 'f[ée]vrier', 'mars', 'avril', 'mai', 'juin', 'juillet', 'ao[uû]t', 'septembre', 'octobre', 'novembre', 'd[ée]cembre'];
const JOURS = ['dim', 'lun', 'mar', 'mer', 'jeu', 'ven', 'sam'];
const NOMJ = '(?:lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)';
const DATE = `(?:${NOMJ}\\s+)?(\\d{1,2})(?:er)?\\s+(${MOIS.join('|')})(?:\\s+(20\\d\\d))?(?:\\s+à\\s+(\\d{2})[h:]?(\\d{2}))?`;
const RE_PERIODE = new RegExp(`\\bdu\\s+${DATE}\\s+au\\s+${DATE}`, 'i');
const RE_LE = new RegExp(`\\ble\\s+${DATE}`, 'i');
function iso(j, m, a) {
  const k = MOIS.findIndex(x => new RegExp(`^${x}$`, 'i').test(m)) + 1;
  return `${a}-${String(k).padStart(2, '0')}-${String(j).padStart(2, '0')}`;
}
function lirePeriode(t) {
  let m = t.match(RE_PERIODE);
  if (m && m[8]) {
    const fin = iso(m[6], m[7], m[8]);
    let deb = iso(m[1], m[2], m[3] || m[8]);
    if (!m[3] && deb > fin) deb = iso(m[1], m[2], m[8] - 1);
    return { deb, fin, h1: m[4] ? +m[4] * 60 + +m[5] : 0, h2: m[9] ? +m[9] * 60 + +m[10] : 1440, txt: m[0] };
  }
  m = t.match(RE_LE);
  if (m && m[3]) { const d = iso(m[1], m[2], m[3]); return { deb: d, fin: d, h1: 0, h2: 1440, txt: m[0] }; }
  return null;
}
const joursCites = t => new Set([...t.matchAll(/\b(lun|mar|mer|jeu|ven|sam|dim)(?:di|credi|dredi|edi|anche)?s?\b/gi)].map(m => JOURS.indexOf(m[1].toLowerCase())));
// Le jour convient-il aux restrictions du texte ? Ce qui n'est pas compris n'exclut jamais.
function jourOk(t, jour) {
  const j = new Date(jour + 'T12:00').getDay();
  const sauf = (t.match(/\bsauf\b([^.;(]*)/i) || [])[1] || '', hors = (t.match(/\bhors\b.*/i) || [''])[0];
  if (joursCites(sauf.split(/activable| - /i)[0]).has(j)) return false;
  if (ferie(jour) && (/f[ée]ri|\bJF\b/i.test(sauf) || /hors\s+(?:les\s+)?jours?\s+f[ée]ri/i.test(hors))) return false;
  if (ferie(jourPlus(jour, 1)) && /veilles?\s+de\s+jours?\s+f[ée]ri/i.test(hors + sauf)) return false;
  const seul = t.match(/uniquement\s+les?\s+([^.;(]*?)(?:\bhors\b|$)/i);
  if (seul) { const s = joursCites(seul[1]); if (s.size && !s.has(j)) return false; }
  const plage = t.split(/\bsauf\b/i)[0].match(/\b(lun|mar|mer|jeu|ven|sam|dim)[a-z]*\s*(?:\d{1,2}h\d{2}\s*)?(?:-|au|à)\s*(lun|mar|mer|jeu|ven|sam|dim)[a-z]*(?!\s*\d{1,2}\s+[a-zéû]{3})/i);
  if (plage) {
    const a = JOURS.indexOf(plage[1].toLowerCase()), b = JOURS.indexOf(plage[2].toLowerCase());
    if (a <= b ? j < a || j > b : j < a && j > b) return false;
  }
  return true;
}

const FIN_HORAIRES = /^\s*(INFORMATION|GESTIONNAIRE|STATUT|CONDITIONS|LIMITES|SERVICES|ORGANISME|ACTIVIT[ÉE]\s*$|DISPOSITION|Activit[ée]\s+r[ée]+\s?elle|Activation\s+r[ée]+\s?elle)/;
const ENTETE = /^#PAGE|^\s*(SUP AIP\b.*|Page \d+.*|.*©\s*SIA.*|FR|Date de publication.*)\s*$/;
// Lit la section des horaires et rend une fonction : nom de zone -> état dans la journée
function lireHoraires(texte, jour, ouvre, ferme) {
  const L = texte.split('\n'), d = L.findIndex(l => /DATES?\s+ET\s+HEURES?/i.test(l));
  const lignes = [];
  if (d >= 0) for (const l of L.slice(d + 1)) { if (FIN_HORAIRES.test(l)) break; if (!ENTETE.test(l) && l.trim()) lignes.push(l.trim().replace(/\s+/g, ' ')); }
  const section = lignes.join('\n');
  const ete = decalageParis(jour) === 120 && /(?:^|[^a-zà-ÿ])[ée]t[ée](?![a-zà-ÿ])[^\n]{0,8}[-–]\s*0?1/im.test(section) ? -60 : 0;

  const groupes = [{ nom: null, items: [] }], intro = [];
  let g = groupes[0], item = null;
  const nouvel = t => { item = [t]; g.items.push(item); };
  for (const l of lignes) {
    if (/^(TOUTES LES ZONES|(?:Z[RD]T|TRA|TMA|CTR|LF)[\s\/0-9A-Z-])/.test(l)) {
      const m = l.match(/^([^:]*?)\s*:\s*(.+)$/), direct = !m && l.match(/^(.*?)\s+(activables?\b.*)$/i);
      const p = m || direct;
      g = { nom: p ? p[1] : l, items: [] }; groupes.push(g); item = null;
      if (p && p[2]) nouvel(p[2]);
    } else if (/^[-♦•]|^(du|le|de|soit)\s/i.test(l) && !/^(du|de|le)\s+(jour|nuit)/i.test(l)) nouvel(l.replace(/^[-♦•]\s*/, ''));
    else if (item) item.push(l);
    else if (g.nom && !/^activable/i.test(l)) g.nom += ' ' + l;
    else if (g.nom) nouvel(l);
    else intro.push(l);
  }
  const avant = intro.join(' '), introActivable = /\bactivables?\b/i.test(avant) && !/compl[ée]ment/i.test(avant);

  function evaluer(items) {
    let ctx = null; const res = [];
    const T = items.map(i => i.join(' ')), P = T.map(lirePeriode);
    T.forEach((t, k) => {
      if (P[k]) ctx = P[k];
      const reste = P[k] ? t.replace(P[k].txt, ' ') : t;
      const parle = /\d{2}[h:]?\d{2}\b|H24|activable|tous|sauf|uniquement|lundi|\bSR\b|\bSS\b/i.test(reste);
      if (!P[k] && !parle) return;                                       // simple remarque
      if (P[k] && !parle && k + 1 < T.length && !P[k + 1]) return;       // la période s'applique aux lignes suivantes
      if (ctx && (jour < ctx.deb || jour > ctx.fin)) { res.push({ etat: 'non' }); return; }
      if (!jourOk(reste, jour)) { res.push({ etat: 'non' }); return; }
      let h = /\bdu\s+lundi\s+\d/i.test(reste) ? [] : [...reste.matchAll(/(\d{2})[h:]?(\d{2})\s*(?:à|et|-|–)\s*(\d{2})[h:]?(\d{2})/g)].map(m => [m[1] * 60 + +m[2], m[3] * 60 + +m[4]]).filter(x => x[0] <= 1440 && x[1] <= 1440);
      if (/\bSR\b|\bSS\b/.test(reste)) h = [];                          // lever ou coucher du soleil : toute la journée par prudence
      if (!h.length) h = [[ctx && ctx.deb === jour ? ctx.h1 : 0, ctx && ctx.fin === jour ? ctx.h2 : 1440]];
      else h = h.map(x => [x[0] + ete, x[1] + ete]);
      h = h.flatMap(x => x[1] < x[0] ? [[x[0], 1440], [0, x[1]]] : [x]).filter(x => x[0] < ferme && x[1] > ouvre);
      if (!h.length) { res.push({ etat: 'non' }); return; }
      const etat = /par\s+NOTAM/i.test(t) ? 'notam' : /activable|protocole|pr[ée]avis/i.test(t) || introActivable ? 'possible' : 'actif';
      res.push({ etat, heures: h });
    });
    // Remarque « activité annoncée par NOTAM » : elle vaut pour toutes les lignes du groupe
    if (T.some((t, k) => !P[k] && /activit[ée]\s+(?:annonc[ée]+\s+)?par\s+NOTAM/i.test(t))) res.forEach(x => { if (x.etat !== 'non') x.etat = 'notam'; });
    return res;
  }
  const FORCE = { actif: 4, possible: 3, notam: 2, non: 1 };
  const bilan = r => {
    if (!r.length) return null;
    const etat = r.map(x => x.etat).sort((a, b) => FORCE[b] - FORCE[a])[0];
    return { etat, heures: r.filter(x => x.etat === etat).flatMap(x => x.heures || []) };
  };
  const general = bilan(evaluer(groupes[0].items));
  return {
    texte: section,
    pour(nom) {
      const z = norme(nom).replace(/^(ZRTZDT|ZDTZRT|ZRT|ZDT)/, '');
      const r = groupes.slice(1).filter(x => {
        if (/^TOUTES LES ZONES/i.test(x.nom)) return true;
        return x.nom.split(/\s*\/\s*|\s+et\s+|,/i).some(p => { const n = norme(p).replace(/^(ZRT|ZDT)+/, ''); return n.length > 1 && z && (n === z || (n.length > 5 && z.length > 5 && (n.includes(z) || z.includes(n))) || (n.length <= 8 && /\d$|^(ALPHA|BRAVO|CHARLIE|DELTA)/.test(n) && z.endsWith(n))); });
      }).flatMap(x => evaluer(x.items));
      let b = bilan(r) || general;
      if (!b) b = /par\s+NOTAM/i.test(section) ? { etat: 'notam', heures: [] } : /\bactivables?\b/i.test(section) ? { etat: 'possible', heures: [] } : { etat: 'inconnu', heures: [] };
      return b;
    }
  };
}

/* ---------- Contours ---------- */
const Q2 = `["”″’'′]{0,2}`;
const COORD_SUP = new RegExp(`(\\d{2})\\s*°\\s*(\\d{2})\\s*['’′]\\s*(\\d{2}(?:[.,]\\d+)?)\\s*${Q2}\\s*([NS])[\\s,;–-]*(\\d{2,3})\\s*°\\s*(\\d{2})\\s*['’′]\\s*(\\d{2}(?:[.,]\\d+)?)\\s*${Q2}\\s*([EWO])`, 'g');
const nb = s => +String(s).replace(',', '.');
const enNM = (v, u) => /^k/i.test(u) ? nb(v) / 1.852 : /^n/i.test(u) ? nb(v) : nb(v) / 1852;
// Formes d'une cellule « limites latérales ». Rend { formes, note } ; formes vide si rien de sûr.
function formesSup(t) {
  const cs = [...t.matchAll(COORD_SUP)].map(m => ({
    p: [(+m[1] + m[2] / 60 + nb(m[3]) / 3600) * (m[4] === 'S' ? -1 : 1), (+m[5] + m[6] / 60 + nb(m[7]) / 3600) * (m[8] === 'E' ? 1 : -1)],
    i: m.index, fin: m.index + m[0].length
  }));
  const brut = (t.match(/\d{2}\s*°\s*\d{2}\s*['’′]\s*\d{2}(?:[.,]\d+)?[^NS\d]{0,6}[NS]/g) || []).length;
  let flou = brut !== cs.length;
  const formes = [];
  let pts = [];
  const clore = () => { if (pts.length >= 3) { formes.push({ type: 'poly', pts, suppose: flou || distNM(pts[0], pts[pts.length - 1]) > 0.05 || undefined }); } else if (pts.length) flou = true; pts = []; };
  for (let k = 0; k < cs.length; k++) {
    const a = t.slice(k ? cs[k - 1].fin : 0, cs[k].i).replace(/\s+/g, ' ');
    const r = a.match(/(\d+(?:[.,]\d+)?)\s*(NM|KM|M(?:[eè]tres?)?)\b[^°]*centr[ée]e?\s+sur/i);
    if (r && /a\s?rc\b/i.test(a) && pts.length && k + 1 < cs.length) {
      const c = cs[k].p, b = cs[k + 1].p, o = pts[pts.length - 1];
      const sens = /anti/i.test(a) ? false : /horaire/i.test(a) ? true : (cap(c, b) - cap(c, o) + 360) % 360 <= 180;
      pts.push(...arc(o, b, c, sens)); pts.push(b); k++;
    } else if (r && /cercle/i.test(a)) { clore(); formes.push({ type: 'cercle', c: cs[k].p, r: enNM(r[1], r[2]) }); continue; }
    else {
      if (/limite|c[ôo]te|fronti|rivage|suivant/i.test(a) && pts.length) flou = true; // tronçon non décrit par des points
      pts.push(cs[k].p);
    }
    if (pts.length > 3 && distNM(pts[0], pts[pts.length - 1]) < 0.05) { clore(); flou = brut !== cs.length; }
  }
  clore();
  return { formes, exclusion: /exclusion|exclu/i.test(t) };
}
const NIV = '(?:SFC|GND|FL\\s*\\d+|\\d[\\d ]*\\s*(?:ft|m)\\b\\s*(?:AMSL|ASFC|AGL)?)';
const RE_VERT = new RegExp(`(${NIV})\\s*/\\s*(${NIV}|UNL)`, 'i');
function lireZonesSup(texte) {
  let t = texte.split('\n').filter(l => !ENTETE.test(l)).join('\n');
  const i = t.search(/LIMITES\s+LAT[ÉE]RALES?\s+ET\s+VERTICALES?/i);
  if (i < 0 && !t.match(COORD_SUP)) return [];
  t = i >= 0 ? t.slice(i).replace(/^.*\n/, '') : t;
  const fin = t.search(/\n\s*(ORGANISME|DISPOSITION|INFORMATION DES|DATES ET HEURES|ACTIVIT[ÉE] *\n|GESTIONNAIRE|STATUT)/); // hors du tableau
  if (fin > 0) t = t.slice(0, fin);
  // Titres seuls sur leur ligne : « identique aux limites latérales de… » n'en est pas un
  const morceaux = t.split(/(?<=^|\n)[ \t]*(LIMITES\s+LAT[ÉE]RALES?(?=\s*:?[ \t]*(?:\n|$))|LIMITES\s+VERTICALES?)[ \t]*:?/i);
  const zones = [];
  const noms = s => s.replace(/\s*\n\s*/g, ' ').split(/\s{3,}/).map(x => x.trim()).filter(x => /[A-Z]/i.test(x));
  if (morceaux.length > 2) {
    let titre = noms(morceaux[0]), lat = [], vert = [];
    const poser = () => {
      if (titre.length < lat.length) titre = titre.flatMap(x => x.split(/\s+(?=(?:Z[RD]T|LF-D)\s)/)); // titres collés par la mise en page
      lat.forEach((l, k) => zones.push({ nom: titre.length === lat.length ? titre[k] : titre.length === 1 ? titre[0] : titre[k] || `Zone ${zones.length + 1}`, lat: l, vert: vert[k] || vert[vert.length - 1] || '' }));
      lat = []; vert = [];
    };
    for (let k = 1; k < morceaux.length; k += 2) {
      let c = morceaux[k + 1];
      if (/LAT/i.test(morceaux[k])) { if (vert.length) poser(); lat.push(c); }
      else {
        const m = c.match(RE_VERT);
        vert.push(m ? m[0] : c.trim().slice(0, 60));
        const suite = m ? c.slice(m.index + m[0].length) : '';
        const u = suite.search(/(?:^|\n)\s*(Z[RD]T|TMA|TRA|CTR|LF)/);
        if (u >= 0) { poser(); titre = noms(suite.slice(u)); }
      }
    }
    poser();
  } else {
    // Ancienne présentation, sans titres de colonnes : une zone par contour fermé
    const v = (t.match(RE_VERT) || [''])[0], parts = t.split(/(?=(?:^|\n)\s*Z[RD]T\s)/).filter(x => COORD_SUP.test(x) || (COORD_SUP.lastIndex = 0));
    COORD_SUP.lastIndex = 0;
    for (const p of parts) zones.push({ nom: p.trim().split(/\(|\d{2}\s*°/)[0].replace(/\s+/g, ' ').trim().slice(0, 60), lat: p, vert: (p.match(RE_VERT) || [v])[0] });
  }
  return zones.map(z => {
    const f = formesSup(z.lat), v = z.vert.match(RE_VERT);
    let ref = null;
    if (!f.formes.length) {
      const m = z.lat.match(/\bCTR\s+(?:de\s+|d['’])?([A-Za-zÀ-ÿ-]+)/), n = z.lat.match(/\bLF\s*-?\s*[RPD]\s*-?\s*\d+[A-Z0-9 ]{0,4}/);
      ref = m ? 'CTR ' + m[1] : n ? n[0] : null;
    }
    return { nom: z.nom.replace(/\(ERNIP[^)]*\)?/i, '').replace(/\s+/g, ' ').trim().replace(/[’‘]/g, "'"), formes: f.formes, exclusion: f.exclusion, ref, bas: v ? v[1].trim() : '', haut: v ? v[2].trim() : '' };
  });
}
function lireSup(texte, jour, ouvre, ferme) {
  const t = texte.replace(/\b(20\d) (\d)\b/g, '$1$2');
  const v = t.match(/En\s+vigueur\s*:?\s*([\s\S]{0,140})/i), periode = v && lirePeriode(v[1].replace(/\s+/g, ' '));
  const hor = lireHoraires(t, jour, ouvre, ferme);
  const valable = !periode || (jour >= periode.deb && jour <= periode.fin);
  return { periode, valable, horaires: hor.texte, zones: lireZonesSup(t).map(z => ({ ...z, ...(valable ? hor.pour(z.nom) : { etat: 'non', heures: [] }) })) };
}

/* ---------- Zones publiées (fichier OpenAir sia-vfr) ---------- */
function lireOpenAir(t) {
  const out = []; let z = null;
  for (const l of t.split(/\r?\n/)) {
    const k = l.slice(0, 2), v = l.slice(3).trim();
    if (k === 'AC') { z = { type: '', nom: '', pts: [] }; out.push(z); }
    else if (!z) continue;
    else if (k === 'AY') z.type = v;
    else if (k === 'AN') z.nom = v;
    else if (k === 'AL') z.bas = v;
    else if (k === 'AH') z.haut = v;
    else if (k === 'DP') { const m = v.match(/^([\d.]+) ([NS])\s+([\d.]+) ([EW])/); if (m) z.pts.push([m[1] * (m[2] === 'S' ? -1 : 1), m[3] * (m[4] === 'W' ? -1 : 1)]); }
  }
  for (const x of out) { const m = x.nom.match(/^([RPD]) ?(\d+) ?([A-Z]{1,3}\d{0,2}|\d)?(?= |$)/); if (m) { x.cle = m[1] + m[2]; x.suf = m[3] || ''; } }
  return out.filter(x => x.pts.length > 2);
}
// Zones publiées citées dans un texte : « LF-R203A/B/C », « LF-R 260 », « CTR Cognac »
function zonesCitees(texte, publiees) {
  let t = texte.toUpperCase().replace(/(?:EXCLUDING|EXCEPT|OUTSIDE)[^.:]*/g, ' ');
  const meme = t.match(/(?:SAME AS|IDENTI\w+)[\s\S]{0,90}/); if (meme) t = meme[0];
  const out = new Set(), ctr = t.match(/\bCTR\s+(?:DE\s+|D['’])?([A-ZÀ-Ý-]{4,})/);
  if (ctr) publiees.filter(z => z.type === 'CTR' && norme(z.nom).includes(norme(ctr[1]))).forEach(z => out.add(z));
  for (const m of t.matchAll(/\bLF\s*-?\s*([RPD])\s*-?\s*(\d+)\s?([A-Z]\d{0,2}(?:\s*\/\s*[A-Z]\d{0,2})*(?![A-Z]))?/g)) {
    const l = publiees.filter(z => z.cle === m[1] + m[2]), s = (m[3] || '').split(/\s*\/\s*/).filter(Boolean);
    const vu = s.length ? l.filter(z => s.some(x => z.suf === x || z.suf.startsWith(x) || (x.length === 1 && /^[A-Z]+$/.test(z.suf) && z.suf.includes(x)))) : l;
    vu.forEach(z => out.add(z));
  }
  return [...out];
}
