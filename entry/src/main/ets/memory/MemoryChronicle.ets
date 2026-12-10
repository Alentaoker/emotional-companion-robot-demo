import type { Moment } from '../models/CompanionModels';

interface ChronicleDay {
  date: Date;
  excerpts: string[];
  photoCount: number;
}

interface ChronicleWeek {
  monthTitle: string;
  rangeTitle: string;
  days: ChronicleDay[];
}

const WEEK_COUNT = 6;
const MAX_DAYS_PER_WEEK = 3;
const MAX_EXCERPTS_PER_DAY = 2;
const MAX_EXCERPT_LENGTH = 56;
const MAX_CHRONICLE_LENGTH = 1400;
const TITLE = '# 共同回忆';

function localDay(date: Date, offset: number = 0): Date {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate() + offset);
}

function weekStart(date: Date): Date {
  return localDay(date, -((date.getDay() + 6) % 7));
}

function shortDate(date: Date): string {
  return `${date.getMonth() + 1}月${date.getDate()}日`;
}

function bodyExcerpt(value: string, limit: number): string {
  if (value.length <= limit) {
    return value;
  }
  return `${value.slice(0, limit - 1).replace(/[\uD800-\uDBFF]$/, '').trimEnd()}…`;
}

function collectDays(moments: Moment[], first: number, now: number): ChronicleDay[] {
  const seen = new Set<string>();
  const days = new Map<number, ChronicleDay>();
  const eligible = moments.filter((item: Moment): boolean => item.createdAt >= first && item.createdAt <= now);
  eligible.sort((left: Moment, right: Moment): number => right.createdAt - left.createdAt);
  for (const moment of eligible) {
    const text = moment.text.replace(/\s+/g, ' ').trim();
    const hasPhoto = moment.photoPath.trim() !== '';
    if (seen.has(moment.id) || (text === '' && !hasPhoto)) {
      continue;
    }
    seen.add(moment.id);
    const date = localDay(new Date(moment.createdAt));
    const key = date.getTime();
    let day = days.get(key);
    if (!day) {
      day = { date, excerpts: [], photoCount: 0 };
      days.set(key, day);
    }
    if (text !== '' && day.excerpts.length < MAX_EXCERPTS_PER_DAY) {
      const excerpt = bodyExcerpt(text, MAX_EXCERPT_LENGTH);
      if (!day.excerpts.includes(excerpt)) {
        day.excerpts.push(excerpt);
      }
    }
    if (hasPhoto) {
      day.photoCount++;
    }
  }
  return Array.from(days.values());
}

function groupWeeks(days: ChronicleDay[], first: Date, last: Date): ChronicleWeek[] {
  const weeks = new Map<number, ChronicleWeek>();
  for (const day of days) {
    const date = day.date;
    const startOfWeek = weekStart(date);
    const startOfMonth = new Date(date.getFullYear(), date.getMonth(), 1);
    const endOfMonth = new Date(date.getFullYear(), date.getMonth() + 1, 0);
    const start = Math.max(startOfWeek.getTime(), startOfMonth.getTime(), first.getTime());
    const end = Math.min(localDay(startOfWeek, 6).getTime(), endOfMonth.getTime(), last.getTime());
    let week = weeks.get(start);
    if (!week) {
      const startLabel = shortDate(new Date(start));
      const rangeTitle = start === end ? startLabel : `${startLabel}—${shortDate(new Date(end))}`;
      week = { monthTitle: `${date.getFullYear()}年${date.getMonth() + 1}月`, rangeTitle, days: [] };
      weeks.set(start, week);
    }
    if (week.days.length < MAX_DAYS_PER_WEEK) {
      week.days.push(day);
    }
  }
  return Array.from(weeks.values());
}

function renderDay(day: ChronicleDay, allowance: number): string {
  const prefix = `- ${shortDate(day.date)}　`;
  if (day.excerpts.length === 0) {
    return `${prefix}${day.photoCount} 张照片`;
  }
  const suffix = day.photoCount > 0 ? `（${day.photoCount} 张照片）` : '';
  const excerpt = bodyExcerpt(day.excerpts.join(' ／ '), Math.max(1, allowance - prefix.length - suffix.length));
  return `${prefix}${excerpt}${suffix}`;
}

export function buildSharedMemory(moments: Moment[], now: number = Date.now()): string {
  const current = new Date(now);
  if (!Number.isFinite(current.getTime())) {
    return '';
  }
  const last = localDay(current);
  const first = localDay(weekStart(last), -(WEEK_COUNT - 1) * 7);
  const weeks = groupWeeks(collectDays(moments, first.getTime(), now), first, last);
  if (weeks.length === 0) {
    return '';
  }

  let headerLength = TITLE.length;
  let month = '';
  for (const week of weeks) {
    if (week.monthTitle !== month) {
      month = week.monthTitle;
      headerLength += month.length + '\n\n## '.length;
    }
    headerLength += week.rangeTitle.length + '\n\n### '.length;
  }
  const weekBudget = Math.floor((MAX_CHRONICLE_LENGTH - headerLength) / weeks.length);
  const sections: string[] = [TITLE];
  month = '';
  for (const week of weeks) {
    if (week.monthTitle !== month) {
      month = week.monthTitle;
      sections.push(`\n## ${month}`);
    }
    sections.push(`\n### ${week.rangeTitle}`);
    const dayBudget = Math.floor(weekBudget / week.days.length) - 1;
    for (const day of week.days) {
      sections.push(renderDay(day, dayBudget));
    }
  }
  return sections.join('\n');
}
