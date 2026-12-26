import { RES } from './Res';

const MINUTE: number = 60;
const HOUR: number = 60 * MINUTE;
const DAY: number = 24 * HOUR;

/** cmux sends last_activity_at as epoch seconds. */
export function relativeTime(epochSeconds: number): string {
  if (!(epochSeconds > 0)) {
    return RES.string('time_inactive');
  }
  const diff = Math.max(0, Math.floor(Date.now() / 1000) - epochSeconds);
  if (diff < MINUTE) {
    return RES.string('time_just_now');
  }
  if (diff < HOUR) {
    return RES.string('time_minutes_ago', Math.floor(diff / MINUTE));
  }
  if (diff < DAY) {
    return RES.string('time_hours_ago', Math.floor(diff / HOUR));
  }
  return RES.string('time_days_ago', Math.floor(diff / DAY));
}

/** Shortens a path or title for a one-line list row. */
export function truncate(text: string, max: number): string {
  if (text.length <= max) {
    return text;
  }
  return text.substring(0, max - 1) + '…';
}
