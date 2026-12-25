const HIDES = /(?![\n\t\r])[\p{C}\p{Zl}\p{Zp}\p{Default_Ignorable_Code_Point}]/u;
const EVERY_ONE = new RegExp(HIDES.source, 'gu');

export function hides(text) {
  return HIDES.test(text);
}

export function showingWhatHides(text) {
  return text.replace(EVERY_ONE, (hidden) => `\\u{${hidden.codePointAt(0).toString(16)}}`);
}

export function withoutWhatHides(text) {
  return text.replace(EVERY_ONE, '');
}
