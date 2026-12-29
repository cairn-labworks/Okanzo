# The past of a SIP is stated, not assumed

Okanzo filled in every past **Installment** of a **SIP** from its terms: always on schedule, always the same amount. Real SIPs are raised, skipped, moved by holidays and topped up, so this put wrong units and a wrong net worth on screen without saying so. A SIP that began before today can therefore only be applied once the user has either given their **Total Units** or listed each installment with its date and amount, for which the app looks up the closing price. From then on, the schedule only adds the installments that fall due after that day.

## Considered Options

- **Assume the past and offer a correction.** We did this, and dropped it: whoever does not look never finds out.
- **Fill in the list from the schedule and ask to confirm it.** One hurried tap turns that into the same assumption. It is an action for the installments that are missing instead.
- **Sum the list up into the total when the user switches.** While prices are missing that sum is an estimate, and saving it would freeze it. The user types the total or leaves it.
- **Ask for the date of the statement.** Installments between that day and today would be assumed again. The total is what the user holds today, and the text names the last installment it must include.

## Consequences

- A saved SIP remembers two optional days. Up to `listedThrough` only the installments on record count, whatever their date. Up to `reconciledDate` they are part of the units. A SIP saved by 1.9.0 has no `listedThrough` and keeps its value. Unless its units were corrected, it opens with its installments as the list.
- 1.9.0 ignores `listedThrough`. A backup restored there goes by the terms again.
- Installments that the units already include do not count but stay on record, so a user who gave a total can still go back to the list.
