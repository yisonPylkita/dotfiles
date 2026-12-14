import assert from 'node:assert/strict';
import test from 'node:test';
import { getDeepSeekPricing } from '../opencode/plugins/deepseek-pricing/schedule.mjs';

function beijing(date, time) {
  return Date.parse(`${date}T${time}+08:00`);
}

function dateKeys(start, end) {
  const keys = [];
  let cursor = Date.parse(`${start}T00:00:00Z`);
  const last = Date.parse(`${end}T00:00:00Z`);

  while (cursor <= last) {
    keys.push(new Date(cursor).toISOString().slice(0, 10));
    cursor += 24 * 60 * 60 * 1000;
  }

  return keys;
}

test('weekday Beijing interval boundaries are start inclusive and end exclusive', () => {
  assert.equal(getDeepSeekPricing(beijing('2026-12-15', '09:00:00')).period, 'peak');
  assert.equal(getDeepSeekPricing(beijing('2026-12-15', '08:59:59')).period, 'off-peak');
  assert.equal(getDeepSeekPricing(beijing('2026-12-15', '12:00:00')).period, 'off-peak');
  assert.equal(getDeepSeekPricing(beijing('2026-12-15', '14:00:00')).period, 'peak');
  assert.equal(getDeepSeekPricing(beijing('2026-12-15', '18:00:00')).period, 'off-peak');
});

test('UTC conversions match the Beijing peak windows', () => {
  const monday = (hour) => Date.UTC(2026, 11, 14, hour, 0, 0);

  assert.equal(getDeepSeekPricing(monday(1)).period, 'peak');
  assert.equal(getDeepSeekPricing(monday(4)).period, 'off-peak');
  assert.equal(getDeepSeekPricing(monday(6)).period, 'peak');
  assert.equal(getDeepSeekPricing(monday(10)).period, 'off-peak');
  assert.equal(getDeepSeekPricing(Date.UTC(2026, 11, 14, 20, 0, 0)).dateKey, '2026-12-15');
});

test('returns the expected fields for every state reason', () => {
  assert.deepEqual(getDeepSeekPricing(beijing('2026-12-15', '10:00:00')), {
    period: 'peak',
    discountPercent: 0,
    label: 'normal',
    reason: 'peak-hours',
    dateKey: '2026-12-15',
  });
  assert.deepEqual(getDeepSeekPricing(beijing('2026-12-15', '12:00:00')), {
    period: 'off-peak',
    discountPercent: 50,
    label: '50% off',
    reason: 'off-peak-hours',
    dateKey: '2026-12-15',
  });
  assert.deepEqual(getDeepSeekPricing(beijing('2026-12-12', '10:00:00')), {
    period: 'off-peak',
    discountPercent: 50,
    label: '50% off',
    reason: 'weekend',
    dateKey: '2026-12-12',
  });
  assert.deepEqual(getDeepSeekPricing(beijing('2026-10-01', '10:00:00')), {
    period: 'off-peak',
    discountPercent: 50,
    label: '50% off',
    reason: 'holiday',
    dateKey: '2026-10-01',
  });
});

test('weekends and make-up workdays are off peak in full', () => {
  assert.equal(getDeepSeekPricing(beijing('2026-12-12', '10:00:00')).reason, 'weekend');
  assert.equal(getDeepSeekPricing(beijing('2026-12-13', '15:00:00')).reason, 'weekend');
  assert.deepEqual(getDeepSeekPricing(beijing('2027-02-14', '10:00:00')), {
    period: 'off-peak',
    discountPercent: 50,
    label: '50% off',
    reason: 'weekend',
    dateKey: '2027-02-14',
  });
});

test('official 2026 and 2027 public holiday periods are off peak', () => {
  assert.deepEqual(getDeepSeekPricing(beijing('2027-02-08', '10:00:00')), {
    period: 'off-peak',
    discountPercent: 50,
    label: '50% off',
    reason: 'holiday',
    dateKey: '2027-02-08',
  });

  const ranges = [
    ['2026-01-01', '2026-01-03'],
    ['2026-02-15', '2026-02-23'],
    ['2026-04-04', '2026-04-06'],
    ['2026-05-01', '2026-05-05'],
    ['2026-06-19', '2026-06-21'],
    ['2026-09-25', '2026-09-27'],
    ['2026-10-01', '2026-10-07'],
    ['2027-01-01', '2027-01-03'],
    ['2027-02-05', '2027-02-13'],
    ['2027-04-03', '2027-04-05'],
    ['2027-05-01', '2027-05-05'],
    ['2027-06-09', '2027-06-09'],
    ['2027-09-15', '2027-09-15'],
    ['2027-10-01', '2027-10-07'],
  ];

  for (const [start, end] of ranges) {
    for (const dateKey of dateKeys(start, end)) {
      const pricing = getDeepSeekPricing(beijing(dateKey, '10:00:00'));
      assert.equal(pricing.period, 'off-peak', dateKey);
      assert.equal(pricing.discountPercent, 50, dateKey);
    }
  }
});

test('weekdays immediately before and after holidays use peak rules', () => {
  assert.deepEqual(getDeepSeekPricing(beijing('2026-10-08', '10:00:00')), {
    period: 'peak',
    discountPercent: 0,
    label: 'normal',
    reason: 'peak-hours',
    dateKey: '2026-10-08',
  });
  assert.equal(getDeepSeekPricing(beijing('2027-10-08', '10:00:00')).period, 'peak');
  assert.equal(getDeepSeekPricing(beijing('2027-01-04', '10:00:00')).period, 'peak');
});

test('holiday schedules fall back to weekday rules beyond 2027', () => {
  assert.deepEqual(getDeepSeekPricing(beijing('2028-01-03', '10:00:00')), {
    period: 'peak',
    discountPercent: 0,
    label: 'normal',
    reason: 'peak-hours',
    dateKey: '2028-01-03',
  });
});
