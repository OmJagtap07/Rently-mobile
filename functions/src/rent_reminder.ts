import {randomUUID} from "crypto";

export const RENT_REMINDER_COOLDOWN_MILLIS = 12 * 60 * 60 * 1000;

export function isRentReminderCooldownActive(
  lastReminderAtMillis: number,
  nowMillis: number,
): boolean {
  return nowMillis - lastReminderAtMillis < RENT_REMINDER_COOLDOWN_MILLIS;
}

export function createOverdueRentReminderNotificationId(): string {
  return `overdue_rent_reminder_${randomUUID()}`;
}
