# Schedule values are calculated on read, never stored

A **Schedule** stores only its terms and, for a **SIP**, what each past **Installment** paid and the price it bought at. A scheduled holding's value is worked out from those terms and today's date every time it is read. We chose this over posting balances in the background because Okanzo has no server, does no background work, and has encrypted backups that must still be right when restored years later: terms plus a date always give the correct value, while a stored balance is stale as soon as the app is closed.

## Consequences

- The amount saved on a scheduled holding is not its value. It is the deposit amount, one **Recurring Deposit** installment, the loan's starting principal, or a SIP's **Existing Units**. Anything that detaches a schedule must write the calculated value back first, or the holding loses what it built up.
- A value can change without a database write, because the day changed. Any cache of holding values must include the calendar day in its key.
- A past SIP installment's own recorded amount and price are authoritative. The schedule's amount applies only to installments with no record, which is what lets a raised SIP leave its history alone.
- Records of dates that are not due under the current terms do not count, but stay. A wrong start date, frequency or answer can then be put right, even after saving, without losing what was really paid. Only correcting the units removes them.
