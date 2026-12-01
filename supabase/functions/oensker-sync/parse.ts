// Deler en fritekst-række fra det gamle regneark "ønskebrønden" op i opslag (ét opslag = én ting, én periode).
// Bruges af edge function oensker-sync. Rækker, der ikke kan forstås sikkert, får review=true og originalteksten i bemærkningen.
export type Opslag = { kind: string; year: number; week_from?: number | null; week_to?: number | null; apartments?: number | null; points?: number | null; swap_from?: number | null; swap_to?: number | null; swap_apt?: string | null; note?: string | null; review?: boolean };

const NUMWORD: Record<string, number> = { en: 1, et: 1, én: 1, to: 2, tre: 3, fire: 4, fem: 5 };
const MONTH_WEEKS: Record<string, [number, number]> = { januar: [1, 4], februar: [5, 8], marts: [9, 13], april: [14, 17], maj: [18, 22], juni: [23, 26], juli: [27, 30], august: [31, 35], september: [36, 39], oktober: [40, 43], november: [44, 48], december: [49, 52] };

function clean(s: string) { return s.replace(/\s+/g, " ").trim(); }

// "29 + 30", "43 og 44", "43+44" → [[29,30]]; "19 og 43" → [[19],[43]]; "41 eller 42" → [[41],[42]] (eller = to opslag)
function weekGroups(s: string): number[][] {
  const out: number[][] = [];
  const re = /(\d{1,2})((?:\s*(?:\+|og|-|–)\s*\d{1,2})*)/g; let m;
  while ((m = re.exec(s))) {
    const nums = [m[1], ...(m[2].match(/\d{1,2}/g) || [])].map(Number).filter((n) => n >= 1 && n <= 53);
    let cur: number[] = [];
    for (const n of nums) { if (cur.length && n === cur[cur.length - 1] + 1) cur.push(n); else { if (cur.length) out.push(cur); cur = [n]; } }
    if (cur.length) out.push(cur);
  }
  return out;
}

