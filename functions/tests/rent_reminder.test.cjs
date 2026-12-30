const assert = require("node:assert/strict");
const {test} = require("node:test");
const {
  createOverdueRentReminderNotificationId,
  isRentReminderCooldownActive,
  RENT_REMINDER_COOLDOWN_MILLIS,
} = require("../lib/rent_reminder.js");

const nowMillis = 1_767_000_000_000;

test("blocks another reminder before 12 hours have elapsed", () => {
  assert.equal(
    isRentReminderCooldownActive(
      nowMillis - RENT_REMINDER_COOLDOWN_MILLIS + 1,
      nowMillis,
    ),
    true,
  );
});

test("allows another reminder exactly 12 hours later", () => {
  assert.equal(
    isRentReminderCooldownActive(
      nowMillis - RENT_REMINDER_COOLDOWN_MILLIS,
      nowMillis,
    ),
    false,
  );
});

test("creates a distinct notification ID for a later reminder", () => {
  assert.notEqual(
    createOverdueRentReminderNotificationId(),
    createOverdueRentReminderNotificationId(),
  );
});
