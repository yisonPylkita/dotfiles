const BEIJING_OFFSET_MS = 8 * 60 * 60 * 1000;
const HOUR_MS = 60 * 60 * 1000;

export const CHINESE_HOLIDAY_RANGES = [
  { start: "2026-01-01", end: "2026-01-03" },
  { start: "2026-02-15", end: "2026-02-23" },
  { start: "2026-04-04", end: "2026-04-06" },
  { start: "2026-05-01", end: "2026-05-05" },
  { start: "2026-06-19", end: "2026-06-21" },
  { start: "2026-09-25", end: "2026-09-27" },
  { start: "2026-10-01", end: "2026-10-07" },
  { start: "2027-01-01", end: "2027-01-03" },
  { start: "2027-02-05", end: "2027-02-13" },
  { start: "2027-04-03", end: "2027-04-05" },
  { start: "2027-05-01", end: "2027-05-05" },
  { start: "2027-06-09", end: "2027-06-09" },
  { start: "2027-09-15", end: "2027-09-15" },
  { start: "2027-10-01", end: "2027-10-07" },
];

function formatDateKey(date) {
  const year = String(date.getUTCFullYear()).padStart(4, "0");
  const month = String(date.getUTCMonth() + 1).padStart(2, "0");
  const day = String(date.getUTCDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function isPeakTime(timeOfDayMs) {
  return (
    (timeOfDayMs >= 9 * HOUR_MS && timeOfDayMs < 12 * HOUR_MS) ||
    (timeOfDayMs >= 14 * HOUR_MS && timeOfDayMs < 18 * HOUR_MS)
  );
}

function createResult(period, reason, dateKey) {
  if (period === "peak") {
    return {
      period,
      discountPercent: 0,
      label: "normal",
      reason,
      dateKey,
    };
  }

  return {
    period,
    discountPercent: 50,
    label: "50% off",
    reason,
    dateKey,
  };
}

export function getDeepSeekPricing(now = Date.now()) {
  const beijingTime = new Date(Number(now) + BEIJING_OFFSET_MS);
  const dateKey = formatDateKey(beijingTime);
  const weekday = beijingTime.getUTCDay();
  const isWeekend = weekday === 0 || weekday === 6;
  const isHoliday = CHINESE_HOLIDAY_RANGES.some(
    ({ start, end }) => dateKey >= start && dateKey <= end,
  );

  if (isWeekend) {
    return createResult("off-peak", "weekend", dateKey);
  }
  if (isHoliday) {
    return createResult("off-peak", "holiday", dateKey);
  }

  const timeOfDayMs =
    ((beijingTime.getUTCHours() * 60 + beijingTime.getUTCMinutes()) * 60 +
      beijingTime.getUTCSeconds()) *
      1000 +
    beijingTime.getUTCMilliseconds();

  if (isPeakTime(timeOfDayMs)) {
    return createResult("peak", "peak-hours", dateKey);
  }

  return createResult("off-peak", "off-peak-hours", dateKey);
}
