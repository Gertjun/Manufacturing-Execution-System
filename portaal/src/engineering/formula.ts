// W46-02-H: schaalformule in gewone notatie ("BATCH * AANDEEL / DICHT") naar de opgeslagen postfixreeks en terug.
// Alleen vorm: de server controleert structuur, dimensies en eenheden opnieuw en rekent (0244).
export type FormulaOperator = "add" | "subtract" | "multiply" | "divide" | "power";
export type FormulaToken = { op: "input"; id: string } | { op: FormulaOperator };
export type FormulaInput = { id: string; code: string };

const SYMBOL: Record<FormulaOperator, string> = { add: "+", subtract: "−", multiply: "×", divide: "÷", power: "^" };
const PRECEDENCE: Record<FormulaOperator, number> = { add: 1, subtract: 1, multiply: 2, divide: 2, power: 3 };
const CHARACTER: Record<string, FormulaOperator> = {
  "+": "add", "-": "subtract", "−": "subtract", "–": "subtract", "*": "multiply", "×": "multiply", "·": "multiply",
  "/": "divide", "÷": "divide", ":": "divide", "^": "power",
};
const MAX_TOKENS = 128;

type Lexeme = { kind: "input"; id: string; code: string; at: number } | { kind: "op"; op: FormulaOperator; at: number } |
  { kind: "open"; at: number } | { kind: "close"; at: number };

export type ParseResult = { ok: true; tokens: FormulaToken[] } | { ok: false; error: string };

/** Zet de tekst om; invoercodes hoofdletterongevoelig, langste code eerst (codes mogen een streepje bevatten). */
export function parseFormula(text: string, inputs: FormulaInput[]): ParseResult {
  const codes = [...inputs].sort((a, b) => b.code.length - a.code.length);
  const lexemes: Lexeme[] = [];
  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (/\s/.test(c)) { i++; continue; }
    const rest = text.slice(i).toLocaleUpperCase("nl-NL");
    const input = codes.find(x => rest.startsWith(x.code.toLocaleUpperCase("nl-NL")) && !/[A-Z0-9_]/i.test(text[i + x.code.length] ?? ""));
    if (input) { lexemes.push({ kind: "input", id: input.id, code: input.code, at: i }); i += input.code.length; continue; }
    if (c === "(") { lexemes.push({ kind: "open", at: i }); i++; continue; }
    if (c === ")") { lexemes.push({ kind: "close", at: i }); i++; continue; }
    if (CHARACTER[c]) { lexemes.push({ kind: "op", op: CHARACTER[c], at: i }); i++; continue; }
    if (/[0-9]/.test(c)) return { ok: false, error: `Getal op positie ${i + 1}: een vast getal is een invoer van het soort Constante. Maak daar eerst een invoer voor en gebruik de code.` };
    const word = /^[A-Za-z0-9_-]+/.exec(text.slice(i))?.[0] ?? c;
    return { ok: false, error: `Onbekende invoer "${word}" op positie ${i + 1}. Gebruik een van: ${inputs.map(x => x.code).join(", ") || "(nog geen invoer)"}.` };
  }
  if (!lexemes.length) return { ok: false, error: "Nog geen formule." };
  // Afwisseling controleren: operand, operator, operand…; haakjes kloppen.
  let expectOperand = true, depth = 0;
  for (const l of lexemes) {
    if (l.kind === "input") {
      if (!expectOperand) return { ok: false, error: `Tussen twee invoeren hoort een rekenteken (vóór ${l.code}).` };
      expectOperand = false;
    } else if (l.kind === "op") {
      if (expectOperand) return { ok: false, error: `Rekenteken ${SYMBOL[l.op]} op positie ${l.at + 1} staat op een plek waar een invoer hoort.` };
      expectOperand = true;
    } else if (l.kind === "open") {
      if (!expectOperand) return { ok: false, error: `Vóór het haakje op positie ${l.at + 1} ontbreekt een rekenteken.` };
      depth++;
    } else {
      if (expectOperand || depth === 0) return { ok: false, error: `Haakje sluiten op positie ${l.at + 1} past niet.` };
      depth--;
    }
  }
  if (expectOperand) return { ok: false, error: "Na het laatste rekenteken ontbreekt een invoer." };
  if (depth) return { ok: false, error: "Er is een haakje niet gesloten." };
  // Shunting-yard; machtsverheffen is rechts-associatief.
  const out: FormulaToken[] = [];
  const stack: (FormulaOperator | "(")[] = [];
  for (const l of lexemes) {
    if (l.kind === "input") out.push({ op: "input", id: l.id });
    else if (l.kind === "open") stack.push("(");
    else if (l.kind === "close") {
      while (stack.length && stack[stack.length - 1] !== "(") out.push({ op: stack.pop() as FormulaOperator });
      stack.pop();
    } else {
      while (stack.length) {
        const top = stack[stack.length - 1];
        if (top === "(") break;
        if (PRECEDENCE[top] > PRECEDENCE[l.op] || (PRECEDENCE[top] === PRECEDENCE[l.op] && l.op !== "power")) out.push({ op: stack.pop() as FormulaOperator });
        else break;
      }
      stack.push(l.op);
    }
  }
  while (stack.length) out.push({ op: stack.pop() as FormulaOperator });
  if (out.length > MAX_TOKENS) return { ok: false, error: `De formule is te lang (${out.length} van hoogstens ${MAX_TOKENS} onderdelen).` };
  return { ok: true, tokens: out };
}

/** Opgeslagen postfixreeks terug naar gewone notatie, met alleen de nodige haakjes. */
export function formatFormula(tokens: FormulaToken[], inputs: FormulaInput[], ascii = false): string | null {
  const stack: { text: string; precedence: number }[] = [];
  for (const t of tokens) {
    if (t.op === "input") { stack.push({ text: inputs.find(x => x.id === t.id)?.code ?? "?", precedence: 4 }); continue; }
    if (stack.length < 2) return null;
    const right = stack.pop()!, left = stack.pop()!, p = PRECEDENCE[t.op];
    const wrapLeft = left.precedence < p || (t.op === "power" && left.precedence === p);
    // Rechts bij gelijke rang altijd haakjes (behalve bij machten): zo levert terugzetten exact dezelfde opgeslagen reeks op.
    const wrapRight = right.precedence < p || (right.precedence === p && t.op !== "power");
    const sign = ascii ? { add: "+", subtract: "-", multiply: "*", divide: "/", power: "^" }[t.op] : SYMBOL[t.op];
    stack.push({ text: `${wrapLeft ? `(${left.text})` : left.text} ${sign} ${wrapRight ? `(${right.text})` : right.text}`, precedence: p });
  }
  return stack.length === 1 ? stack[0].text : null;
}
