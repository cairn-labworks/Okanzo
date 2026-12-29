# Okanzo

Offline-first personal net-worth tracker for organizing assets and liabilities across named portfolios in a chosen base currency.

## Language

### Portfolio & Holdings

**Portfolio**:
A named collection of holdings whose net worth is tracked together. Exactly one portfolio is designated as the **Default Portfolio** opened at startup.
_Avoid_: Account, wallet, workspace

**Holding**:
Any individual **Asset** or **Liability** recorded inside a portfolio.
_Avoid_: Item, position, entry

**Asset**:
A holding with positive economic value owned in a portfolio, categorized by asset type (such as stock, mutual fund, crypto, metals, cash, bank deposit, real estate, vehicle, bond, or other).

**Liability**:
A debt or financial obligation owed inside a portfolio (such as a loan, mortgage, credit card, pending payment, tax, or other) subtracted from total assets to compute net worth.

**Net Worth**:
A portfolio's point-in-time total assets minus total liabilities, converted into the **Base Currency**.

### Valuation & Currency

**Valuation Mode**:
The rule that determines an asset's value in its native currency: **Market** (units multiplied by the latest quote), **Metal** (grams multiplied by a purity-adjusted rate), **Quantity** (units multiplied by a manual unit price), or **Flat** (a single manual total value).

**Metal Purity**:
The share of a holding's weight made of the named metal. Gold purity is expressed in karats; Silver, Platinum, and Palladium use fineness in parts per thousand.
_Avoid_: Carat (a unit of gemstone weight)

**Base Currency**:
The display currency into which all holdings and totals are converted using USD-pivoted foreign exchange rates.
_Avoid_: Home currency, primary currency

### Schedules

**Schedule**:
Optional terms attached to a **Holding** that change its value as days pass, without further edits. A holding without one keeps its manual or market value.
_Avoid_: Tracker, automation

**Fixed Deposit (FD)**:
A bank deposit made once that earns interest until its **Maturity**.

**Recurring Deposit (RD)**:
A bank deposit built from equal **Installments** that each earn interest until **Maturity**.

**SIP**:
A **Schedule** that invests a fixed amount in a stock or fund at a regular interval, buying units at the closing price on each **Installment** date.

**EMI**:
The equal monthly payment that repays a loan or mortgage until nothing is owed.
_Avoid_: Amortization

**Installment**:
One payment into a **Recurring Deposit** or **SIP**. A **Schedule** expects them at a regular interval, but a SIP's past ones may have been skipped, moved or larger.
_Avoid_: Cycle, contribution

**Listed Installment**:
A past **Installment** of a **SIP** whose date and amount the user entered or confirmed. It counts even if the **Schedule** has none on that day.

**Total Units**:
Every unit of a **SIP** holding on one day, as on the user's statement. It contains all **Installments** up to that day.

**Existing Units**:
The units of a **SIP** holding that were not bought by its counted **Installments**. An installment belongs to one or the other, never both.
_Avoid_: Base units, opening units

**Maturity**:
The date a deposit stops earning interest. Its value stays fixed from then on.

**Stop a Schedule**:
Detach a **Schedule** from its **Holding** while keeping the value it had reached that day.
_Avoid_: Remove, reset

### Privacy & Security

**Hide Balances**:
A persisted shoulder-surfing privacy mode across read-only browsing surfaces that masks every monetary figure and holding quantity, while keeping portfolio structure, names, tickers, holding counts, and relative percentage allocations visible.
_Avoid_: Incognito mode, stealth mode

### Onboarding & Guidance

**Guided Tour**:
An optional, non-destructive walkthrough over Okanzo's live browsing surfaces and read-only holding-editor previews, backed by in-memory sample data to introduce core capabilities and privacy controls; offered once on first launch and replayable anytime as a refresher from Settings.
_Avoid_: Tutorial, onboarding wizard, coach-mark flow

**Release Highlights**:
A versioned summary of newly shipped capabilities shown after updating Okanzo to a newer release and accessible anytime from Settings under *What's new*.
_Avoid_: Changelog, tour