export function parseRow(text0: string, year: number): Opslag[] {
  const text = clean(text0);
  const t = text.toLowerCase();
  if (!t) return [];
  const yr = (t.match(/\b(20\d\d)\b/) || [])[1]; const y = yr ? +yr : year;
  const res: Opslag[] = [];

  // Point
  const pm = t.match(/(\d+)\s*(?:p\b|p\.|point)/) || t.match(/point\s*[-–:]\s*(\d+)/);
  const isPoint = /point/.test(t) || /\d+\s*p\.?\b/.test(t);
  const sell = /sælge|sælger|salg/.test(t), buy = /købe|køb\b|køb af/.test(t);
  if (isPoint && sell) res.push({ kind: "saelger_point", year: y, points: pm ? +pm[1] : null, review: !pm });
  if (isPoint && buy && !sell) {
    // "lejlighed i uge 44 (samt køb af point dertil)" → køb af point uden antal
    res.push({ kind: "koeber_point", year: y, points: pm ? +pm[1] : null, review: !pm, note: pm ? null : "Antal point står ikke i regnearket" });
  }

  // Frigive uge X → sælger uge
  const fm = t.match(/frigive\s+uge\s+(\d{1,2})/);
  if (fm) res.push({ kind: "saelger_uge", year: y, week_from: +fm[1], week_to: +fm[1], apartments: 1 });

  // Lejlighed/uger ønskes
  const wantsWeeks = !fm && /uge|uger|lejl|november|oktober|december|januar|februar|marts|april|maj|juni|juli|august|september/.test(t) && !(isPoint && !/uge|lejl/.test(t));
  if (wantsWeeks) {
    let main = t.replace(/\(samt køb af point dertil\)/, "");
    // Byttedel: "evt. bytte med 101 i uge 21 og 22 eller 45+46" / "kan evt,bytte med 23"
    let swap: Opslag | null = null; let swapNote = "";
    const bi = main.search(/(evt\.?,?\s*)?bytte/);
    if (bi >= 0) {
      let sw = main.slice(bi); main = main.slice(0, bi);
      const also = sw.search(/og ønsker også|ønsker også/);
      if (also >= 0) { main += " " + sw.slice(also); sw = sw.slice(0, also); }
      const apt = (sw.match(/med\s+(\d{3})\b/) || [])[1] || null;
      const sw2 = sw.replace(/med\s+\d{3}\b/, "");
      const g = weekGroups(sw2.replace(/^.*?bytte/, ""));
      if (g.length) {
        swap = { kind: "", year: y, swap_from: g[0][0], swap_to: g[0][g[0].length - 1], swap_apt: apt };
        if (g.length > 1) swapNote = "Kan også bytte: " + g.slice(1).map((x) => "uge " + (x.length > 1 ? x[0] + "–" + x[x.length - 1] : x[0])).join(", ");
      }
    }
    // "… og ønsker også uge 46" er et selvstændigt ønske uden bytte
    const oi = main.search(/(?:og\s+)?ønsker også/);
    const extra = oi >= 0 ? main.slice(oi) : ""; if (oi >= 0) main = main.slice(0, oi);
    // Del op i stykker med hvert sit antal: "2 lejl i uge 30 og 1 lejl i uge 31", "3 lejlieder i uge 42 samt en lejlihed i uge 43 og evt 44"
    const parts = main.split(/\s(?:samt|og)\s(?=(?:\d+|en|et|én|to|tre|fire|fem)\s+lejl)/).map((x) => ({ x, sw: true }));
    if (extra) parts.push({ x: extra, sw: false });
    for (const { x: part, sw: useSwap } of parts) {
      const am = part.match(/(\d+|en|et|én|to|tre|fire|fem)\s+lejl/);
      const apts = am ? (NUMWORD[am[1]] || +am[1]) : 1;
      // "evt. 44" / "(og evt. 44)" → bemærkning, ikke egen periode
      let p = part; const evt: number[][] = [];
      p = p.replace(/\(?\s*(?:og\s+)?evt\.?\s+(?:også\s+)?(?:uge\s+)?(\d{1,2}(?:\s*(?:\+|og)\s*\d{1,2})*)\s*\)?/g, (_s, w) => { evt.push(...weekGroups(w)); return " "; });
      // "lejlighed 18 eller og 22" → "18 eller 22"
      p = p.replace(/eller og/g, "eller");
      // fjern antal-lejligheder-tal, så de ikke læses som uger
      p = p.replace(/(\d+)\s+lejl\w*/g, "lejl");
      const mo = Object.keys(MONTH_WEEKS).find((k) => p.includes(k));
      let groups = weekGroups(p.replace(/\b20\d\d\b/, ""));
      let note: string | null = null;
      if (!groups.length && mo) { groups = [[MONTH_WEEKS[mo][0], MONTH_WEEKS[mo][1]]]; note = "Ønsker " + mo + " (uger anslået)"; }
      if (!groups.length) continue;
      const orN = /eller/.test(p) && groups.length > 1;
      groups.forEach((g, i) => {
        const o: Opslag = { kind: "soeger", year: y, week_from: g[0], week_to: g[g.length - 1], apartments: apts, note };
        if (orN) o.note = "Eller " + groups.filter((_x, j) => j !== i).map((x) => "uge " + (x.length > 1 ? x[0] + "–" + x[x.length - 1] : x[0])).join(", ");
        if (evt.length) o.note = [o.note, "Evt. også " + evt.map((x) => "uge " + (x.length > 1 ? x[0] + "–" + x[x.length - 1] : x[0])).join(", ")].filter(Boolean).join(" · ");
        if (swap && useSwap) { o.swap_from = swap.swap_from; o.swap_to = swap.swap_to; o.swap_apt = swap.swap_apt; if (swapNote) o.note = [o.note, swapNote].filter(Boolean).join(" · "); }
        if (mo) o.review = true;
        res.push(o);
      });
    }
  }
  if (!res.length) return [{ kind: "soeger", year: y, note: null, review: true }];
  return res;
}
