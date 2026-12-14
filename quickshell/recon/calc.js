.pragma library
// RECON calculator: a small recursive-descent evaluator (no eval) + currency conversion.
//
//   2+3*4 · (1+2)^3 · 15% * 200 · 7! · 10 mod 3 · sqrt(2) · ln(e) · max(1, 5, 3)
//   0xff + 0b1010 · 0x41 & 0x0f · 1 << 8 · ans * 2
//   50rb + 1,5jt · 2.5k
//   100 usd · 100 usd to idr · rp 50rb ke usd · $20 in eur · 1jt idr → jpy
//
// evaluate(text, ctx) → { ok, value, kind: "num"|"cur", from, to, amount, rate, error }

const CONST = { pi: Math.PI, "π": Math.PI, e: Math.E, tau: 2 * Math.PI };
const FN = {
    sqrt: Math.sqrt, cbrt: Math.cbrt, abs: Math.abs, round: Math.round, floor: Math.floor, ceil: Math.ceil,
    sin: Math.sin, cos: Math.cos, tan: Math.tan, asin: Math.asin, acos: Math.acos, atan: Math.atan,
    ln: Math.log, log: Math.log10, log2: Math.log2, exp: Math.exp,
    min: Math.min, max: Math.max, hypot: Math.hypot,
};
// Indonesian / English magnitude suffixes
const SUFFIX = { k: 1e3, rb: 1e3, ribu: 1e3, jt: 1e6, juta: 1e6, miliar: 1e9, milyar: 1e9, triliun: 1e12 };
const CUR_ALIAS = { "$": "USD", "€": "EUR", "£": "GBP", "¥": "JPY", "rp": "IDR", "₹": "INR", "₩": "KRW", "₿": "BTC" };
const CUR_SYMBOL = { USD: "$", EUR: "€", GBP: "£", JPY: "¥", IDR: "Rp", INR: "₹", KRW: "₩", SGD: "S$", MYR: "RM", AUD: "A$" };

function err(msg) { const e = new Error(msg); e.calc = true; return e; }

// "1.234.567,89" / "1,234,567.89" / "1,5" / "2.5" → number
function parseDecimal(s) {
    const dots = (s.match(/\./g) || []).length, commas = (s.match(/,/g) || []).length;
    if (dots && commas) {                                   // last one is the decimal mark
        const dec = s.lastIndexOf(".") > s.lastIndexOf(",") ? "." : ",";
        const grp = dec === "." ? "," : ".";
        return parseFloat(s.split(grp).join("").replace(dec, "."));
    }
    if (dots > 1) return parseFloat(s.split(".").join(""));
    if (commas > 1) return parseFloat(s.split(",").join(""));
    if (commas === 1) {
        const after = s.split(",")[1];
        return after.length === 3 ? parseFloat(s.replace(",", "")) : parseFloat(s.replace(",", "."));
    }
    return parseFloat(s);
}

