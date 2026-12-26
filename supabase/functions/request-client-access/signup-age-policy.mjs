// Kept inside this function's own bundle so a deploy never depends on another
// Edge Function's files.
export function adultBirthday(input, today = new Date()) {
  if (typeof input !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(input)) return false;
  const [year, month, day] = input.split("-").map(Number);
  const birth = new Date(Date.UTC(year, month - 1, day));
  if (birth.getUTCFullYear() !== year || birth.getUTCMonth() !== month - 1 || birth.getUTCDate() !== day) return false;
  const currentYear = today.getUTCFullYear();
  const currentMonth = today.getUTCMonth() + 1;
  const currentDay = today.getUTCDate();
  if (year < 1900 || year > currentYear) return false;
  return currentYear - year > 18 ||
    (currentYear - year === 18 && (month < currentMonth || (month === currentMonth && day <= currentDay)));
}
