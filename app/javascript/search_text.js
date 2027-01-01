// Text as filters compare it: case, accents, and repeated spaces don't matter.
export function normalizeSearchText(text) {
  return text.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase().trim().replace(/\s+/g, " ")
}