function tokenize(src) {
    const t = [];
    let i = 0;
    while (i < src.length) {
        const c = src[i];
        if (/\s/.test(c)) { i++; continue; }
        let m;
        const rest = src.slice(i);
        if ((m = rest.match(/^0x[0-9a-f_]+/i))) { t.push({ t: "num", v: parseInt(m[0].slice(2).replace(/_/g, ""), 16) }); i += m[0].length; continue; }
        if ((m = rest.match(/^0b[01_]+/i)))     { t.push({ t: "num", v: parseInt(m[0].slice(2).replace(/_/g, ""), 2) }); i += m[0].length; continue; }
        if ((m = rest.match(/^0o[0-7_]+/i)))    { t.push({ t: "num", v: parseInt(m[0].slice(2).replace(/_/g, ""), 8) }); i += m[0].length; continue; }
        if ((m = rest.match(/^(\d[\d_]*(?:[.,]\d+)*|[.,]\d+)(?:e[+-]?\d+)?/i))) {
            let v = parseDecimal(m[0].replace(/_/g, "").replace(/^[.,]/, "0."));
            i += m[0].length;
            const sm = src.slice(i).match(/^(ribu|juta|miliar|milyar|triliun|rb|jt|k)(?![a-z])/i);
            if (sm) { v *= SUFFIX[sm[1].toLowerCase()]; i += sm[0].length; }
            t.push({ t: "num", v: v }); continue;
        }
        if ((m = rest.match(/^(\*\*|<<|>>|->)/))) { t.push({ t: "op", v: m[0] === "**" ? "^" : m[0] }); i += 2; continue; }
        if ("+-*/^%!()&|,×÷".includes(c)) { t.push({ t: "op", v: c === "×" ? "*" : c === "÷" ? "/" : c }); i++; continue; }
        if (/^x(?=[\d(.,])/i.test(rest) && t.length && (t[t.length - 1].t === "num" || t[t.length - 1].v === ")")) { t.push({ t: "op", v: "*" }); i++; continue; }   // 2x3
        if ((m = rest.match(/^[a-zπ][a-z0-9_]*/i))) { t.push({ t: "id", v: m[0].toLowerCase() }); i += m[0].length; continue; }
        throw err("karakter tidak dikenal: " + c);
    }
    return t;
}

function evalExpr(src, ans) {
    const tk = tokenize(src);
    let p = 0;
    const peek = () => tk[p], next = () => tk[p++];
    const isOp = (v) => tk[p] && tk[p].t === "op" && tk[p].v === v;
    const isId = (v) => tk[p] && tk[p].t === "id" && tk[p].v === v;
    const int = (x) => { if (!Number.isInteger(x)) throw err("operasi bit butuh bilangan bulat"); return BigInt(x); };

    // bitwise or → xor → and → shift → additive → multiplicative → unary → power → postfix → primary
    function bor()  { let a = bxor(); while (isOp("|")) { next(); a = Number(int(a) | int(bxor())); } return a; }
    function bxor() { let a = band(); while (isId("xor")) { next(); a = Number(int(a) ^ int(band())); } return a; }
    function band() { let a = shift(); while (isOp("&")) { next(); a = Number(int(a) & int(shift())); } return a; }
    function shift() {
        let a = add();
        while (isOp("<<") || isOp(">>")) { const o = next().v, b = add(); a = Number(o === "<<" ? int(a) << int(b) : int(a) >> int(b)); }
        return a;
    }
    function add() {
        let a = mul();
        while (isOp("+") || isOp("-")) { const o = next().v, b = mul(); a = o === "+" ? a + b : a - b; }
        return a;
    }
    function mul() {
        let a = unary();
        for (;;) {
            if (isOp("*") || isOp("/") || isId("x")) { const o = next().v, b = unary();
                if (o === "/") { if (b === 0) throw err("pembagian dengan nol"); a = a / b; } else a = a * b; }
            else if (isId("mod")) { next(); const b = unary(); if (b === 0) throw err("mod dengan nol"); a = ((a % b) + b) % b; }
            // implicit multiplication: 2pi, 3(4+1), 2sqrt(9)
            else if (peek() && (peek().t === "num" || isOp("(") || (peek().t === "id" && !["x", "mod", "xor", "to", "in", "ke"].includes(peek().v)))) a = a * unary();
            else return a;
        }
    }
    function unary() {
        if (isOp("-")) { next(); return -unary(); }
        if (isOp("+")) { next(); return unary(); }
        return power();
    }
    function power() {
        const a = postfix();
        if (isOp("^")) { next(); return Math.pow(a, unary()); }     // right-assoc, -2^2 = -4
        return a;
    }
    function postfix() {
        let a = primary();
        for (;;) {
            if (isOp("%")) { next(); a = a / 100; }
            else if (isOp("!")) {
                next();
                if (!Number.isInteger(a) || a < 0 || a > 170) throw err("faktorial butuh bilangan bulat 0–170");
                let r = 1; for (let i = 2; i <= a; i++) r *= i; a = r;
            } else return a;
        }
    }
    function primary() {
        const k = next();
        if (!k) throw err("ekspresi belum lengkap");
        if (k.t === "num") return k.v;
        if (k.t === "op" && k.v === "(") { const v = bor(); if (!isOp(")")) throw err("kurung ')' kurang"); next(); return v; }
        if (k.t === "id") {
            if (k.v === "ans") return ans || 0;
            if (k.v in CONST) return CONST[k.v];
            if (k.v in FN) {
                if (!isOp("(")) return FN[k.v](primaryArg());
                next();
                const args = [bor()];
                while (isOp(",")) { next(); args.push(bor()); }
                if (!isOp(")")) throw err("kurung ')' kurang");
                next();
                return FN[k.v].apply(null, args);
            }
            throw err("tidak dikenal: " + k.v);
        }
        throw err("tidak terduga: " + k.v);
    }
    function primaryArg() { return postfix(); }   // sqrt 9

    if (!tk.length) throw err("kosong");
    const v = bor();
    if (p < tk.length) throw err("tidak terduga: " + tk[p].v);
    if (!isFinite(v)) throw err(isNaN(v) ? "hasil tidak terdefinisi" : "tak hingga");
    return v;
}

// ---- currency ----
function normCur(s, rates) {
    if (!s) return "";
    const k = s.toLowerCase();
    if (CUR_ALIAS[k]) return CUR_ALIAS[k];
    const u = s.toUpperCase();
    return rates && rates[u] !== undefined ? u : "";
}
function parseCurrency(text, rates) {
    if (!rates) return null;
    let s = " " + text.trim() + " ";
    // symbols → codes: "$20" "rp50rb" "€ 5"
    s = s.replace(/(^|[\s(])(\$|€|£|¥|₹|₩|₿)\s*/g, (m, a, sym) => a + CUR_ALIAS[sym] + " ")
         .replace(/(^|\s)rp\.?\s*(?=[\d.,])/gi, "$1IDR ");
    s = s.trim();
    let to = "";
    let m = s.match(/^(.*?)\s*(?:\s(?:to|in|ke|jadi)\s|->|→|=|>)\s*([a-z$€£¥]{1,4})\s*$/i);
    if (m && normCur(m[2], rates)) { to = normCur(m[2], rates); s = m[1].trim(); }
    let from = "";
    // code after the amount ("100 usd", "1,5jt idr") or before it ("usd 100")
    if ((m = s.match(/^(.*[\d)%a-z])\s+([a-z]{3})$/i)) && normCur(m[2], rates) && !(m[2].toLowerCase() in FN)) { from = normCur(m[2], rates); s = m[1]; }
    else if ((m = s.match(/^([a-z]{3})\s+(.+)$/i)) && normCur(m[1], rates) && !(m[1].toLowerCase() in FN)) { from = normCur(m[1], rates); s = m[2]; }
    else if ((m = s.match(/^(\d[\d.,_]*(?:k|rb|jt)?)([a-z]{3})$/i)) && normCur(m[2], rates)) { from = normCur(m[2], rates); s = m[1]; }
    if (!from) return to ? { error: "sebutkan mata uang asal, mis. 100 usd to " + to.toLowerCase() } : null;
    if (!to) to = from === "IDR" ? "USD" : "IDR";
    return { expr: s, from: from, to: to };
}

function evaluate(text, ctx) {
    ctx = ctx || {};
    const src = (text || "").trim();
    if (!src) return { ok: false, empty: true };
    try {
        const c = parseCurrency(src, ctx.rates);
        if (c && c.error) return { ok: false, error: c.error };
        if (c) {
            const amount = c.expr ? evalExpr(c.expr, ctx.ans) : 1;
            // rates are "1 BASE = r CUR"
            const rf = ctx.rates[c.from], rt = ctx.rates[c.to];
            const rate = rt / rf;
            return { ok: true, kind: "cur", value: amount * rate, amount: amount, from: c.from, to: c.to, rate: rate };
        }
        return { ok: true, kind: "num", value: evalExpr(src, ctx.ans) };
    } catch (e) {
        if (e.calc) return { ok: false, error: e.message };
        return { ok: false, error: String(e) };
    }
}

// ---- formatting ----
function group(intStr, sep) { return intStr.replace(/\B(?=(\d{3})+(?!\d))/g, sep); }
// Indonesian style: 1.234.567,89
function fmt(v, maxFrac) {
    if (!isFinite(v)) return String(v);
    const a = Math.abs(v);
    if (a !== 0 && (a >= 1e15 || a < 1e-6)) return v.toExponential(6).replace(/\.?0+e/, "e");
    const mf = maxFrac === undefined ? (a >= 1000 ? 4 : 10) : maxFrac;
    let s = (+v.toFixed(mf)).toString();
    if (s.includes("e")) return s;
    const neg = s.startsWith("-"); if (neg) s = s.slice(1);
    const parts = s.split(".");
    return (neg ? "−" : "") + group(parts[0], ".") + (parts[1] ? "," + parts[1] : "");
}
// value for the clipboard: plain, dot decimal, no grouping
function raw(v) { return (+v.toPrecision(15)).toString(); }
function money(v, code) {
    const digits = ["IDR", "JPY", "KRW", "VND"].includes(code) ? 0 : 2;
    const a = Math.abs(v);
    let n;
    if (a > 0 && a < 0.01) n = fmt(v, 8);
    else {
        const [i, f] = Math.abs(v).toFixed(digits).split(".");
        n = (v < 0 ? "−" : "") + group(i, ".") + (f ? "," + f : "");
    }
    return (CUR_SYMBOL[code] ? CUR_SYMBOL[code] + " " : "") + n + " " + code;
}
function bases(v) {
    if (!Number.isInteger(v) || Math.abs(v) > Number.MAX_SAFE_INTEGER) return null;
    const neg = v < 0, a = Math.abs(v);
    const bin = a.toString(2).replace(/\B(?=(\d{4})+(?!\d))/g, " ");
    let ascii = "";
    if (a >= 32 && a < 127) ascii = "'" + String.fromCharCode(a) + "'";
    return { hex: (neg ? "-" : "") + "0x" + a.toString(16).toUpperCase(), bin: (neg ? "-" : "") + "0b" + bin, oct: (neg ? "-" : "") + "0o" + a.toString(8), ascii: ascii };
}
