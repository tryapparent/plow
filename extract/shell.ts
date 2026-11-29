export function bashCommand(input: unknown) {
  if (typeof input !== "string" || !input || input.length > 16_384 || input.includes("\0")) return undefined;
  const prefix = /^[ \t]*(?:(?:\/usr)?\/bin\/)?bash[ \t]+-(?:lc|cl|c)[ \t]+/.exec(input);
  if (!prefix) return input;
  const raw = input.slice(prefix[0].length).trimEnd();
  const parts = raw.match(/'[^']*'|"(?:[^"\\$\x60]|\\[\s\S])*"|\\[^\r\n]/g);
  if (!parts?.length || parts.join("") !== raw) return undefined;
  return parts.map(part => {
    if (part.startsWith("'")) return part.slice(1, -1);
    if (part.startsWith('"')) return part.slice(1, -1).replace(/\\(["\\$\x60])|\\\n/g, "$1");
    return part.slice(1);
  }).join("");
}
